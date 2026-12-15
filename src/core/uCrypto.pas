unit uCrypto;

{ Cryptographic primitives for Estrato.

  This unit is the only place that talks to the crypto library
  (CryptoLib4Pascal, which also provides Argon2 through HashLib4Pascal).
  Nothing here implements a primitive by hand: every function is a thin,
  checked wrapper around the library.

  Rules:
  - Keys, passwords and plaintext travel as TBytes, never as String.
  - Callers wipe their own buffers with Wipe when done.
  - Seal always draws a fresh random nonce; there is deliberately no way
    to encrypt with a caller-chosen nonce. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

const
  KeySize = 32;      // AES-256 key, master key, KEK and subkeys
  NonceSize = 12;    // AES-GCM nonce (96 bits, random per message)
  TagSize = 16;      // AES-GCM authentication tag (128 bits)
  SaltSize = 16;     // Argon2id salt
  HashSize = 32;     // SHA-256 and HMAC-SHA256 output

  // Sealed data layout: nonce || ciphertext || tag
  SealOverhead = NonceSize + TagSize;

  DefaultKdfMemoryKiB = 128 * 1024;  // 128 MiB
  DefaultKdfParallelism = 4;
  MinKdfIterations = 3;

  // Upper bounds accepted anywhere. KDF parameters are stored in clear in
  // the notebook file, so a tampered file must not be able to make us
  // allocate absurd amounts of memory or spin for minutes.
  MaxKdfMemoryKiB = 4 * 1024 * 1024;  // 4 GiB
  MaxKdfIterations = 100;
  MaxKdfParallelism = 16;

type
  ECryptoError = class(Exception);
  { Raised by Open when the data was altered, truncated, or the key or
    associated data are wrong. The message never says which. }
  ECryptoAuthError = class(ECryptoError);

  { Argon2id cost parameters. Stored next to each key slot so they can
    change over time without breaking existing notebooks. }
  TKdfParams = record
    MemoryKiB: Integer;
    Iterations: Integer;
    Parallelism: Integer;
  end;

function KdfParams(MemoryKiB, Iterations, Parallelism: Integer): TKdfParams;

{ True when the parameters are within the accepted bounds. }
function KdfParamsValid(const Params: TKdfParams): Boolean;

{ Cryptographically secure random bytes from the operating system. }
function RandomBytes(Count: Integer): TBytes;

{ Password -> 32-byte key with Argon2id (version 0x13). Salt must be at
  least SaltSize bytes. }
function DeriveKey(const Password, Salt: TBytes; const Params: TKdfParams): TBytes;

{ Full Argon2id with optional secret and associated data. Used by
  DeriveKey and by the known-answer tests (RFC 9106). }
function Argon2id(const Password, Salt, Secret, AssociatedData: TBytes;
  const Params: TKdfParams; OutLen: Integer): TBytes;

{ Measures this machine and returns Argon2id parameters that take about
  TargetMs, with at least MinKdfIterations iterations. }
function CalibrateKdf(TargetMs: Integer;
  MemoryKiB: Integer = DefaultKdfMemoryKiB;
  Parallelism: Integer = DefaultKdfParallelism): TKdfParams;

{ HKDF-SHA256 (RFC 5869). Salt may be empty.
  Known limit: the library's THkdfParameters and THkdfBytesGenerator keep
  internal copies of the key material and offer no way to wipe them;
  those copies are freed, not zeroed, when the call returns. }
function HkdfSha256(const Key, Salt, Info: TBytes; OutLen: Integer): TBytes;

function HmacSha256(const Key, Data: TBytes): TBytes;
function Sha256(const Data: TBytes): TBytes;

{ AES-256-GCM with a fresh random nonce. Returns nonce || ciphertext || tag. }
function Seal(const Key, AAD, Plain: TBytes): TBytes;

{ Reverses Seal. Raises ECryptoAuthError if anything does not verify. }
function Open(const Key, AAD, Sealed: TBytes): TBytes;

{ Constant-time comparison, for keys and MACs. False if lengths differ. }
function SecureEquals(const A, B: TBytes): Boolean;

{ Overwrites the buffer with zeros and releases it. }
procedure Wipe(var Buf: TBytes);

{ Best effort: keep the buffer out of the page file (VirtualLock on
  Windows). Returns False where unsupported or when the OS refuses. }
function LockMemory(const Buf: TBytes): Boolean;
procedure UnlockMemory(const Buf: TBytes);

{ Helper for building byte strings such as AAD and HKDF info labels.
  Not for passwords or note text. }
function AsciiBytes(const S: AnsiString): TBytes;

implementation

uses
  {$IFDEF WINDOWS}
  Windows,
  {$ENDIF}
  Math,
  ClpCryptoLibExceptions,
  ClpArrayUtilities,
  ClpOSRandomProvider,
  ClpIKeyParameter,
  ClpKeyParameter,
  ClpIAeadParameters,
  ClpAeadParameters,
  ClpAesUtilities,
  ClpIGcmBlockCipher,
  ClpGcmBlockCipher,
  ClpIDigest,
  ClpDigestUtilities,
  ClpIMac,
  ClpHMac,
  ClpIHkdfParameters,
  ClpHkdfParameters,
  ClpIHkdfBytesGenerator,
  ClpHkdfBytesGenerator,
  ClpIArgon2ParametersGenerator,
  ClpArgon2ParametersGenerator;

resourcestring
  SInvalidKeySize = 'Invalid key size: %d bytes (expected %d).';
  SInvalidSaltSize = 'Invalid salt size: %d bytes (at least %d required).';
  SInvalidKdfParams = 'Invalid key derivation parameters.';
  SInvalidLength = 'Invalid output length: %d.';
  SEmptyPassword = 'The password cannot be empty.';
  SAuthFailed = 'Decryption failed: the data is damaged or the key is wrong.';

procedure CheckKey(const Key: TBytes);
begin
  if Length(Key) <> KeySize then
    raise ECryptoError.CreateFmt(SInvalidKeySize, [Length(Key), KeySize]);
end;

function KdfParams(MemoryKiB, Iterations, Parallelism: Integer): TKdfParams;
begin
  Result.MemoryKiB := MemoryKiB;
  Result.Iterations := Iterations;
  Result.Parallelism := Parallelism;
end;

function KdfParamsValid(const Params: TKdfParams): Boolean;
begin
  Result := (Params.Parallelism >= 1) and (Params.Parallelism <= MaxKdfParallelism) and
    (Params.Iterations >= 1) and (Params.Iterations <= MaxKdfIterations) and
    (Params.MemoryKiB >= 8 * Params.Parallelism) and
    (Params.MemoryKiB <= MaxKdfMemoryKiB);
end;

function RandomBytes(Count: Integer): TBytes;
begin
  if Count < 0 then
    raise ECryptoError.CreateFmt(SInvalidLength, [Count]);
  Result := nil;
  SetLength(Result, Count);
  if Count > 0 then
    TOSRandomProvider.Instance.GetBytes(Result);
end;

function Argon2id(const Password, Salt, Secret, AssociatedData: TBytes;
  const Params: TKdfParams; OutLen: Integer): TBytes;
var
  Generator: IArgon2ParametersGenerator;
  KeyParam: IKeyParameter;
begin
  if not KdfParamsValid(Params) then
    raise ECryptoError.Create(SInvalidKdfParams);
  if OutLen < 4 then
    raise ECryptoError.CreateFmt(SInvalidLength, [OutLen]);

  Generator := TArgon2ParametersGenerator.Create();
  try
    Generator.Init(TCryptoLibArgon2Type.Argon2ID,
      TCryptoLibArgon2Version.Argon2Version13, Password, Salt, Secret,
      AssociatedData, Params.Iterations, Params.MemoryKiB, Params.Parallelism,
      TCryptoLibArgon2MemoryCostType.MemoryAsKB);
    KeyParam := Generator.GenerateDerivedMacParameters(OutLen * 8) as IKeyParameter;
    try
      Result := KeyParam.GetKey();
    finally
      KeyParam.Clear();
    end;
  finally
    Generator.Clear();
  end;
end;

function DeriveKey(const Password, Salt: TBytes; const Params: TKdfParams): TBytes;
begin
  if Length(Password) = 0 then
    raise ECryptoError.Create(SEmptyPassword);
  if Length(Salt) < SaltSize then
    raise ECryptoError.CreateFmt(SInvalidSaltSize, [Length(Salt), SaltSize]);
  Result := Argon2id(Password, Salt, nil, nil, Params, KeySize);
end;

function TimeDeriveKey(const Params: TKdfParams): Int64;
var
  Password, Salt, Key: TBytes;
  Start: QWord;
begin
  Password := RandomBytes(16);
  Salt := RandomBytes(SaltSize);
  try
    Start := GetTickCount64;
    Key := DeriveKey(Password, Salt, Params);
    Result := Int64(GetTickCount64 - Start);
  finally
    Wipe(Key);
    Wipe(Password);
  end;
end;

function CalibrateKdf(TargetMs: Integer; MemoryKiB: Integer;
  Parallelism: Integer): TKdfParams;
var
  OneIteration, TwoIterations, PerIteration, Fixed, Iterations: Int64;
begin
  // Total cost is roughly Fixed + Iterations * PerIteration, where Fixed
  // is allocating the memory and starting threads. The first run is a
  // warm-up; timing t=1 and t=2 separates the two terms.
  TimeDeriveKey(KdfParams(MemoryKiB, 1, Parallelism));
  OneIteration := TimeDeriveKey(KdfParams(MemoryKiB, 1, Parallelism));
  TwoIterations := TimeDeriveKey(KdfParams(MemoryKiB, 2, Parallelism));

  PerIteration := TwoIterations - OneIteration;
  if PerIteration <= 0 then
    PerIteration := Max(Int64(1), OneIteration div 2);
  Fixed := Max(Int64(0), OneIteration - PerIteration);

  if TargetMs <= Fixed then
    Iterations := MinKdfIterations
  else
    Iterations := (TargetMs - Fixed) div PerIteration;
  Iterations := Max(Int64(MinKdfIterations), Min(Int64(MaxKdfIterations), Iterations));
  Result := KdfParams(MemoryKiB, Integer(Iterations), Parallelism);
end;

function HkdfSha256(const Key, Salt, Info: TBytes; OutLen: Integer): TBytes;
var
  Params: IHkdfParameters;
  Generator: IHkdfBytesGenerator;
begin
  if (OutLen < 1) or (OutLen > 255 * HashSize) then
    raise ECryptoError.CreateFmt(SInvalidLength, [OutLen]);
  Result := nil;
  SetLength(Result, OutLen);
  Params := THkdfParameters.Create(Key, Salt, Info);
  Generator := THkdfBytesGenerator.Create(TDigestUtilities.GetDigest('SHA-256'));
  Generator.Init(Params);
  Generator.GenerateBytes(Result, 0, OutLen);
end;

function HmacSha256(const Key, Data: TBytes): TBytes;
var
  Mac: IMac;
  KeyParam: IKeyParameter;
begin
  Mac := THMac.Create(TDigestUtilities.GetDigest('SHA-256'));
  KeyParam := TKeyParameter.Create(Key) as IKeyParameter;
  try
    Mac.Init(KeyParam);
    if Length(Data) > 0 then
      Mac.BlockUpdate(Data, 0, Length(Data));
    Result := Mac.DoFinal();
  finally
    KeyParam.Clear();
    Mac.Clear();
  end;
end;

function Sha256(const Data: TBytes): TBytes;
var
  Digest: IDigest;
begin
  Digest := TDigestUtilities.GetDigest('SHA-256');
  if Length(Data) > 0 then
    Digest.BlockUpdate(Data, 0, Length(Data));
  Result := Digest.DoFinal();
end;

function NewGcm(ForEncryption: Boolean; const KeyParam: IKeyParameter;
  const Nonce, AAD: TBytes): IGcmBlockCipher;
var
  Params: IAeadParameters;
begin
  Params := TAeadParameters.Create(KeyParam, TagSize * 8, Nonce, AAD);
  Result := TGcmBlockCipher.Create(TAesUtilities.CreateEngine());
  Result.Init(ForEncryption, Params);
end;

function Seal(const Key, AAD, Plain: TBytes): TBytes;
var
  Nonce, Output: TBytes;
  KeyParam: IKeyParameter;
  Cipher: IGcmBlockCipher;
  Len: Integer;
begin
  CheckKey(Key);
  Nonce := RandomBytes(NonceSize);
  KeyParam := TKeyParameter.Create(Key) as IKeyParameter;
  try
    Cipher := NewGcm(True, KeyParam, Nonce, AAD);
    Output := nil;
    SetLength(Output, Cipher.GetOutputSize(Length(Plain)));
    Len := 0;
    if Length(Plain) > 0 then
      Len := Cipher.ProcessBytes(Plain, 0, Length(Plain), Output, 0);
    Len := Len + Cipher.DoFinal(Output, Len);
  finally
    KeyParam.Clear();
    Cipher := nil;  // destroying the cipher wipes its key schedule
  end;
  Result := nil;
  SetLength(Result, NonceSize + Len);
  Move(Nonce[0], Result[0], NonceSize);
  if Len > 0 then
    Move(Output[0], Result[NonceSize], Len);
end;

function Open(const Key, AAD, Sealed: TBytes): TBytes;
var
  Nonce, Body: TBytes;
  KeyParam: IKeyParameter;
  Cipher: IGcmBlockCipher;
  Len: Integer;
begin
  CheckKey(Key);
  if Length(Sealed) < SealOverhead then
    raise ECryptoAuthError.Create(SAuthFailed);
  Nonce := Copy(Sealed, 0, NonceSize);
  Body := Copy(Sealed, NonceSize, Length(Sealed) - NonceSize);
  Result := nil;
  KeyParam := TKeyParameter.Create(Key) as IKeyParameter;
  try
    try
      Cipher := NewGcm(False, KeyParam, Nonce, AAD);
      SetLength(Result, Cipher.GetOutputSize(Length(Body)));
      Len := Cipher.ProcessBytes(Body, 0, Length(Body), Result, 0);
      Len := Len + Cipher.DoFinal(Result, Len);
      SetLength(Result, Len);
    except
      on E: ECryptoLibException do
      begin
        // Never hand back unverified plaintext.
        Wipe(Result);
        raise ECryptoAuthError.Create(SAuthFailed);
      end;
    end;
  finally
    KeyParam.Clear();
    Cipher := nil;
  end;
end;

function SecureEquals(const A, B: TBytes): Boolean;
begin
  if Length(A) <> Length(B) then
    Exit(False);
  if Length(A) = 0 then
    Exit(True);
  Result := TArrayUtilities.FixedTimeEquals(A, B);
end;

procedure Wipe(var Buf: TBytes);
begin
  if Length(Buf) > 0 then
    FillChar(Buf[0], Length(Buf), 0);
  Buf := nil;
end;

function LockMemory(const Buf: TBytes): Boolean;
begin
  Result := False;
  if Length(Buf) = 0 then
    Exit;
  {$IFDEF WINDOWS}
  Result := VirtualLock(@Buf[0], Length(Buf));
  {$ENDIF}
end;

procedure UnlockMemory(const Buf: TBytes);
begin
  if Length(Buf) = 0 then
    Exit;
  {$IFDEF WINDOWS}
  VirtualUnlock(@Buf[0], Length(Buf));
  {$ENDIF}
end;

function AsciiBytes(const S: AnsiString): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(S));
  if Length(S) > 0 then
    Move(S[1], Result[0], Length(S));
end;

end.
