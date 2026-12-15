unit uTestObjects;

{ Tests for uObjects: the envelope (compression and padding) and the
  encrypted, content-addressed object store. }

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  SysUtils, fpcunit, testregistry, uCrypto, uBytes, uSqlite, uStore, uVault, uObjects,
  uTestHelpers;

type
  TEnvelopeTest = class(TTestCase)
  published
    procedure TestRoundTripSizes;
    procedure TestPaddingHidesExactSize;
    procedure TestCompressionOnlyWhenSmaller;
    procedure TestRejectsDamage;
  end;

  TObjectStoreTest = class(TTestCase)
  private
    FPath: string;
    FVault: TVault;
    FObjects: TObjectStore;
    procedure Reopen;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestPutGetRoundTrip;
    procedure TestPersistsAcrossReopen;
    procedure TestDeduplication;
    procedure TestKindSeparatesIds;
    procedure TestIdsDependOnNotebookKey;
    procedure TestMissingObject;
    procedure TestMovedPayloadRejected;
    procedure TestWrongKindRejected;
    procedure TestNoPlaintextInFile;
  end;

implementation

const
  Password = 'object test password';

function Utf8(const S: string): TBytes;
var
  U: UTF8String;
begin
  U := UTF8String(S);
  Result := nil;
  SetLength(Result, Length(U));
  if Length(U) > 0 then
    Move(U[1], Result[0], Length(U));
end;

function Repeated(C: Char; Count: Integer): TBytes;
begin
  Result := nil;
  SetLength(Result, Count);
  if Count > 0 then
    FillChar(Result[0], Count, Ord(C));
end;

{ TEnvelopeTest }

procedure TEnvelopeTest.TestRoundTripSizes;
const
  Sizes: array[0..7] of Integer = (0, 1, 246, 247, 256, 1000, 70000, 300000);
var
  I: Integer;
  Plain, Env: TBytes;
begin
  for I := Low(Sizes) to High(Sizes) do
  begin
    Plain := RandomBytes(Sizes[I]);
    Env := EncodeEnvelope(Plain);
    AssertTrue(Format('Envelope for %d bytes is a multiple of %d',
      [Sizes[I], EnvelopeBlock]), (Length(Env) mod EnvelopeBlock = 0) and
      (Length(Env) >= EnvelopeBlock));
    AssertTrue(Format('Round trip of %d bytes', [Sizes[I]]),
      BytesEqual(Plain, DecodeEnvelope(Env)));
  end;
  Plain := Repeated('a', 300000);
  AssertTrue('Round trip of compressible text',
    BytesEqual(Plain, DecodeEnvelope(EncodeEnvelope(Plain))));
end;

procedure TEnvelopeTest.TestPaddingHidesExactSize;
begin
  AssertEquals('1 byte and 200 bytes look the same',
    Length(EncodeEnvelope(RandomBytes(1))), Length(EncodeEnvelope(RandomBytes(200))));
  AssertEquals('247 random bytes need a second block', 2 * EnvelopeBlock,
    Length(EncodeEnvelope(RandomBytes(EnvelopeBlock - EnvelopeHeaderSize + 1))));
end;

procedure TEnvelopeTest.TestCompressionOnlyWhenSmaller;
var
  Env: TBytes;
begin
  Env := EncodeEnvelope(Repeated('x', 100000));
  AssertEquals('Compressible text uses zlib', 1, Env[0]);
  AssertTrue('and is much smaller', Length(Env) < 2000);
  Env := EncodeEnvelope(RandomBytes(5000));
  AssertEquals('Random data is stored as is', 0, Env[0]);
end;

procedure ExpectCorrupt(const Env: TBytes; const What: string);
begin
  try
    DecodeEnvelope(Env);
    TAssert.Fail(What + ': should be rejected');
  except
    on EObjectCorrupt do
      ; // expected
  end;
end;

procedure TEnvelopeTest.TestRejectsDamage;
var
  Good, Bad: TBytes;
begin
  Good := EncodeEnvelope(Utf8('some page text'));
  Bad := Copy(Good, 0, Length(Good));
  Bad[High(Bad)] := 1;
  ExpectCorrupt(Bad, 'Non-zero padding');
  Bad := Copy(Good, 0, Length(Good));
  Bad[0] := 7;
  ExpectCorrupt(Bad, 'Unknown encoding');
  Bad := Copy(Good, 0, Length(Good));
  Bad[8] := $FF;  // body length far beyond the envelope
  ExpectCorrupt(Bad, 'Body length too large');
  Bad := Copy(Good, 0, Length(Good));
  Bad[1] := Bad[1] + 1;  // stored: plain length <> body length
  ExpectCorrupt(Bad, 'Length mismatch');
  ExpectCorrupt(Copy(Good, 0, Length(Good) - 1), 'Truncated');
  ExpectCorrupt(nil, 'Empty');
end;

{ TObjectStoreTest }

procedure TObjectStoreTest.SetUp;
begin
  FPath := TempNotebookPath;
  FVault := TVault.CreateNotebook(FPath, AsciiBytes(Password), 'Personal', CheapKdf);
  FObjects := TObjectStore.Create(FVault);
end;

procedure TObjectStoreTest.TearDown;
begin
  FObjects.Free;
  FVault.Free;
  DeleteNotebookFiles(FPath);
end;

procedure TObjectStoreTest.Reopen;
begin
  FreeAndNil(FObjects);
  FreeAndNil(FVault);
  FVault := TVault.OpenNotebook(FPath, AsciiBytes(Password));
  FObjects := TObjectStore.Create(FVault);
end;

procedure TObjectStoreTest.TestPutGetRoundTrip;
var
  Text, Id: TBytes;
begin
  Text := Utf8('Ação, coração e símbolos: ✓ € 漢字');
  Id := FObjects.Put(okContent, Text);
  AssertEquals('Id size', ObjectIdSize, Length(Id));
  AssertTrue('Same text back', BytesEqual(Text, FObjects.Get(okContent, Id)));
  AssertTrue('Empty text works too',
    Length(FObjects.Get(okContent, FObjects.Put(okContent, nil))) = 0);
end;

procedure TObjectStoreTest.TestPersistsAcrossReopen;
var
  Text, Id: TBytes;
begin
  Text := Utf8('kept on disk');
  Id := FObjects.Put(okTitle, Text);
  Reopen;
  AssertTrue('Exists after reopening', FObjects.Exists(Id));
  AssertTrue('Same text after reopening', BytesEqual(Text, FObjects.Get(okTitle, Id)));
end;

procedure TObjectStoreTest.TestDeduplication;
var
  Id1, Id2: TBytes;
begin
  Id1 := FObjects.Put(okContent, Utf8('identical text'));
  Id2 := FObjects.Put(okContent, Utf8('identical text'));
  AssertTrue('Same id', BytesEqual(Id1, Id2));
  AssertEquals('Stored once', 1, FVault.Store.ObjectCount);
end;

procedure TObjectStoreTest.TestKindSeparatesIds;
var
  ContentId, TitleId: TBytes;
begin
  ContentId := FObjects.Put(okContent, Utf8('Groceries'));
  TitleId := FObjects.Put(okTitle, Utf8('Groceries'));
  AssertFalse('A title and a text with the same words differ',
    BytesEqual(ContentId, TitleId));
  AssertEquals('Two objects', 2, FVault.Store.ObjectCount);
end;

procedure TObjectStoreTest.TestIdsDependOnNotebookKey;
var
  OtherPath: string;
  Other: TVault;
  OtherObjects: TObjectStore;
  Id1, Id2: TBytes;
begin
  Id1 := FObjects.ComputeId(okContent, Utf8('same words'));
  OtherPath := TempNotebookPath;
  try
    Other := TVault.CreateNotebook(OtherPath, AsciiBytes(Password), 'Other', CheapKdf);
    try
      OtherObjects := TObjectStore.Create(Other);
      try
        Id2 := OtherObjects.ComputeId(okContent, Utf8('same words'));
      finally
        OtherObjects.Free;
      end;
    finally
      Other.Free;
    end;
  finally
    DeleteNotebookFiles(OtherPath);
  end;
  AssertFalse('Ids are keyed per notebook', BytesEqual(Id1, Id2));
end;

procedure TObjectStoreTest.TestMissingObject;
begin
  try
    FObjects.Get(okContent, RandomBytes(ObjectIdSize));
    Fail('A missing id should raise EObjectMissing');
  except
    on EObjectMissing do
      ; // expected
  end;
end;

procedure TObjectStoreTest.TestMovedPayloadRejected;
var
  IdA, IdB, PayloadA: TBytes;
  Stmt: TSqliteStatement;
begin
  IdA := FObjects.Put(okContent, Utf8('text A'));
  IdB := FObjects.Put(okContent, Utf8('text B'));
  AssertTrue('Payload A readable', FVault.Store.GetObject(IdA, PayloadA));
  // An attacker copies A's encrypted payload over B's row.
  Stmt := FVault.Store.Db.Prepare('UPDATE objects SET payload = ? WHERE id = ?');
  try
    Stmt.BindBlob(1, PayloadA);
    Stmt.BindBlob(2, IdB);
    Stmt.Execute;
  finally
    Stmt.Free;
  end;
  try
    FObjects.Get(okContent, IdB);
    Fail('A payload moved to another id must not decrypt');
  except
    on EObjectCorrupt do
      ; // expected
  end;
  AssertTrue('A is still fine', BytesEqual(Utf8('text A'), FObjects.Get(okContent, IdA)));
end;

procedure TObjectStoreTest.TestWrongKindRejected;
var
  Id: TBytes;
begin
  Id := FObjects.Put(okContent, Utf8('page text'));
  try
    FObjects.Get(okTitle, Id);
    Fail('Reading a text as a title must fail');
  except
    on EObjectCorrupt do
      ; // expected
  end;
end;

procedure TObjectStoreTest.TestNoPlaintextInFile;
const
  Marker = 'UniqueContentMarker90210';
begin
  FObjects.Put(okContent, Utf8('Some text with ' + Marker + ' inside.'));
  FObjects.Put(okTitle, Utf8(Marker));
  FreeAndNil(FObjects);
  FreeAndNil(FVault);
  AssertFalse('Text must not be readable in the file', FileContainsAscii(FPath, Marker));
  FVault := TVault.OpenNotebook(FPath, AsciiBytes(Password));
  FObjects := TObjectStore.Create(FVault);
end;

initialization
  RegisterTest(TEnvelopeTest);
  RegisterTest(TObjectStoreTest);

end.
