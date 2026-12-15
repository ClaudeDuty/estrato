unit uSearchHistory;

{ RF35 (decision BP): the terms typed in the search window, kept inside the
  notebook, sealed like everything else (never in the .ini: search terms
  reveal the content). The newest SearchHistoryLimit terms of each kind are
  kept; repeating a term moves it to the top. Search terms are not
  versioned content, so dropping old ones and clearing the history delete
  rows of search_history (the only exception to CONTRIBUTING.md rule 6).

  Row payload (docs/FORMAT.md): {"v":1,"kind":"find"|"replace","term":"..."}
  sealed with AAD = estrato/v1/search/<seq>. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uVault;

const
  SearchHistoryLimit = 20;

type
  ESearchHistoryError = class(Exception);

  TSearchTermKind = (stkFind, stkReplace);

  TSearchHistory = class
  private
    FVault: TVault;
  public
    { Does not own the vault. }
    constructor Create(AVault: TVault);
    function Aad(Seq: Int64): TBytes;
    { An empty term is ignored. }
    procedure Add(Kind: TSearchTermKind; const Term: string);
    { Newest first. Raises ESearchHistoryError for a damaged row. }
    function Terms(Kind: TSearchTermKind): TStringArray;
    procedure Clear;
  end;

implementation

uses
  fpjson, jsonparser, uCrypto, uStore;

resourcestring
  SSearchHistoryCorrupt = 'Entry %d of the search history is damaged.';

const
  KindNames: array[TSearchTermKind] of string = ('find', 'replace');

type
  TTermRow = record
    Seq: Int64;
    Kind: TSearchTermKind;
    Term: string;
  end;
  TTermRows = array of TTermRow;

function Encode(Kind: TSearchTermKind; const Term: string): TBytes;
var
  Root: TJSONObject;
  Text: TJSONStringType;
begin
  Root := TJSONObject.Create;
  try
    Root.Add('v', 1);
    Root.Add('kind', KindNames[Kind]);
    Root.Add('term', TJSONStringType(UTF8String(Term)));
    TJSONData.CompressedJSON := True;
    Text := Root.AsJSON;
  finally
    Root.Free;
  end;
  Result := nil;
  SetLength(Result, Length(Text));
  if Length(Text) > 0 then
    Move(Text[1], Result[0], Length(Text));
end;

function Decode(Seq: Int64; const Plain: TBytes): TTermRow;
var
  Text: TJSONStringType;
  Parsed, Item: TJSONData;
  Root: TJSONObject;
  K: TSearchTermKind;
  Found: Boolean;

  procedure Bad;
  begin
    raise ESearchHistoryError.CreateFmt(SSearchHistoryCorrupt, [Seq]);
  end;

begin
  Result := Default(TTermRow);
  Result.Seq := Seq;
  Text := '';
  SetLength(Text, Length(Plain));
  if Length(Plain) > 0 then
    Move(Plain[0], Text[1], Length(Plain));
  try
    Parsed := GetJSON(Text);
  except
    Parsed := nil;
  end;
  if (Parsed = nil) or (Parsed.JSONType <> jtObject) then
  begin
    Parsed.Free;
    Bad;
  end;
  try
    Root := TJSONObject(Parsed);
    Item := Root.Find('kind');
    if (Item = nil) or (Item.JSONType <> jtString) then
      Bad;
    Found := False;
    for K := Low(TSearchTermKind) to High(TSearchTermKind) do
      if Item.AsString = KindNames[K] then
      begin
        Result.Kind := K;
        Found := True;
      end;
    if not Found then
      Bad;
    Item := Root.Find('term');
    if (Item = nil) or (Item.JSONType <> jtString) then
      Bad;
    Result.Term := string(UTF8String(Item.AsString));
  finally
    Parsed.Free;
  end;
end;

{ TSearchHistory }

constructor TSearchHistory.Create(AVault: TVault);
begin
  inherited Create;
  FVault := AVault;
end;

function TSearchHistory.Aad(Seq: Int64): TBytes;
begin
  Result := AsciiBytes('estrato/v1/search/' + IntToStr(Seq));
end;

{ All rows, oldest first. }
function LoadRows(History: TSearchHistory; Vault: TVault): TTermRows;
var
  Rows: TSeqPayloadArray;
  Plain: TBytes;
  I: Integer;
begin
  Result := nil;
  Rows := Vault.Store.LoadSeqRows(stSearchHistory);
  SetLength(Result, Length(Rows));
  for I := 0 to High(Rows) do
  begin
    try
      Plain := Vault.OpenWith(vkObject, History.Aad(Rows[I].Seq), Rows[I].Payload);
    except
      on ECryptoAuthError do
        raise ESearchHistoryError.CreateFmt(SSearchHistoryCorrupt, [Rows[I].Seq]);
    end;
    Result[I] := Decode(Rows[I].Seq, Plain);
  end;
end;

procedure TSearchHistory.Add(Kind: TSearchTermKind; const Term: string);
var
  Rows: TTermRows;
  Store: TStore;
  NewSeq: Int64;
  I, Kept: Integer;
  OwnTransaction: Boolean;
begin
  if Term = '' then
    Exit;
  Store := FVault.Store;
  OwnTransaction := not Store.InTransaction;
  if OwnTransaction then
    Store.BeginWrite;
  try
    Rows := LoadRows(Self, FVault);
    // The AAD needs the seq, known only inside the transaction.
    NewSeq := Store.LastSeqRow(stSearchHistory) + 1;
    Store.InsertSeqRow(stSearchHistory, NewSeq,
      FVault.SealWith(vkObject, Aad(NewSeq), Encode(Kind, Term)));
    // The same term moves to the top; beyond the limit, the oldest go.
    Kept := 1;  // the new row
    for I := High(Rows) downto 0 do
    begin
      if Rows[I].Kind <> Kind then
        Continue;
      if (Rows[I].Term = Term) or (Kept >= SearchHistoryLimit) then
        Store.DeleteSearchRow(Rows[I].Seq)
      else
        Inc(Kept);
    end;
    if OwnTransaction then
      Store.Commit;
  except
    if OwnTransaction then
      Store.Rollback;
    raise;
  end;
end;

function TSearchHistory.Terms(Kind: TSearchTermKind): TStringArray;
var
  Rows: TTermRows;
  I, N: Integer;
begin
  Result := nil;
  Rows := LoadRows(Self, FVault);
  N := 0;
  for I := High(Rows) downto 0 do
    if Rows[I].Kind = Kind then
    begin
      SetLength(Result, N + 1);
      Result[N] := Rows[I].Term;
      Inc(N);
    end;
end;

procedure TSearchHistory.Clear;
var
  Rows: TSeqPayloadArray;
  Store: TStore;
  I: Integer;
  OwnTransaction: Boolean;
begin
  Store := FVault.Store;
  OwnTransaction := not Store.InTransaction;
  if OwnTransaction then
    Store.BeginWrite;
  try
    Rows := Store.LoadSeqRows(stSearchHistory);
    for I := 0 to High(Rows) do
      Store.DeleteSearchRow(Rows[I].Seq);
    if OwnTransaction then
      Store.Commit;
  except
    if OwnTransaction then
      Store.Rollback;
    raise;
  end;
end;

end.
