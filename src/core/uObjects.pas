unit uObjects;

{ Content-addressed, encrypted objects (format v2): page text, page titles
  and trees.

  id      = HMAC-SHA256(blob-id subkey, kind || 0x00 || plaintext)
            Same kind and text -> same id -> stored once. The key makes the
            id useless for guessing content without the password.
  payload = Seal(object subkey, AAD, envelope(plaintext))
            AAD = "estrato/v1/object/<kind>/<id hex>", so a payload cannot
            be moved to another id or read as another kind.

  Envelope (before sealing), decision M:
    byte 0      encoding: 0 = stored, 1 = zlib
    bytes 1-4   plaintext length (UInt32, little endian)
    bytes 5-8   body length (UInt32, little endian)
    body        the plaintext, or its zlib stream
    padding     zero bytes up to a multiple of 256 (hides exact sizes)
  zlib is used only when it makes the body smaller. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uVault;

const
  ObjectIdSize = 32;
  EnvelopeHeaderSize = 9;
  EnvelopeBlock = 256;
  MaxObjectSize = 256 * 1024 * 1024;  // sanity limit for one page or tree

type
  { okMessage: an optional commit message (decision P: kept apart from the
    commit, like titles and text). }
  TObjectKind = (okContent, okTitle, okTree, okMessage);

  EObjectError = class(Exception);
  { The id is not in the file (a damaged or altered file). }
  EObjectMissing = class(EObjectError);
  { The object is there but does not authenticate or decode. }
  EObjectCorrupt = class(EObjectError);

  TObjectStore = class
  private
    FVault: TVault;
  public
    { Uses the vault's store; does not own the vault. }
    constructor Create(AVault: TVault);
    function ComputeId(Kind: TObjectKind; const Plain: TBytes): TBytes;
    { Stores the object unless an identical one exists; returns its id.
      Runs inside the caller's transaction when there is one. }
    function Put(Kind: TObjectKind; const Plain: TBytes): TBytes;
    { Raises EObjectMissing or EObjectCorrupt. }
    function Get(Kind: TObjectKind; const Id: TBytes): TBytes;
    function Exists(const Id: TBytes): Boolean;
  end;

function ObjectKindName(Kind: TObjectKind): string;
{ "estrato/v1/object/<kind>/<id hex>" }
function ObjectAad(Kind: TObjectKind; const Id: TBytes): TBytes;
function EncodeEnvelope(const Plain: TBytes): TBytes;
{ Raises EObjectCorrupt on any inconsistency. }
function DecodeEnvelope(const Envelope: TBytes): TBytes;

implementation

uses
  Classes, zstream, uCrypto, uBytes;

resourcestring
  SObjectMissing = 'Content %s is missing from the notebook file.';
  SObjectCorrupt = 'Content %s in the notebook is damaged.';
  SObjectTooLarge = 'The text is too large (%d bytes; the limit is %d).';

const
  KindNames: array[TObjectKind] of string = ('content', 'title', 'tree', 'message');
  EncodingStored = 0;
  EncodingZlib = 1;

function ObjectKindName(Kind: TObjectKind): string;
begin
  Result := KindNames[Kind];
end;

procedure PutUInt32(var B: TBytes; Offset: Integer; Value: Cardinal);
begin
  B[Offset] := Value and $FF;
  B[Offset + 1] := (Value shr 8) and $FF;
  B[Offset + 2] := (Value shr 16) and $FF;
  B[Offset + 3] := (Value shr 24) and $FF;
end;

function GetUInt32(const B: TBytes; Offset: Integer): Cardinal;
begin
  Result := Cardinal(B[Offset]) or (Cardinal(B[Offset + 1]) shl 8) or
    (Cardinal(B[Offset + 2]) shl 16) or (Cardinal(B[Offset + 3]) shl 24);
end;

function Compress(const Plain: TBytes): TBytes;
var
  Dest: TMemoryStream;
  Z: TCompressionStream;
begin
  Dest := TMemoryStream.Create;
  try
    Z := TCompressionStream.Create(clDefault, Dest);
    try
      Z.WriteBuffer(Plain[0], Length(Plain));
    finally
      Z.Free;  // flushes the zlib stream
    end;
    Result := nil;
    SetLength(Result, Dest.Size);
    if Dest.Size > 0 then
      Move(Dest.Memory^, Result[0], Dest.Size);
  finally
    Dest.Free;
  end;
end;

function EncodeEnvelope(const Plain: TBytes): TBytes;
var
  Body: TBytes;
  Encoding: Byte;
  Total: Integer;
begin
  if Length(Plain) > MaxObjectSize then
    raise EObjectError.CreateFmt(SObjectTooLarge, [Length(Plain), MaxObjectSize]);
  Encoding := EncodingStored;
  Body := Plain;
  if Length(Plain) > 0 then
  begin
    Body := Compress(Plain);
    if Length(Body) < Length(Plain) then
      Encoding := EncodingZlib
    else
      Body := Plain;
  end;

  Total := EnvelopeHeaderSize + Length(Body);
  Total := ((Total + EnvelopeBlock - 1) div EnvelopeBlock) * EnvelopeBlock;
  Result := nil;
  SetLength(Result, Total);
  FillChar(Result[0], Total, 0);
  Result[0] := Encoding;
  PutUInt32(Result, 1, Length(Plain));
  PutUInt32(Result, 5, Length(Body));
  if Length(Body) > 0 then
    Move(Body[0], Result[EnvelopeHeaderSize], Length(Body));
end;

function DecodeEnvelope(const Envelope: TBytes): TBytes;
var
  Encoding: Byte;
  PlainLen, BodyLen: Cardinal;
  I: Integer;
  Source: TBytesStream;
  Z: TDecompressionStream;
begin
  Result := nil;
  if (Length(Envelope) < EnvelopeBlock) or (Length(Envelope) mod EnvelopeBlock <> 0) then
    raise EObjectCorrupt.CreateFmt(SObjectCorrupt, ['']);
  Encoding := Envelope[0];
  PlainLen := GetUInt32(Envelope, 1);
  BodyLen := GetUInt32(Envelope, 5);
  if (PlainLen > MaxObjectSize) or
    (BodyLen > Cardinal(Length(Envelope) - EnvelopeHeaderSize)) then
    raise EObjectCorrupt.CreateFmt(SObjectCorrupt, ['']);
  // Padding must be zeros: the format has exactly one valid encoding.
  for I := EnvelopeHeaderSize + Integer(BodyLen) to High(Envelope) do
    if Envelope[I] <> 0 then
      raise EObjectCorrupt.CreateFmt(SObjectCorrupt, ['']);

  case Encoding of
    EncodingStored:
      begin
        if BodyLen <> PlainLen then
          raise EObjectCorrupt.CreateFmt(SObjectCorrupt, ['']);
        Result := Copy(Envelope, EnvelopeHeaderSize, BodyLen);
      end;
    EncodingZlib:
      begin
        Source := TBytesStream.Create(Copy(Envelope, EnvelopeHeaderSize, BodyLen));
        try
          Z := TDecompressionStream.Create(Source);
          try
            SetLength(Result, PlainLen);
            // The envelope is authenticated before it gets here, so only a
            // bug could make the stream disagree with the stored length.
            try
              if PlainLen > 0 then
                Z.ReadBuffer(Result[0], PlainLen);
            except
              on Exception do
                raise EObjectCorrupt.CreateFmt(SObjectCorrupt, ['']);
            end;
          finally
            Z.Free;
          end;
        finally
          Source.Free;
        end;
      end;
  else
    raise EObjectCorrupt.CreateFmt(SObjectCorrupt, ['']);
  end;
end;

{ TObjectStore }

constructor TObjectStore.Create(AVault: TVault);
begin
  inherited Create;
  FVault := AVault;
end;

function ObjectAad(Kind: TObjectKind; const Id: TBytes): TBytes;
begin
  Result := AsciiBytes('estrato/v1/object/' + KindNames[Kind] + '/' + BytesToHex(Id));
end;

function TObjectStore.ComputeId(Kind: TObjectKind; const Plain: TBytes): TBytes;
var
  Prefix: TBytes;
begin
  Prefix := AsciiBytes(KindNames[Kind] + #0);
  Result := FVault.MacWith(vkBlobId, ConcatBytes(Prefix, Plain));
end;

function TObjectStore.Put(Kind: TObjectKind; const Plain: TBytes): TBytes;
begin
  Result := ComputeId(Kind, Plain);
  if not FVault.Store.HasObject(Result) then
    FVault.Store.PutObject(Result,
      FVault.SealWith(vkObject, ObjectAad(Kind, Result), EncodeEnvelope(Plain)));
end;

function TObjectStore.Get(Kind: TObjectKind; const Id: TBytes): TBytes;
var
  Payload, Envelope: TBytes;
begin
  if not FVault.Store.GetObject(Id, Payload) then
    raise EObjectMissing.CreateFmt(SObjectMissing, [BytesToHex(Id)]);
  try
    Envelope := FVault.OpenWith(vkObject, ObjectAad(Kind, Id), Payload);
  except
    on ECryptoAuthError do
      raise EObjectCorrupt.CreateFmt(SObjectCorrupt, [BytesToHex(Id)]);
  end;
  try
    Result := DecodeEnvelope(Envelope);
  except
    on EObjectCorrupt do
      raise EObjectCorrupt.CreateFmt(SObjectCorrupt, [BytesToHex(Id)]);
  end;
  // The content address must still match (catches bugs, not attacks:
  // the AAD already binds payload and id).
  if not BytesEqual(ComputeId(Kind, Result), Id) then
    raise EObjectCorrupt.CreateFmt(SObjectCorrupt, [BytesToHex(Id)]);
end;

function TObjectStore.Exists(const Id: TBytes): Boolean;
begin
  Result := FVault.Store.HasObject(Id);
end;

end.
