unit uTestCrypto;

{ Tests for uCrypto: official known-answer vectors, then behaviour.

  Vector sources:
  - SHA-256: FIPS 180-2 examples.
  - HMAC-SHA256: RFC 4231 test cases 1 and 2.
  - HKDF-SHA256: RFC 5869 test cases 1 and 3.
  - Argon2id: RFC 9106 section 5.3.
  - AES-256-GCM: McGrew & Viega, "The Galois/Counter Mode of Operation",
    test cases 13-16 (the 256-bit key cases with 96-bit IVs, also used by
    NIST). Checked through Open, since Seal never takes a fixed nonce. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpcunit, testregistry, uCrypto;

type
  TCryptoVectorTest = class(TTestCase)
  published
    procedure TestSha256Abc;
    procedure TestSha256Empty;
    procedure TestHmacSha256Rfc4231Case1;
    procedure TestHmacSha256Rfc4231Case2;
    procedure TestHkdfSha256Rfc5869Case1;
    procedure TestHkdfSha256Rfc5869Case3;
    procedure TestArgon2idRfc9106;
    procedure TestAesGcmCase13;
    procedure TestAesGcmCase14;
    procedure TestAesGcmCase15;
    procedure TestAesGcmCase16;
  end;

  TCryptoSealTest = class(TTestCase)
  private
    FKey: TBytes;
    procedure ExpectAuthError(const Key, AAD, Sealed: TBytes; const What: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestRoundTripSizes;
    procedure TestSealedLayout;
    procedure TestNoncesAreUnique;
    procedure TestTamperedCiphertextFails;
    procedure TestTamperedTagFails;
    procedure TestTamperedNonceFails;
    procedure TestWrongAadFails;
    procedure TestWrongKeyFails;
    procedure TestTruncatedFails;
    procedure TestInvalidKeySizeRejected;
  end;

  TCryptoKdfTest = class(TTestCase)
  published
    procedure TestDeriveKeyIsDeterministic;
    procedure TestDeriveKeyDependsOnSaltAndPassword;
    procedure TestDeriveKeyRejectsEmptyPassword;
    procedure TestDeriveKeyRejectsShortSalt;
    procedure TestCalibrateKdf;
  end;

  TCryptoUtilTest = class(TTestCase)
  published
    procedure TestRandomBytes;
    procedure TestWipeZeroesSharedBuffer;
    procedure TestLockMemory;
  end;

implementation

{ Hex helpers for the tests only. }

function Hex(const S: string): TBytes;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(S) div 2);
  for I := 0 to High(Result) do
    Result[I] := StrToInt('$' + Copy(S, 2 * I + 1, 2));
end;

function ToHex(const B: TBytes): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(B) do
    Result := Result + LowerCase(IntToHex(B[I], 2));
end;

function Repeated(Value: Byte; Count: Integer): TBytes;
begin
  Result := nil;
  SetLength(Result, Count);
  if Count > 0 then
    FillChar(Result[0], Count, Value);
end;

function Concat3(const A, B, C: TBytes): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(A) + Length(B) + Length(C));
  if Length(A) > 0 then
    Move(A[0], Result[0], Length(A));
  if Length(B) > 0 then
    Move(B[0], Result[Length(A)], Length(B));
  if Length(C) > 0 then
    Move(C[0], Result[Length(A) + Length(B)], Length(C));
end;

function IsAllZero(const B: TBytes): Boolean;
var
  I: Integer;
begin
  Result := True;
  for I := 0 to High(B) do
    if B[I] <> 0 then
      Exit(False);
end;

{ Cheap Argon2id cost for tests that do not measure performance. }
function CheapKdf: TKdfParams;
begin
  Result := KdfParams(1024, 1, 1);
end;

{ TCryptoVectorTest }

procedure TCryptoVectorTest.TestSha256Abc;
begin
  AssertEquals('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    ToHex(Sha256(AsciiBytes('abc'))));
end;

procedure TCryptoVectorTest.TestSha256Empty;
begin
  AssertEquals('e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    ToHex(Sha256(nil)));
end;

procedure TCryptoVectorTest.TestHmacSha256Rfc4231Case1;
begin
  AssertEquals('b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7',
    ToHex(HmacSha256(Repeated($0b, 20), AsciiBytes('Hi There'))));
end;

procedure TCryptoVectorTest.TestHmacSha256Rfc4231Case2;
begin
  AssertEquals('5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843',
    ToHex(HmacSha256(AsciiBytes('Jefe'),
      AsciiBytes('what do ya want for nothing?'))));
end;

procedure TCryptoVectorTest.TestHkdfSha256Rfc5869Case1;
begin
  AssertEquals('3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf' +
    '34007208d5b887185865',
    ToHex(HkdfSha256(Repeated($0b, 22), Hex('000102030405060708090a0b0c'),
      Hex('f0f1f2f3f4f5f6f7f8f9'), 42)));
end;

procedure TCryptoVectorTest.TestHkdfSha256Rfc5869Case3;
begin
  AssertEquals('8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d' +
    '9d201395faa4b61a96c8',
    ToHex(HkdfSha256(Repeated($0b, 22), nil, nil, 42)));
end;

procedure TCryptoVectorTest.TestArgon2idRfc9106;
begin
  AssertEquals('0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659',
    ToHex(Argon2id(Repeated($01, 32), Repeated($02, 16), Repeated($03, 8),
      Repeated($04, 12), KdfParams(32, 3, 4), 32)));
end;

procedure CheckGcmVector(const KeyHex, PlainHex, AadHex, IvHex, CipherHex,
  TagHex: string);
var
  Plain: TBytes;
begin
  Plain := Open(Hex(KeyHex), Hex(AadHex),
    Concat3(Hex(IvHex), Hex(CipherHex), Hex(TagHex)));
  TAssert.AssertEquals('Decrypted plaintext', LowerCase(PlainHex), ToHex(Plain));
end;

procedure TCryptoVectorTest.TestAesGcmCase13;
begin
  CheckGcmVector(
    '0000000000000000000000000000000000000000000000000000000000000000',
    '', '', '000000000000000000000000', '',
    '530F8AFBC74536B9A963B4F1C4CB738B');
end;

procedure TCryptoVectorTest.TestAesGcmCase14;
begin
  CheckGcmVector(
    '0000000000000000000000000000000000000000000000000000000000000000',
    '00000000000000000000000000000000', '', '000000000000000000000000',
    'CEA7403D4D606B6E074EC5D3BAF39D18',
    'D0D1C8A799996BF0265B98B5D48AB919');
end;

procedure TCryptoVectorTest.TestAesGcmCase15;
begin
  CheckGcmVector(
    'FEFFE9928665731C6D6A8F9467308308FEFFE9928665731C6D6A8F9467308308',
    'D9313225F88406E5A55909C5AFF5269A86A7A9531534F7DA2E4C303D8A318A72' +
    '1C3C0C95956809532FCF0E2449A6B525B16AEDF5AA0DE657BA637B391AAFD255',
    '', 'CAFEBABEFACEDBADDECAF888',
    '522DC1F099567D07F47F37A32A84427D643A8CDCBFE5C0C97598A2BD2555D1AA' +
    '8CB08E48590DBB3DA7B08B1056828838C5F61E6393BA7A0ABCC9F662898015AD',
    'B094DAC5D93471BDEC1A502270E3CC6C');
end;

procedure TCryptoVectorTest.TestAesGcmCase16;
begin
  CheckGcmVector(
    'FEFFE9928665731C6D6A8F9467308308FEFFE9928665731C6D6A8F9467308308',
    'D9313225F88406E5A55909C5AFF5269A86A7A9531534F7DA2E4C303D8A318A72' +
    '1C3C0C95956809532FCF0E2449A6B525B16AEDF5AA0DE657BA637B39',
    'FEEDFACEDEADBEEFFEEDFACEDEADBEEFABADDAD2', 'CAFEBABEFACEDBADDECAF888',
    '522DC1F099567D07F47F37A32A84427D643A8CDCBFE5C0C97598A2BD2555D1AA' +
    '8CB08E48590DBB3DA7B08B1056828838C5F61E6393BA7A0ABCC9F662',
    '76FC6ECE0F4E1768CDDF8853BB2D551B');
end;

{ TCryptoSealTest }

procedure TCryptoSealTest.SetUp;
begin
  FKey := RandomBytes(KeySize);
end;

procedure TCryptoSealTest.TearDown;
begin
  Wipe(FKey);
end;

procedure TCryptoSealTest.ExpectAuthError(const Key, AAD, Sealed: TBytes;
  const What: string);
begin
  try
    Open(Key, AAD, Sealed);
    Fail(What + ': Open should have raised ECryptoAuthError');
  except
    on ECryptoAuthError do
      ; // expected
  end;
end;

procedure TCryptoSealTest.TestRoundTripSizes;
const
  Sizes: array[0..5] of Integer = (0, 1, 15, 16, 1000, 100000);
var
  I: Integer;
  Plain, AAD: TBytes;
begin
  AAD := AsciiBytes('estrato/v1/test/1');
  for I := Low(Sizes) to High(Sizes) do
  begin
    Plain := RandomBytes(Sizes[I]);
    AssertEquals(Format('Round trip of %d bytes', [Sizes[I]]),
      ToHex(Plain), ToHex(Open(FKey, AAD, Seal(FKey, AAD, Plain))));
  end;
end;

procedure TCryptoSealTest.TestSealedLayout;
begin
  AssertEquals('Sealed size = nonce + plaintext + tag',
    NonceSize + 10 + TagSize, Length(Seal(FKey, nil, RandomBytes(10))));
end;

procedure TCryptoSealTest.TestNoncesAreUnique;
const
  Count = 1000;
var
  Seen: array of string;
  Sealed: TBytes;
  I, J: Integer;
  Nonce: string;
begin
  Seen := nil;
  SetLength(Seen, Count);
  for I := 0 to Count - 1 do
  begin
    Sealed := Seal(FKey, nil, AsciiBytes('same plaintext'));
    Nonce := ToHex(Copy(Sealed, 0, NonceSize));
    for J := 0 to I - 1 do
      if Seen[J] = Nonce then
        Fail(Format('Nonce repeated at messages %d and %d', [J, I]));
    Seen[I] := Nonce;
  end;
end;

procedure TCryptoSealTest.TestTamperedCiphertextFails;
var
  Sealed: TBytes;
begin
  Sealed := Seal(FKey, nil, AsciiBytes('secret note'));
  Sealed[NonceSize] := Sealed[NonceSize] xor 1;
  ExpectAuthError(FKey, nil, Sealed, 'Flipped ciphertext bit');
end;

procedure TCryptoSealTest.TestTamperedTagFails;
var
  Sealed: TBytes;
begin
  Sealed := Seal(FKey, nil, AsciiBytes('secret note'));
  Sealed[High(Sealed)] := Sealed[High(Sealed)] xor $80;
  ExpectAuthError(FKey, nil, Sealed, 'Flipped tag bit');
end;

procedure TCryptoSealTest.TestTamperedNonceFails;
var
  Sealed: TBytes;
begin
  Sealed := Seal(FKey, nil, AsciiBytes('secret note'));
  Sealed[0] := Sealed[0] xor 1;
  ExpectAuthError(FKey, nil, Sealed, 'Flipped nonce bit');
end;

procedure TCryptoSealTest.TestWrongAadFails;
var
  Sealed: TBytes;
begin
  Sealed := Seal(FKey, AsciiBytes('estrato/v1/content/A'), AsciiBytes('secret note'));
  ExpectAuthError(FKey, AsciiBytes('estrato/v1/content/B'), Sealed, 'Different AAD');
  ExpectAuthError(FKey, nil, Sealed, 'Missing AAD');
end;

procedure TCryptoSealTest.TestWrongKeyFails;
var
  Sealed: TBytes;
begin
  Sealed := Seal(FKey, nil, AsciiBytes('secret note'));
  ExpectAuthError(RandomBytes(KeySize), nil, Sealed, 'Different key');
end;

procedure TCryptoSealTest.TestTruncatedFails;
var
  Sealed: TBytes;
begin
  Sealed := Seal(FKey, nil, AsciiBytes('secret note'));
  ExpectAuthError(FKey, nil, Copy(Sealed, 0, Length(Sealed) - 1), 'One byte short');
  ExpectAuthError(FKey, nil, Copy(Sealed, 0, SealOverhead - 1), 'Shorter than overhead');
  ExpectAuthError(FKey, nil, nil, 'Empty input');
end;

procedure TCryptoSealTest.TestInvalidKeySizeRejected;
begin
  try
    Seal(RandomBytes(16), nil, AsciiBytes('x'));
    Fail('A 16-byte key should be rejected');
  except
    on E: ECryptoAuthError do
      Fail('Wrong exception class: ' + E.ClassName);
    on ECryptoError do
      ; // expected
  end;
end;

{ TCryptoKdfTest }

procedure TCryptoKdfTest.TestDeriveKeyIsDeterministic;
var
  Password, Salt: TBytes;
  Key1, Key2: TBytes;
begin
  Password := AsciiBytes('correct horse battery staple');
  Salt := RandomBytes(SaltSize);
  Key1 := DeriveKey(Password, Salt, CheapKdf);
  Key2 := DeriveKey(Password, Salt, CheapKdf);
  AssertEquals('Key length', KeySize, Length(Key1));
  AssertEquals('Same inputs give the same key', ToHex(Key1), ToHex(Key2));
end;

procedure TCryptoKdfTest.TestDeriveKeyDependsOnSaltAndPassword;
var
  Salt, Base: TBytes;
begin
  Salt := RandomBytes(SaltSize);
  Base := DeriveKey(AsciiBytes('password one'), Salt, CheapKdf);
  AssertFalse('Different password gives a different key',
    ToHex(Base) = ToHex(DeriveKey(AsciiBytes('password two'), Salt, CheapKdf)));
  AssertFalse('Different salt gives a different key',
    ToHex(Base) = ToHex(DeriveKey(AsciiBytes('password one'),
      RandomBytes(SaltSize), CheapKdf)));
end;

procedure TCryptoKdfTest.TestDeriveKeyRejectsEmptyPassword;
begin
  try
    DeriveKey(nil, RandomBytes(SaltSize), CheapKdf);
    Fail('An empty password should be rejected');
  except
    on ECryptoError do
      ; // expected
  end;
end;

procedure TCryptoKdfTest.TestDeriveKeyRejectsShortSalt;
begin
  try
    DeriveKey(AsciiBytes('password'), RandomBytes(8), CheapKdf);
    Fail('An 8-byte salt should be rejected');
  except
    on ECryptoError do
      ; // expected
  end;
end;

procedure TCryptoKdfTest.TestCalibrateKdf;
var
  Params: TKdfParams;
  Start, Elapsed: QWord;
begin
  Params := CalibrateKdf(1000);
  AssertEquals('Memory', DefaultKdfMemoryKiB, Params.MemoryKiB);
  AssertEquals('Parallelism', DefaultKdfParallelism, Params.Parallelism);
  AssertTrue('At least the minimum number of iterations',
    Params.Iterations >= MinKdfIterations);

  Start := GetTickCount64;
  DeriveKey(AsciiBytes('timing'), RandomBytes(SaltSize), Params);
  Elapsed := GetTickCount64 - Start;
  // Informational only: depends on the machine.
  WriteLn(Format('  [calibration] Argon2id m=%d MiB, t=%d, p=%d took %d ms',
    [Params.MemoryKiB div 1024, Params.Iterations, Params.Parallelism, Int64(Elapsed)]));
end;

{ TCryptoUtilTest }

procedure TCryptoUtilTest.TestRandomBytes;
var
  A, B: TBytes;
begin
  AssertEquals('Zero length', 0, Length(RandomBytes(0)));
  A := RandomBytes(32);
  B := RandomBytes(32);
  AssertEquals('Length', 32, Length(A));
  AssertFalse('Two draws differ', ToHex(A) = ToHex(B));
  AssertFalse('Not all zero', IsAllZero(A));
end;

procedure TCryptoUtilTest.TestWipeZeroesSharedBuffer;
var
  Buf, Alias: TBytes;
begin
  Buf := RandomBytes(32);
  Alias := Buf;  // same memory: dynamic arrays are shared, not copied
  Wipe(Buf);
  AssertEquals('Wiped variable is released', 0, Length(Buf));
  AssertTrue('Memory was overwritten with zeros', IsAllZero(Alias));
end;

procedure TCryptoUtilTest.TestLockMemory;
var
  Buf: TBytes;
begin
  Buf := RandomBytes(KeySize);
  {$IFDEF WINDOWS}
  AssertTrue('VirtualLock succeeds for a small buffer', LockMemory(Buf));
  {$ELSE}
  LockMemory(Buf);
  {$ENDIF}
  UnlockMemory(Buf);
  Wipe(Buf);
end;

initialization
  RegisterTest(TCryptoVectorTest);
  RegisterTest(TCryptoSealTest);
  RegisterTest(TCryptoKdfTest);
  RegisterTest(TCryptoUtilTest);

end.
