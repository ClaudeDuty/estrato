unit uTestVault;

{ Tests for uVault: create, open, lock, unlock, failed attempts and
  tampering. Uses a cheap Argon2id cost to keep the suite fast. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpcunit, testregistry, uCrypto, uStore, uVault, uTestHelpers;

type
  TVaultTest = class(TTestCase)
  private
    FPath: string;
    function Pw(const S: string): TBytes;
    procedure CreateDefault;
    procedure ExpectWrongPassword(const Attempt: string);
    procedure TamperSlot(const KdfParams: string; FlipWrappedKeyByte: Boolean);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestEncryptCloseReopenRoundTrip;
    procedure TestNotebookIdIsStable;
    procedure TestWrongPasswordRejected;
    procedure TestFailedAttemptsReportedAndReset;
    procedure TestLockAndUnlock;
    procedure TestSlotLabelRoundTrip;
    procedure TestNothingInClearInFile;
    procedure TestTamperedWrappedKeyRejected;
    procedure TestExtremeKdfParamsRejected;
    procedure TestEmptyPasswordRejected;
    procedure TestCreateRefusesExistingFile;
    procedure TestKdfParamsTextRoundTrip;
    procedure TestKdfParamsParserIsStrict;
  end;

implementation

const
  Password = 'correct horse battery staple';

function TVaultTest.Pw(const S: string): TBytes;
begin
  Result := AsciiBytes(S);
end;

procedure TVaultTest.SetUp;
begin
  FPath := TempNotebookPath;
end;

procedure TVaultTest.TearDown;
begin
  DeleteNotebookFiles(FPath);
end;

procedure TVaultTest.CreateDefault;
begin
  TVault.CreateNotebook(FPath, Pw(Password), 'Personal', CheapKdf).Free;
end;

procedure TVaultTest.ExpectWrongPassword(const Attempt: string);
begin
  try
    TVault.OpenNotebook(FPath, Pw(Attempt)).Free;
    Fail('Opening with "' + Attempt + '" should fail');
  except
    on EVaultWrongPassword do
      ; // expected
  end;
end;

procedure TVaultTest.TamperSlot(const KdfParams: string; FlipWrappedKeyByte: Boolean);
var
  Store: TStore;
  Slots: TKeySlotRecords;
begin
  Store := TStore.OpenExisting(FPath);
  try
    Slots := Store.LoadKeySlots;
    if KdfParams <> '' then
      Slots[0].KdfParams := KdfParams;
    if FlipWrappedKeyByte then
      Slots[0].WrappedMasterKey[NonceSize + 3] :=
        Slots[0].WrappedMasterKey[NonceSize + 3] xor $01;
    Store.BeginWrite;
    Store.PutKeySlot(Slots[0]);
    Store.Commit;
  finally
    Store.Free;
  end;
end;

procedure TVaultTest.TestEncryptCloseReopenRoundTrip;
var
  Vault: TVault;
  AAD, Sealed: TBytes;
begin
  AAD := AsciiBytes('estrato/v1/content/test');
  Vault := TVault.CreateNotebook(FPath, Pw(Password), 'Personal', CheapKdf);
  try
    Sealed := Vault.SealWith(vkObject, AAD, AsciiBytes('hello, notebook'));
  finally
    Vault.Free;
  end;

  Vault := TVault.OpenNotebook(FPath, Pw(Password));
  try
    AssertEquals('Decrypted after reopening', 'hello, notebook',
      BytesToAscii(Vault.OpenWith(vkObject, AAD, Sealed)));
    AssertEquals('Unlocked with slot 1', 1, Vault.CurrentSlotId);
  finally
    Vault.Free;
  end;
end;

procedure TVaultTest.TestNotebookIdIsStable;
var
  Vault: TVault;
  Id: string;
begin
  Vault := TVault.CreateNotebook(FPath, Pw(Password), 'Personal', CheapKdf);
  try
    Id := Vault.NotebookId;
  finally
    Vault.Free;
  end;
  Vault := TVault.OpenNotebook(FPath, Pw(Password));
  try
    AssertEquals('Same notebook id', Id, Vault.NotebookId);
  finally
    Vault.Free;
  end;
end;

procedure TVaultTest.TestWrongPasswordRejected;
begin
  CreateDefault;
  ExpectWrongPassword('wrong password');
  ExpectWrongPassword('Correct horse battery staple');  // case matters
end;

procedure TVaultTest.TestFailedAttemptsReportedAndReset;
var
  Vault: TVault;
begin
  CreateDefault;
  ExpectWrongPassword('one');
  ExpectWrongPassword('two');
  ExpectWrongPassword('three');

  Vault := TVault.OpenNotebook(FPath, Pw(Password));
  try
    AssertEquals('Three failed attempts reported', 3, Vault.FailedAttemptsBeforeUnlock);
    AssertTrue('Time of the last failed attempt is recorded',
      Vault.LastFailedAtBeforeUnlock <> '');
  finally
    Vault.Free;
  end;

  Vault := TVault.OpenNotebook(FPath, Pw(Password));
  try
    AssertEquals('Counter was reset', 0, Vault.FailedAttemptsBeforeUnlock);
    AssertEquals('No last failed time', '', Vault.LastFailedAtBeforeUnlock);
  finally
    Vault.Free;
  end;
end;

procedure TVaultTest.TestLockAndUnlock;
var
  Vault: TVault;
  AAD, Sealed: TBytes;
begin
  AAD := AsciiBytes('estrato/v1/content/test');
  Vault := TVault.CreateNotebook(FPath, Pw(Password), 'Personal', CheapKdf);
  try
    Sealed := Vault.SealWith(vkObject, AAD, AsciiBytes('before lock'));
    AssertFalse('Unlocked after create', Vault.IsLocked);

    Vault.Lock;
    AssertTrue('Locked', Vault.IsLocked);
    try
      Vault.OpenWith(vkObject, AAD, Sealed);
      Fail('Using a locked vault should raise EVaultLocked');
    except
      on EVaultLocked do
        ; // expected
    end;

    try
      Vault.Unlock(Pw('wrong password'));
      Fail('Unlock with a wrong password should fail');
    except
      on EVaultWrongPassword do
        ; // expected
    end;
    AssertTrue('Still locked after a wrong password', Vault.IsLocked);

    Vault.Unlock(Pw(Password));
    AssertFalse('Unlocked again', Vault.IsLocked);
    AssertEquals('Same keys after unlock', 'before lock',
      BytesToAscii(Vault.OpenWith(vkObject, AAD, Sealed)));
    AssertEquals('The wrong unlock was counted', 1, Vault.FailedAttemptsBeforeUnlock);
  finally
    Vault.Free;
  end;
end;

procedure TVaultTest.TestSlotLabelRoundTrip;
var
  Vault: TVault;
  Ids: TSlotIdArray;
begin
  TVault.CreateNotebook(FPath, Pw(Password), 'Pessoal', CheapKdf).Free;
  Vault := TVault.OpenNotebook(FPath, Pw(Password));
  try
    Ids := Vault.SlotIds;
    AssertEquals('One slot', 1, Length(Ids));
    AssertEquals('Slot 1', 1, Ids[0]);
    AssertEquals('Label', 'Pessoal', Vault.SlotLabel(1));
  finally
    Vault.Free;
  end;
end;

procedure TVaultTest.TestNothingInClearInFile;
const
  PasswordMarker = 'PasswordMarker4821';
  LabelMarker = 'LabelMarker7395';
begin
  TVault.CreateNotebook(FPath, Pw(PasswordMarker), LabelMarker, CheapKdf).Free;
  AssertFalse('Password must not be in the file',
    FileContainsAscii(FPath, PasswordMarker));
  AssertFalse('Label must not be in the file',
    FileContainsAscii(FPath, LabelMarker));
  AssertTrue('Sanity check: the format name is in the file (meta is plain text)',
    FileContainsAscii(FPath, 'AES-256-GCM'));
end;

procedure TVaultTest.TestTamperedWrappedKeyRejected;
begin
  CreateDefault;
  TamperSlot('', True);
  ExpectWrongPassword(Password);
end;

procedure TVaultTest.TestExtremeKdfParamsRejected;
var
  Start: QWord;
begin
  CreateDefault;
  // 900 GiB: must be refused before any allocation.
  TamperSlot('argon2id;v=19;m=943718400;t=3;p=4', False);
  Start := GetTickCount64;
  try
    TVault.OpenNotebook(FPath, Pw(Password)).Free;
    Fail('Absurd KDF parameters should be refused');
  except
    on EVaultCorrupt do
      ; // expected
  end;
  AssertTrue('Refused quickly', GetTickCount64 - Start < 2000);
end;

procedure TVaultTest.TestEmptyPasswordRejected;
begin
  try
    TVault.CreateNotebook(FPath, nil, 'Personal', CheapKdf).Free;
    Fail('An empty password should be refused');
  except
    on EVaultError do
      ; // expected
  end;
  AssertFalse('No file created', FileExists(FPath));
end;

procedure TVaultTest.TestCreateRefusesExistingFile;
begin
  CreateDefault;
  try
    TVault.CreateNotebook(FPath, Pw('another'), 'Other', CheapKdf).Free;
    Fail('Creating over an existing notebook should fail');
  except
    on EStoreAlreadyExists do
      ; // expected
  end;
  // The original notebook still opens with its password.
  TVault.OpenNotebook(FPath, Pw(Password)).Free;
end;

procedure TVaultTest.TestKdfParamsTextRoundTrip;
var
  P: TKdfParams;
begin
  AssertEquals('Format', 'argon2id;v=19;m=131072;t=6;p=4',
    FormatKdfParams(KdfParams(131072, 6, 4)));
  P := ParseKdfParams('argon2id;v=19;m=131072;t=6;p=4');
  AssertEquals('m', 131072, P.MemoryKiB);
  AssertEquals('t', 6, P.Iterations);
  AssertEquals('p', 4, P.Parallelism);
end;

procedure TVaultTest.TestKdfParamsParserIsStrict;
const
  Bad: array[0..9] of string = (
    '',
    'argon2i;v=19;m=1024;t=1;p=1',     // wrong algorithm
    'argon2id;v=16;m=1024;t=1;p=1',    // wrong version
    'argon2id;v=19;t=1;m=1024;p=1',    // wrong order
    'argon2id;v=19;m=1024;t=1',        // missing field
    'argon2id;v=19;m=1024;t=1;p=1;x=0',// extra field
    'argon2id;v=19;m=abc;t=1;p=1',     // not a number
    'argon2id;v=19;m=1024;t=0;p=1',    // zero iterations
    'argon2id;v=19;m=1024;t=101;p=1',  // too many iterations
    'argon2id;v=19;m=1024;t=1;p=17');  // too much parallelism
var
  I: Integer;
begin
  for I := Low(Bad) to High(Bad) do
    try
      ParseKdfParams(Bad[I]);
      Fail('Should reject: "' + Bad[I] + '"');
    except
      on EVaultCorrupt do
        ; // expected
    end;
end;

initialization
  RegisterTest(TVaultTest);

end.
