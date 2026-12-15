unit uVault;

{ The vault: passwords, key slots and the master key (RF01-RF08).

  Key hierarchy:
    password --Argon2id(salt, params of the slot)--> KEK
    KEK --AES-256-GCM, AAD "estrato/v1/slot/<id>"--> wraps the master key
    master key --HKDF-SHA256--> subkeys (object, blob-id, slot-label)

  Keys never leave this class: callers use SealWith / OpenWith / MacWith.
  Lock wipes every key; the file stays open so Unlock can follow.

  Slot management (change password, add/remove slots, recovery key,
  rekey) requires the vault to be unlocked AND a valid password again.
  A wrong password there counts as a failed attempt (RF73). Each
  operation is a single transaction. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uCrypto, uStore;

const
  RecoveryKeyLabel = 'Recovery';
  RecoveryKeyChars = 32;   // 160 bits in base32
  RecoveryKeyGroup = 4;    // shown as 8 groups of 4, separated by '-'

type
  EVaultError = class(Exception);
  { Same message whatever the reason: wrong password, damaged slot data,
    or no slots. Never reveals how many slots exist. }
  EVaultWrongPassword = class(EVaultError);
  EVaultLocked = class(EVaultError);
  { The file is structurally damaged (for example, invalid KDF
    parameters in a key slot). }
  EVaultCorrupt = class(EVaultError);
  EVaultSlotsFull = class(EVaultError);
  EVaultLastSlot = class(EVaultError);

  TVaultKeyKind = (vkObject, vkBlobId, vkSlotLabel);
  TSlotIdArray = array of Integer;

  { A slot to keep in a rekey, with the password (or recovery key) that
    opens it. }
  TSlotPassword = record
    SlotId: Integer;
    Password: TBytes;
  end;
  TSlotPasswordArray = array of TSlotPassword;

  { New keys and slot rows of a rekey in progress. Holds key material:
    always end with TVault.FinishRekey or WipeRekeyPlan. }
  TRekeyPlan = record
    NewMaster: TBytes;
    NewSubKeys: array[TVaultKeyKind] of TBytes;
    NewSlots: TKeySlotRecords;
    NewCurrentSlot: Integer;
  end;

  TVault = class
  private
    FStore: TStore;
    FMasterKey: TBytes;
    FSubKeys: array[TVaultKeyKind] of TBytes;
    FNotebookId: string;
    FCurrentSlotId: Integer;
    FFailedAttemptsBeforeUnlock: Integer;
    FLastFailedAtBeforeUnlock: string;
    FMigrationBackup: string;
    procedure TakeMasterKey(var Key: TBytes);
    procedure WipeKeys;
    procedure CheckUnlocked;
    function FindPasswordSlot(const Password: TBytes; out SlotId: Integer;
      out Master: TBytes; out Corrupt: Boolean): Boolean;
    procedure RecordFailedAttempt;
    procedure RecordSuccessfulUnlock(SlotId: Integer);
    function Authenticate(const Password: TBytes): Integer;
    function BuildSlot(SlotId: Integer; const Kind: string;
      const SecretBytes, Master, LabelKey: TBytes; const ALabel: string;
      const Kdf: TKdfParams): TKeySlotRecord;
    function AddSlotInternal(const Kind: string; const SecretBytes: TBytes;
      const ALabel: string; const Kdf: TKdfParams): Integer;
  public
    { Internal: wraps an open store, locked. Use CreateNotebook or
      OpenNotebook instead. Takes ownership of AStore. }
    constructor CreateInternal(AStore: TStore);
    { Creates the file with one password slot (slot 1). Fails if the file
      exists. Kdf usually comes from CalibrateKdf. }
    class function CreateNotebook(const FileName: string; const Password: TBytes;
      const SlotLabel: string; const Kdf: TKdfParams): TVault;
    { Opens and unlocks. Raises EVaultWrongPassword (the attempt is counted
      in the file), EStoreNotANotebook, EStoreFormatTooNew, EVaultCorrupt. }
    class function OpenNotebook(const FileName: string;
      const Password: TBytes): TVault;
    destructor Destroy; override;

    procedure Lock;
    { Accepts a password or a recovery key (in any accepted spelling). }
    procedure Unlock(const Password: TBytes);
    function IsLocked: Boolean;

    { Cryptography with the vault's subkeys. Raise EVaultLocked when locked. }
    function SealWith(Kind: TVaultKeyKind; const AAD, Plain: TBytes): TBytes;
    function OpenWith(Kind: TVaultKeyKind; const AAD, Sealed: TBytes): TBytes;
    function MacWith(Kind: TVaultKeyKind; const Data: TBytes): TBytes;

    function SlotIds: TSlotIdArray;
    function SlotLabel(SlotId: Integer): string;
    { SlotKindPassword or SlotKindRecovery. }
    function SlotKind(SlotId: Integer): string;

    { RF04: re-wraps the master key of the slot that CurrentPassword opens
      and returns that slot's number. Only the 32-byte master key is
      re-encrypted. Not for recovery slots. }
    function ChangePassword(const CurrentPassword, NewPassword: TBytes;
      const Kdf: TKdfParams): Integer;
    { RF06: adds a password slot in the lowest free number; returns it. }
    function AddSlot(const AuthPassword, NewPassword: TBytes;
      const ALabel: string; const Kdf: TKdfParams): Integer;
    { RF06: removes a slot. Never the last one. }
    procedure RemoveSlot(SlotId: Integer; const AuthPassword: TBytes);
    { Generates a recovery key, stores it in a new recovery slot and
      returns the slot number. RecoveryKey receives the key in display
      form (XXXX-XXXX-...) as ASCII bytes; the caller shows it once and
      wipes it. }
    function AddRecoveryKey(const AuthPassword: TBytes; const Kdf: TKdfParams;
      out RecoveryKey: TBytes): Integer;
    { RF07, in three steps, driven by uRekey.RekeyNotebook (use that, not
      these, so the content is re-encrypted too):
      1. PrepareRekey verifies every kept slot with its own password and
         builds a new master key, new subkeys and the new slot rows.
         Nothing is written (except a failed-attempt count on a wrong
         password).
      2. Inside the caller's transaction, the caller re-encrypts the
         content with PlanSeal / PlanMac and calls ApplyRekeySlots.
      3. After the commit, FinishRekey switches the vault to the new keys.
      WipeRekeyPlan must be called on every path (FinishRekey does it). }
    function PrepareRekey(const Keep: TSlotPasswordArray;
      const Kdf: TKdfParams): TRekeyPlan;
    procedure ApplyRekeySlots(const Plan: TRekeyPlan);
    procedure FinishRekey(var Plan: TRekeyPlan);
    function PlanSeal(const Plan: TRekeyPlan; Kind: TVaultKeyKind;
      const AAD, Plain: TBytes): TBytes;
    function PlanMac(const Plan: TRekeyPlan; Kind: TVaultKeyKind;
      const Data: TBytes): TBytes;

    property NotebookId: string read FNotebookId;
    { The slot that unlocked the vault. }
    property CurrentSlotId: Integer read FCurrentSlotId;
    { Wrong passwords recorded since the previous successful unlock,
      captured at the last Unlock (RF73). }
    property FailedAttemptsBeforeUnlock: Integer read FFailedAttemptsBeforeUnlock;
    { UTC, ISO 8601; empty when there were none. }
    property LastFailedAtBeforeUnlock: string read FLastFailedAtBeforeUnlock;
    { Path of the backup made when this unlock upgraded an older file
      format; empty when no upgrade happened. }
    property MigrationBackup: string read FMigrationBackup;
    property Store: TStore read FStore;
  end;

{ KDF parameters as stored in key_slots.kdf_params,
  e.g. "argon2id;v=19;m=131072;t=6;p=4". }
function FormatKdfParams(const Params: TKdfParams): string;
{ Strict parser; raises EVaultCorrupt on anything unexpected or out of bounds. }
function ParseKdfParams(const S: string): TKdfParams;

function SlotAad(SlotId: Integer): TBytes;
function SlotLabelAad(SlotId: Integer): TBytes;

procedure WipeRekeyPlan(var Plan: TRekeyPlan);

{ A new random recovery key in display form: 32 Crockford base32
  characters in groups of 4 separated by '-', as ASCII bytes. }
function GenerateRecoveryKey: TBytes;
{ True if Input looks like a recovery key. Accepts lower case, spaces and
  dashes anywhere, O for 0 and I/L for 1. Canonical receives the 32
  upper-case characters without separators (what the KDF sees). }
function NormalizeRecoveryKey(const Input: TBytes; out Canonical: TBytes): Boolean;

implementation

uses
  Classes, DateUtils;

resourcestring
  SWrongPassword = 'The password is incorrect.';
  SLocked = 'The notebook is locked.';
  SEmptyPassword = 'The password cannot be empty.';
  SBadKdfParams = 'The notebook file is damaged: a key slot has invalid parameters.';
  SNoSuchSlot = 'Key slot %d does not exist.';
  SSlotsFull = 'This notebook already has the maximum of %d passwords.';
  SLastSlot = 'The last password of a notebook cannot be removed.';
  SRecoverySlotPassword = 'A recovery key cannot be changed. Create a new ' +
    'recovery key and remove the old one instead.';
  SRekeyNothingKept = 'At least one password must be kept.';
  SRekeyDuplicateSlot = 'Key slot %d is listed more than once.';

const
  AadPrefix = 'estrato/v1/';
  KeyInfo: array[TVaultKeyKind] of string = (
    'estrato/v1/subkey/object',
    'estrato/v1/subkey/blob-id',
    'estrato/v1/subkey/slot-label');
  // Crockford base32: no I, L, O, U.
  CrockfordAlphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

{ Helpers }

function Utf8Bytes(const S: string): TBytes;
var
  U: UTF8String;
begin
  U := UTF8String(S);
  Result := nil;
  SetLength(Result, Length(U));
  if Length(U) > 0 then
    Move(U[1], Result[0], Length(U));
end;

function BytesToUtf8(const B: TBytes): string;
var
  U: UTF8String;
begin
  U := '';
  SetLength(U, Length(B));
  if Length(B) > 0 then
    Move(B[0], U[1], Length(B));
  Result := string(U);
end;

function UtcNowIso: string;
begin
  Result := FormatDateTime('yyyy"-"mm"-"dd"T"hh":"nn":"ss"Z"',
    LocalTimeToUniversal(Now));
end;

function SlotAad(SlotId: Integer): TBytes;
begin
  Result := AsciiBytes(AadPrefix + 'slot/' + IntToStr(SlotId));
end;

function SlotLabelAad(SlotId: Integer): TBytes;
begin
  Result := AsciiBytes(AadPrefix + 'slot-label/' + IntToStr(SlotId));
end;

function FormatKdfParams(const Params: TKdfParams): string;
begin
  Result := Format('argon2id;v=19;m=%d;t=%d;p=%d',
    [Params.MemoryKiB, Params.Iterations, Params.Parallelism]);
end;

function ParseKdfParams(const S: string): TKdfParams;
var
  Parts: TStringList;

  function IntField(Index: Integer; const Name: string): Integer;
  var
    Field: string;
  begin
    Field := Parts[Index];
    if Copy(Field, 1, Length(Name) + 1) <> Name + '=' then
      raise EVaultCorrupt.Create(SBadKdfParams);
    if not TryStrToInt(Copy(Field, Length(Name) + 2, MaxInt), Result) then
      raise EVaultCorrupt.Create(SBadKdfParams);
  end;

begin
  Parts := TStringList.Create;
  try
    Parts.StrictDelimiter := True;
    Parts.Delimiter := ';';
    Parts.DelimitedText := S;
    if (Parts.Count <> 5) or (Parts[0] <> 'argon2id') or (Parts[1] <> 'v=19') then
      raise EVaultCorrupt.Create(SBadKdfParams);
    Result.MemoryKiB := IntField(2, 'm');
    Result.Iterations := IntField(3, 't');
    Result.Parallelism := IntField(4, 'p');
  finally
    Parts.Free;
  end;
  if not KdfParamsValid(Result) then
    raise EVaultCorrupt.Create(SBadKdfParams);
end;

function GenerateRecoveryKey: TBytes;
var
  Raw: TBytes;
  Bits: Cardinal;
  BitCount, I, N: Integer;
begin
  Raw := RandomBytes(RecoveryKeyChars * 5 div 8);  // 20 bytes = 160 bits
  Result := nil;
  SetLength(Result, RecoveryKeyChars + RecoveryKeyChars div RecoveryKeyGroup - 1);
  Bits := 0;
  BitCount := 0;
  N := 0;  // characters written (separators excluded)
  for I := 0 to High(Raw) do
  begin
    Bits := ((Bits shl 8) or Raw[I]) and $FFFF;
    Inc(BitCount, 8);
    while BitCount >= 5 do
    begin
      Dec(BitCount, 5);
      if (N > 0) and (N mod RecoveryKeyGroup = 0) then
        Result[N + N div RecoveryKeyGroup - 1] := Ord('-');
      Result[N + N div RecoveryKeyGroup] :=
        Ord(CrockfordAlphabet[((Bits shr BitCount) and 31) + 1]);
      Inc(N);
    end;
  end;
  Wipe(Raw);
end;

function NormalizeRecoveryKey(const Input: TBytes; out Canonical: TBytes): Boolean;
var
  I, N: Integer;
  C: Char;
begin
  Result := False;
  Canonical := nil;
  SetLength(Canonical, RecoveryKeyChars);
  N := 0;
  for I := 0 to High(Input) do
  begin
    C := UpCase(Char(Input[I]));
    case C of
      '-', ' ', #9:
        Continue;
      'O':
        C := '0';
      'I', 'L':
        C := '1';
    end;
    if Pos(C, CrockfordAlphabet) = 0 then
    begin
      Wipe(Canonical);
      Exit;
    end;
    if N = RecoveryKeyChars then  // too long
    begin
      Wipe(Canonical);
      Exit;
    end;
    Canonical[N] := Ord(C);
    Inc(N);
  end;
  if N <> RecoveryKeyChars then
  begin
    Wipe(Canonical);
    Exit;
  end;
  Result := True;
end;

{ TVault }

constructor TVault.CreateInternal(AStore: TStore);
begin
  inherited Create;
  FStore := AStore;
  FNotebookId := FStore.GetMeta(MetaNotebookId);
end;

destructor TVault.Destroy;
begin
  WipeKeys;
  FStore.Free;
  inherited Destroy;
end;

procedure TVault.TakeMasterKey(var Key: TBytes);
var
  Kind: TVaultKeyKind;
begin
  WipeKeys;
  FMasterKey := Key;
  Key := nil;  // the vault owns it now
  LockMemory(FMasterKey);
  for Kind := Low(TVaultKeyKind) to High(TVaultKeyKind) do
  begin
    FSubKeys[Kind] := HkdfSha256(FMasterKey, nil, AsciiBytes(KeyInfo[Kind]), KeySize);
    LockMemory(FSubKeys[Kind]);
  end;
end;

procedure TVault.WipeKeys;
var
  Kind: TVaultKeyKind;
begin
  for Kind := Low(TVaultKeyKind) to High(TVaultKeyKind) do
  begin
    UnlockMemory(FSubKeys[Kind]);
    Wipe(FSubKeys[Kind]);
  end;
  UnlockMemory(FMasterKey);
  Wipe(FMasterKey);
end;

procedure TVault.CheckUnlocked;
begin
  if IsLocked then
    raise EVaultLocked.Create(SLocked);
end;

function TVault.IsLocked: Boolean;
begin
  Result := Length(FMasterKey) = 0;
end;

procedure TVault.Lock;
begin
  WipeKeys;
end;

{ Tries one slot. True and Master set when SecretBytes opens it. }
function TrySlot(const Slot: TKeySlotRecord; const SecretBytes: TBytes;
  out Master: TBytes; var Corrupt: Boolean): Boolean;
var
  Params: TKdfParams;
  Kek: TBytes;
begin
  Result := False;
  Master := nil;
  try
    Params := ParseKdfParams(Slot.KdfParams);
  except
    on EVaultCorrupt do
    begin
      Corrupt := True;
      Exit;
    end;
  end;
  if Length(Slot.Salt) < SaltSize then
  begin
    Corrupt := True;
    Exit;
  end;
  Kek := DeriveKey(SecretBytes, Slot.Salt, Params);
  try
    try
      Master := Open(Kek, SlotAad(Slot.SlotId), Slot.WrappedMasterKey);
    except
      on ECryptoAuthError do
        Exit;  // not this slot
    end;
  finally
    Wipe(Kek);
  end;
  if Length(Master) <> KeySize then
  begin
    Wipe(Master);
    Corrupt := True;
    Exit;
  end;
  Result := True;
end;

function TVault.FindPasswordSlot(const Password: TBytes; out SlotId: Integer;
  out Master: TBytes; out Corrupt: Boolean): Boolean;
var
  Slots: TKeySlotRecords;
  Canonical: TBytes;
  LooksLikeRecovery: Boolean;
  LastSlot: Integer;

  { Tries the slots of one kind, the last used one first. }
  function TryKind(const Kind: string; const SecretBytes: TBytes): Boolean;
  var
    Pass, I: Integer;
  begin
    Result := False;
    for Pass := 0 to 1 do
      for I := 0 to High(Slots) do
      begin
        if Slots[I].Kind <> Kind then
          Continue;
        if (Pass = 0) <> (Slots[I].SlotId = LastSlot) then
          Continue;
        if TrySlot(Slots[I], SecretBytes, Master, Corrupt) then
        begin
          SlotId := Slots[I].SlotId;
          Exit(True);
        end;
      end;
  end;

begin
  Result := False;
  SlotId := 0;
  Master := nil;
  Corrupt := False;
  if Length(Password) = 0 then
    Exit;
  Slots := FStore.LoadKeySlots;
  LastSlot := StrToIntDef(FStore.GetMeta(MetaLastSlot), 0);

  // Decision G: recovery-shaped input tries recovery slots first; other
  // input never pays the Argon2id cost of recovery slots.
  LooksLikeRecovery := NormalizeRecoveryKey(Password, Canonical);
  try
    if LooksLikeRecovery and TryKind(SlotKindRecovery, Canonical) then
      Exit(True);
  finally
    Wipe(Canonical);
  end;
  Result := TryKind(SlotKindPassword, Password);
end;

function TVault.Authenticate(const Password: TBytes): Integer;
var
  Master: TBytes;
  Corrupt, Ok: Boolean;
begin
  CheckUnlocked;
  Ok := FindPasswordSlot(Password, Result, Master, Corrupt);
  try
    Ok := Ok and SecureEquals(Master, FMasterKey);
  finally
    Wipe(Master);
  end;
  if not Ok then
  begin
    RecordFailedAttempt;
    if Corrupt then
      raise EVaultCorrupt.Create(SBadKdfParams)
    else
      raise EVaultWrongPassword.Create(SWrongPassword);
  end;
end;

procedure TVault.RecordFailedAttempt;
begin
  FStore.BeginWrite;
  try
    FStore.SetMeta(MetaFailedAttempts,
      IntToStr(StrToIntDef(FStore.GetMeta(MetaFailedAttempts), 0) + 1));
    FStore.SetMeta(MetaLastFailedAt, UtcNowIso);
    FStore.Commit;
  except
    FStore.Rollback;
    raise;
  end;
end;

procedure TVault.RecordSuccessfulUnlock(SlotId: Integer);
begin
  FFailedAttemptsBeforeUnlock := StrToIntDef(FStore.GetMeta(MetaFailedAttempts), 0);
  FLastFailedAtBeforeUnlock := FStore.GetMeta(MetaLastFailedAt);
  FCurrentSlotId := SlotId;
  FStore.BeginWrite;
  try
    FStore.SetMeta(MetaFailedAttempts, '0');
    FStore.SetMeta(MetaLastFailedAt, '');
    FStore.SetMeta(MetaLastSlot, IntToStr(SlotId));
    FStore.Commit;
  except
    FStore.Rollback;
    raise;
  end;
end;

procedure TVault.Unlock(const Password: TBytes);
var
  SlotId: Integer;
  Master: TBytes;
  Corrupt: Boolean;
begin
  if FindPasswordSlot(Password, SlotId, Master, Corrupt) then
  begin
    TakeMasterKey(Master);
    RecordSuccessfulUnlock(SlotId);
    // Decision K: upgrade older files only after a successful unlock,
    // with an encrypted backup copy made first.
    FMigrationBackup := '';
    if FStore.NeedsMigration then
      FMigrationBackup := FStore.MigrateToCurrent;
  end
  else
  begin
    RecordFailedAttempt;
    if Corrupt then
      raise EVaultCorrupt.Create(SBadKdfParams)
    else
      raise EVaultWrongPassword.Create(SWrongPassword);
  end;
end;

function TVault.BuildSlot(SlotId: Integer; const Kind: string;
  const SecretBytes, Master, LabelKey: TBytes; const ALabel: string;
  const Kdf: TKdfParams): TKeySlotRecord;
var
  Kek: TBytes;
begin
  Result.SlotId := SlotId;
  Result.Kind := Kind;
  Result.KdfParams := FormatKdfParams(Kdf);
  Result.Salt := RandomBytes(SaltSize);
  Kek := DeriveKey(SecretBytes, Result.Salt, Kdf);
  try
    Result.WrappedMasterKey := Seal(Kek, SlotAad(SlotId), Master);
  finally
    Wipe(Kek);
  end;
  Result.SealedLabel := Seal(LabelKey, SlotLabelAad(SlotId), Utf8Bytes(ALabel));
end;

class function TVault.CreateNotebook(const FileName: string;
  const Password: TBytes; const SlotLabel: string; const Kdf: TKdfParams): TVault;
var
  NewStore: TStore;
  Master: TBytes;
  Slot: TKeySlotRecord;
begin
  if Length(Password) = 0 then
    raise EVaultError.Create(SEmptyPassword);
  if not KdfParamsValid(Kdf) then
    raise EVaultError.Create(SBadKdfParams);

  // The store comes back with a write transaction open: the file only
  // becomes a valid notebook when the first slot is committed with it.
  NewStore := TStore.CreateNew(FileName);
  Result := nil;
  try
    Result := TVault.CreateInternal(NewStore);
    Master := RandomBytes(KeySize);
    Result.TakeMasterKey(Master);
    Slot := Result.BuildSlot(1, SlotKindPassword, Password, Result.FMasterKey,
      Result.FSubKeys[vkSlotLabel], SlotLabel, Kdf);
    NewStore.PutKeySlot(Slot);
    NewStore.SetMeta(MetaLastSlot, IntToStr(Slot.SlotId));
    NewStore.Commit;
    Result.FCurrentSlotId := Slot.SlotId;
  except
    Wipe(Master);
    if Result <> nil then
      Result.Free  // also frees the store and rolls back
    else
      NewStore.Free;
    DeleteFile(FileName);
    raise;
  end;
end;

class function TVault.OpenNotebook(const FileName: string;
  const Password: TBytes): TVault;
begin
  Result := TVault.CreateInternal(TStore.OpenExisting(FileName));
  try
    Result.Unlock(Password);
  except
    Result.Free;
    raise;
  end;
end;

function TVault.SealWith(Kind: TVaultKeyKind; const AAD, Plain: TBytes): TBytes;
begin
  CheckUnlocked;
  Result := Seal(FSubKeys[Kind], AAD, Plain);
end;

function TVault.OpenWith(Kind: TVaultKeyKind; const AAD, Sealed: TBytes): TBytes;
begin
  CheckUnlocked;
  Result := Open(FSubKeys[Kind], AAD, Sealed);
end;

function TVault.MacWith(Kind: TVaultKeyKind; const Data: TBytes): TBytes;
begin
  CheckUnlocked;
  Result := HmacSha256(FSubKeys[Kind], Data);
end;

function FindSlotIndex(const Slots: TKeySlotRecords; SlotId: Integer): Integer;
var
  I: Integer;
begin
  for I := 0 to High(Slots) do
    if Slots[I].SlotId = SlotId then
      Exit(I);
  Result := -1;
end;

function TVault.SlotIds: TSlotIdArray;
var
  Slots: TKeySlotRecords;
  I: Integer;
begin
  Slots := FStore.LoadKeySlots;
  Result := nil;
  SetLength(Result, Length(Slots));
  for I := 0 to High(Slots) do
    Result[I] := Slots[I].SlotId;
end;

function TVault.SlotLabel(SlotId: Integer): string;
var
  Slots: TKeySlotRecords;
  I: Integer;
begin
  CheckUnlocked;
  Slots := FStore.LoadKeySlots;
  I := FindSlotIndex(Slots, SlotId);
  if I < 0 then
    raise EVaultError.CreateFmt(SNoSuchSlot, [SlotId]);
  Result := BytesToUtf8(OpenWith(vkSlotLabel, SlotLabelAad(SlotId),
    Slots[I].SealedLabel));
end;

function TVault.SlotKind(SlotId: Integer): string;
var
  Slots: TKeySlotRecords;
  I: Integer;
begin
  Slots := FStore.LoadKeySlots;
  I := FindSlotIndex(Slots, SlotId);
  if I < 0 then
    raise EVaultError.CreateFmt(SNoSuchSlot, [SlotId]);
  Result := Slots[I].Kind;
end;

function TVault.ChangePassword(const CurrentPassword, NewPassword: TBytes;
  const Kdf: TKdfParams): Integer;
var
  Slots: TKeySlotRecords;
  SlotId, I: Integer;
  Slot: TKeySlotRecord;
begin
  CheckUnlocked;
  if Length(NewPassword) = 0 then
    raise EVaultError.Create(SEmptyPassword);
  if not KdfParamsValid(Kdf) then
    raise EVaultError.Create(SBadKdfParams);
  SlotId := Authenticate(CurrentPassword);

  Slots := FStore.LoadKeySlots;
  I := FindSlotIndex(Slots, SlotId);
  if Slots[I].Kind <> SlotKindPassword then
    raise EVaultError.Create(SRecoverySlotPassword);
  Slot := BuildSlot(SlotId, SlotKindPassword, NewPassword, FMasterKey,
    FSubKeys[vkSlotLabel], SlotLabel(SlotId), Kdf);
  FStore.BeginWrite;
  try
    FStore.PutKeySlot(Slot);
    FStore.Commit;
  except
    FStore.Rollback;
    raise;
  end;
  Result := SlotId;
end;

function TVault.AddSlotInternal(const Kind: string; const SecretBytes: TBytes;
  const ALabel: string; const Kdf: TKdfParams): Integer;
var
  Slots: TKeySlotRecords;
  Slot: TKeySlotRecord;
begin
  Slots := FStore.LoadKeySlots;
  if Length(Slots) >= MaxKeySlots then
    raise EVaultSlotsFull.CreateFmt(SSlotsFull, [MaxKeySlots]);
  Result := 1;
  while FindSlotIndex(Slots, Result) >= 0 do
    Inc(Result);
  Slot := BuildSlot(Result, Kind, SecretBytes, FMasterKey,
    FSubKeys[vkSlotLabel], ALabel, Kdf);
  FStore.BeginWrite;
  try
    FStore.PutKeySlot(Slot);
    FStore.Commit;
  except
    FStore.Rollback;
    raise;
  end;
end;

function TVault.AddSlot(const AuthPassword, NewPassword: TBytes;
  const ALabel: string; const Kdf: TKdfParams): Integer;
begin
  CheckUnlocked;
  if Length(NewPassword) = 0 then
    raise EVaultError.Create(SEmptyPassword);
  if not KdfParamsValid(Kdf) then
    raise EVaultError.Create(SBadKdfParams);
  if Length(FStore.LoadKeySlots) >= MaxKeySlots then
    raise EVaultSlotsFull.CreateFmt(SSlotsFull, [MaxKeySlots]);
  Authenticate(AuthPassword);
  Result := AddSlotInternal(SlotKindPassword, NewPassword, ALabel, Kdf);
end;

function TVault.AddRecoveryKey(const AuthPassword: TBytes; const Kdf: TKdfParams;
  out RecoveryKey: TBytes): Integer;
var
  Canonical: TBytes;
begin
  RecoveryKey := nil;
  CheckUnlocked;
  if not KdfParamsValid(Kdf) then
    raise EVaultError.Create(SBadKdfParams);
  if Length(FStore.LoadKeySlots) >= MaxKeySlots then
    raise EVaultSlotsFull.CreateFmt(SSlotsFull, [MaxKeySlots]);
  Authenticate(AuthPassword);

  RecoveryKey := GenerateRecoveryKey;
  try
    NormalizeRecoveryKey(RecoveryKey, Canonical);
    try
      Result := AddSlotInternal(SlotKindRecovery, Canonical, RecoveryKeyLabel, Kdf);
    finally
      Wipe(Canonical);
    end;
  except
    Wipe(RecoveryKey);
    raise;
  end;
end;

procedure TVault.RemoveSlot(SlotId: Integer; const AuthPassword: TBytes);
var
  Slots: TKeySlotRecords;
begin
  CheckUnlocked;
  // Decision F: any valid password authorises, including the slot's own.
  Authenticate(AuthPassword);
  Slots := FStore.LoadKeySlots;
  if FindSlotIndex(Slots, SlotId) < 0 then
    raise EVaultError.CreateFmt(SNoSuchSlot, [SlotId]);
  if Length(Slots) <= 1 then
    raise EVaultLastSlot.Create(SLastSlot);
  FStore.BeginWrite;
  try
    FStore.DeleteKeySlot(SlotId);
    if StrToIntDef(FStore.GetMeta(MetaLastSlot), 0) = SlotId then
      FStore.SetMeta(MetaLastSlot, '0');
    FStore.Commit;
  except
    FStore.Rollback;
    raise;
  end;
  if FCurrentSlotId = SlotId then
    FCurrentSlotId := 0;
end;

procedure WipeRekeyPlan(var Plan: TRekeyPlan);
var
  Kind: TVaultKeyKind;
begin
  Wipe(Plan.NewMaster);
  for Kind := Low(TVaultKeyKind) to High(TVaultKeyKind) do
    Wipe(Plan.NewSubKeys[Kind]);
  Plan.NewSlots := nil;
  Plan.NewCurrentSlot := 0;
end;

function TVault.PrepareRekey(const Keep: TSlotPasswordArray;
  const Kdf: TKdfParams): TRekeyPlan;
var
  Slots: TKeySlotRecords;
  Secrets: array of TBytes;
  Labels: array of string;
  Master, Canonical: TBytes;
  I, J, Index: Integer;
  Corrupt, Ok: Boolean;
  Kind: TVaultKeyKind;
begin
  Result := Default(TRekeyPlan);
  CheckUnlocked;
  if Length(Keep) = 0 then
    raise EVaultError.Create(SRekeyNothingKept);
  if not KdfParamsValid(Kdf) then
    raise EVaultError.Create(SBadKdfParams);
  for I := 0 to High(Keep) do
    for J := 0 to I - 1 do
      if Keep[I].SlotId = Keep[J].SlotId then
        raise EVaultError.CreateFmt(SRekeyDuplicateSlot, [Keep[I].SlotId]);

  Slots := FStore.LoadKeySlots;
  Secrets := nil;
  SetLength(Secrets, Length(Keep));
  Labels := nil;
  SetLength(Labels, Length(Keep));
  try
    try
      // 1. Verify every kept slot with its own password, before anything else.
      for I := 0 to High(Keep) do
      begin
        Index := FindSlotIndex(Slots, Keep[I].SlotId);
        if Index < 0 then
          raise EVaultError.CreateFmt(SNoSuchSlot, [Keep[I].SlotId]);
        if (Slots[Index].Kind = SlotKindRecovery) and
          NormalizeRecoveryKey(Keep[I].Password, Canonical) then
          Secrets[I] := Canonical
        else
          Secrets[I] := Copy(Keep[I].Password, 0, Length(Keep[I].Password));
        Canonical := nil;

        Corrupt := False;
        Ok := (Length(Secrets[I]) > 0) and
          TrySlot(Slots[Index], Secrets[I], Master, Corrupt);
        try
          Ok := Ok and SecureEquals(Master, FMasterKey);
        finally
          Wipe(Master);
        end;
        if not Ok then
        begin
          RecordFailedAttempt;
          if Corrupt then
            raise EVaultCorrupt.Create(SBadKdfParams)
          else
            raise EVaultWrongPassword.Create(SWrongPassword);
        end;
        Labels[I] := SlotLabel(Keep[I].SlotId);
      end;

      // 2. New master key and subkeys; wrap the master key for every kept slot.
      Result.NewMaster := RandomBytes(KeySize);
      for Kind := Low(TVaultKeyKind) to High(TVaultKeyKind) do
        Result.NewSubKeys[Kind] := HkdfSha256(Result.NewMaster, nil,
          AsciiBytes(KeyInfo[Kind]), KeySize);
      SetLength(Result.NewSlots, Length(Keep));
      for I := 0 to High(Keep) do
      begin
        Index := FindSlotIndex(Slots, Keep[I].SlotId);
        Result.NewSlots[I] := BuildSlot(Keep[I].SlotId, Slots[Index].Kind,
          Secrets[I], Result.NewMaster, Result.NewSubKeys[vkSlotLabel],
          Labels[I], Kdf);
      end;
      if FindSlotIndex(Result.NewSlots, FCurrentSlotId) >= 0 then
        Result.NewCurrentSlot := FCurrentSlotId
      else
        Result.NewCurrentSlot := Result.NewSlots[0].SlotId;
    except
      WipeRekeyPlan(Result);
      raise;
    end;
  finally
    for I := 0 to High(Secrets) do
      Wipe(Secrets[I]);
  end;
end;

procedure TVault.ApplyRekeySlots(const Plan: TRekeyPlan);
var
  Slots: TKeySlotRecords;
  I: Integer;
begin
  // Inside the caller's transaction.
  Slots := FStore.LoadKeySlots;
  for I := 0 to High(Slots) do
    FStore.DeleteKeySlot(Slots[I].SlotId);
  for I := 0 to High(Plan.NewSlots) do
    FStore.PutKeySlot(Plan.NewSlots[I]);
  FStore.SetMeta(MetaLastSlot, IntToStr(Plan.NewCurrentSlot));
end;

procedure TVault.FinishRekey(var Plan: TRekeyPlan);
var
  Master: TBytes;
begin
  Master := Copy(Plan.NewMaster, 0, Length(Plan.NewMaster));
  TakeMasterKey(Master);  // derives the same subkeys again from it
  FCurrentSlotId := Plan.NewCurrentSlot;
  WipeRekeyPlan(Plan);
end;

function TVault.PlanSeal(const Plan: TRekeyPlan; Kind: TVaultKeyKind;
  const AAD, Plain: TBytes): TBytes;
begin
  Result := Seal(Plan.NewSubKeys[Kind], AAD, Plain);
end;

function TVault.PlanMac(const Plan: TRekeyPlan; Kind: TVaultKeyKind;
  const Data: TBytes): TBytes;
begin
  Result := HmacSha256(Plan.NewSubKeys[Kind], Data);
end;

end.
