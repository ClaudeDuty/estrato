unit uDrafts;

(* RF26: uncommitted drafts, saved every few seconds while a page is being
  edited. A draft is not a version: there is at most one per page, each
  save replaces it, and committing or discarding removes it (decision V).

  Stored in drafts(page_id, payload). The page id is in clear (decision U);
  the payload is sealed with the object subkey:
    AAD      = "estrato/v1/draft/<page id>"
    sealed   = envelope (see uObjects) of compact JSON
               {"v":1,"base":"<HEAD hash hex when the edit began>",
                "saved":"<UTC>","text":"<the text>"} *)

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uVault, uRepo;

type
  EDraftError = class(Exception);
  EDraftCorrupt = class(EDraftError);

  TDraft = record
    PageId: string;
    Text: string;
    BaseCommit: TBytes;  // HEAD when the editing started
    SavedAt: string;     // UTC
  end;
  TDraftArray = array of TDraft;

  TDrafts = class
  private
    FVault: TVault;
    FRepo: TRepository;
    function Decode(const PageId: string; const Plain: TBytes): TDraft;
  public
    { Owns neither the vault nor the repository. }
    constructor Create(AVault: TVault; ARepo: TRepository);
    { Public for uRekey. }
    function Aad(const PageId: string): TBytes;
    function Encode(const Draft: TDraft): TBytes;
    { The page must be visible. The base commit of an existing draft is
      kept, so staleness refers to when the editing began. }
    procedure Save(const PageId, Text: string);
    { False when the page has no draft. Raises EDraftCorrupt. }
    function Load(const PageId: string; out Draft: TDraft): Boolean;
    procedure Discard(const PageId: string);
    { All drafts, ordered by page id. }
    function List: TDraftArray;
    { Ids of the pages that have a draft, ordered, without decrypting
      anything (the interface marks them in the tree). }
    function PageIds: TStringArray;
    { True when the page's text changed (or the page left the tree) since
      the draft's base commit. }
    function IsStale(const Draft: TDraft): Boolean;
    { Commits every draft (one edit commit per page; an unchanged text just
      drops the draft). Returns the number of commits made. }
    function CommitAll(const Message: string = ''): Integer;
  end;

implementation

uses
  fpjson, jsonparser, uCrypto, uBytes, uObjects, uNotebook;

resourcestring
  SDraftCorrupt = 'The draft of a page is damaged.';
  SDraftPageNotVisible = 'A draft can only be saved for a page that is not in the Trash.';

constructor TDrafts.Create(AVault: TVault; ARepo: TRepository);
begin
  inherited Create;
  FVault := AVault;
  FRepo := ARepo;
end;

function TDrafts.Aad(const PageId: string): TBytes;
begin
  Result := AsciiBytes('estrato/v1/draft/' + PageId);
end;

function TDrafts.Encode(const Draft: TDraft): TBytes;
var
  Root: TJSONObject;
  Text: TJSONStringType;
begin
  Root := TJSONObject.Create;
  try
    Root.Add('v', 1);
    Root.Add('base', BytesToHex(Draft.BaseCommit));
    Root.Add('saved', Draft.SavedAt);
    Root.Add('text', TJSONStringType(UTF8String(Draft.Text)));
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

function TDrafts.Decode(const PageId: string; const Plain: TBytes): TDraft;
var
  Text: TJSONStringType;
  Parsed, Item: TJSONData;
  Root: TJSONObject;
  Base: string;

  function Str(const Name: string): TJSONStringType;
  begin
    Item := Root.Find(Name);
    if (Item = nil) or (Item.JSONType <> jtString) then
      raise EDraftCorrupt.Create(SDraftCorrupt);
    Result := Item.AsString;
  end;

begin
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
    raise EDraftCorrupt.Create(SDraftCorrupt);
  end;
  try
    Root := TJSONObject(Parsed);
    Item := Root.Find('v');
    if (Item = nil) or (Item.JSONType <> jtNumber) or (Item.AsInteger <> 1) then
      raise EDraftCorrupt.Create(SDraftCorrupt);
    Result.PageId := PageId;
    Base := Str('base');
    if Base = '' then
      Result.BaseCommit := nil
    else if not TryHexToBytes(Base, Result.BaseCommit) then
      raise EDraftCorrupt.Create(SDraftCorrupt);
    Result.SavedAt := Str('saved');
    Result.Text := string(UTF8String(Str('text')));
  finally
    Parsed.Free;
  end;
end;

procedure TDrafts.Save(const PageId, Text: string);
var
  Tree: TNotebookTree;
  Draft, Old: TDraft;
begin
  Tree := FRepo.LoadTree;
  try
    if not TRepository.IsVisible(Tree, PageId) then
      raise EDraftError.Create(SDraftPageNotVisible);
  finally
    Tree.Free;
  end;
  Draft.PageId := PageId;
  Draft.Text := Text;
  try
    if Load(PageId, Old) then
      Draft.BaseCommit := Old.BaseCommit
    else
      Draft.BaseCommit := FRepo.HeadHash;
  except
    on EDraftCorrupt do  // a damaged draft is replaced by the new one
      Draft.BaseCommit := FRepo.HeadHash;
  end;
  Draft.SavedAt := UtcNowIso;
  FVault.Store.PutDraft(PageId,
    FVault.SealWith(vkObject, Aad(PageId), EncodeEnvelope(Encode(Draft))));
end;

function TDrafts.Load(const PageId: string; out Draft: TDraft): Boolean;
var
  Payload, Plain: TBytes;
begin
  Draft := Default(TDraft);
  Result := FVault.Store.GetDraft(PageId, Payload);
  if not Result then
    Exit;
  try
    Plain := DecodeEnvelope(FVault.OpenWith(vkObject, Aad(PageId), Payload));
  except
    on ECryptoAuthError do
      raise EDraftCorrupt.Create(SDraftCorrupt);
    on EObjectCorrupt do
      raise EDraftCorrupt.Create(SDraftCorrupt);
  end;
  Draft := Decode(PageId, Plain);
end;

procedure TDrafts.Discard(const PageId: string);
begin
  FVault.Store.DeleteDraft(PageId);
end;

function TDrafts.List: TDraftArray;
var
  Ids: TStringArray;
  I: Integer;
begin
  Ids := FVault.Store.DraftPageIds;
  Result := nil;
  SetLength(Result, Length(Ids));
  for I := 0 to High(Ids) do
    Load(Ids[I], Result[I]);
end;

function TDrafts.PageIds: TStringArray;
begin
  Result := FVault.Store.DraftPageIds;
end;

function TDrafts.IsStale(const Draft: TDraft): Boolean;
var
  BaseTree, Tree: TNotebookTree;
  BasePage, Page: TPageEntry;
begin
  Result := True;
  if Length(Draft.BaseCommit) = 0 then
    Exit;
  Tree := FRepo.LoadTree;
  try
    if not TRepository.IsVisible(Tree, Draft.PageId) then
      Exit;
    Tree.Find(Draft.PageId, Page);
    BaseTree := FRepo.LoadTreeAt(Draft.BaseCommit);
    try
      if not BaseTree.Find(Draft.PageId, BasePage) then
        Exit;
      Result := not BytesEqual(BasePage.ContentId, Page.ContentId);
    finally
      BaseTree.Free;
    end;
  finally
    Tree.Free;
  end;
end;

function TDrafts.CommitAll(const Message: string): Integer;
var
  Drafts: TDraftArray;
  I: Integer;
begin
  Result := 0;
  Drafts := List;
  for I := 0 to High(Drafts) do
    try
      if FRepo.EditPage(Drafts[I].PageId, Drafts[I].Text, Message) then
        Inc(Result)
      else
        Discard(Drafts[I].PageId);  // same text as committed: nothing to keep
    except
      on ERepoError do
        ; // page went to the Trash meanwhile: keep its draft, nothing lost
    end;
end;

end.
