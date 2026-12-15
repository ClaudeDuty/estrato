unit uRepo;

{ Git-like, linear history of the notebook (format v2).

  Every change appends one commit; nothing is ever rewritten. A commit
  points to a tree object (the whole notebook at that moment) and carries a
  sealed payload describing the operation with ids and positions only:
  titles, text and messages live in objects, referenced by id from the
  trees and commits.

    hash = SHA-256(parent_hash || tree_id || sealed payload)
    AAD  = "estrato/v1/commit/<seq>/<parent hex or none>/<tree hex>"

  The AAD binds the payload to its place in the chain: changing a commit's
  tree or parent, or reordering commits, makes it fail to decrypt.

  Each operation runs in one transaction (objects, commit, HEAD). }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uVault, uObjects, uNotebook;

const
  HeadRef = 'HEAD';

type
  ERepoError = class(Exception);
  ERepoCorrupt = class(ERepoError);

  TCommitKind = (ckCreate, ckEdit, ckRename, ckMove, ckReorder, ckDelete,
    ckRestore, ckRevert,
    ckReplace,             // format version 3 (phase 5)
    ckRestoreNotebook);    // format version 3: the whole notebook as in Source

  TObjectIdArray = array of TBytes;

  { What restoring the notebook to a version would change (phase 5.4). }
  TRestorePlan = record
    TextChanges: Integer;   // pages, visible before and after, with another text
    BackFromTrash: Integer; // pages that become visible
    ToTrash: Integer;       // pages that go to the Trash (created later, or
                            // in the Trash at that version)
    OtherChanges: Integer;  // visible pages renamed or moved
  end;

  TCommitInfo = record
    Seq: Int64;
    Hash: TBytes;
    ParentHash: TBytes;    // nil for the first commit
    TreeId: TBytes;
    Time: string;          // UTC, YYYY-MM-DDThh:mm:ssZ
    Kind: TCommitKind;
    PageId: string;
    FromParent: string;    // ckMove: previous parent ('' = top level)
    ToParent: string;      // ckMove: new parent
    WithChildren: Boolean; // ckDelete: subpages went along
    Source: TBytes;        // ckRevert, ckRestoreNotebook: the commit brought back
    MessageId: TBytes;     // nil when there is no message
    // ckReplace (RF34): the pages changed and the two terms, as objects
    ReplacePages: TStringArray;
    ReplaceFind: TBytes;   // object id (kind message) of the term found
    ReplaceWith: TBytes;   // object id (kind message) of the new term
  end;
  TCommitInfoArray = array of TCommitInfo;
  TCommitKinds = set of TCommitKind;

  { Every field is optional; DefaultLogFilter matches everything. }
  TLogFilter = record
    PageId: string;          // '' = any page
    Kinds: TCommitKinds;     // [] = any kind
    FromUtc: string;         // '' or YYYY-MM-DDThh:mm:ssZ, inclusive
    ToUtc: string;           // '' or YYYY-MM-DDThh:mm:ssZ, inclusive
    MessageContains: string; // '' = any; case-insensitive
    Offset: Integer;         // skip this many matches
    Limit: Integer;          // 0 = no limit
  end;

  TTrashEntry = record
    PageId: string;
    DeletedAt: string;       // UTC time of the commit that deleted it
    DeleteCommit: TBytes;
    SubpageCount: Integer;   // subpages that went to the Trash with it
  end;
  TTrashEntryArray = array of TTrashEntry;

  { One page's new text in a Replace in Notebook (RF34). }
  TPageTextChange = record
    PageId: string;
    Text: string;
  end;
  TPageTextChangeArray = array of TPageTextChange;

  TCommitEvent = procedure(const Info: TCommitInfo) of object;

  TRepository = class
  private
    FVault: TVault;
    FObjects: TObjectStore;
    FOnCommitted: TCommitEvent;
    { Inside an open transaction: stores tree and message, appends the
      commit and moves HEAD. }
    procedure AppendCommit(Tree: TNotebookTree; var Info: TCommitInfo;
      const Message: string);
    procedure RunChange(Tree: TNotebookTree; var Info: TCommitInfo;
      const Message: string);
    function RequireVisible(Tree: TNotebookTree; const PageId: string): TPageEntry;
    procedure CheckTitle(const Title: string);
    { Puts PageId under ParentId at Position among the visible siblings
      (-1 or past the end = last) and renumbers the siblings. }
    procedure PlaceAt(Tree: TNotebookTree; const PageId, ParentId: string;
      Position: Integer);
    function VisibleIndex(Tree: TNotebookTree; const PageId: string): Integer;
  public
    { Does not own the vault. }
    constructor Create(AVault: TVault);
    destructor Destroy; override;

    { Chain helpers, public for uRekey (which rebuilds the chain). }
    function CommitAad(Seq: Int64; const Parent, Tree: TBytes): TBytes;
    function ComputeHash(const Parent, Tree, Payload: TBytes): TBytes;
    function EncodePayload(const Info: TCommitInfo): TBytes;
    { Fills Info from a decrypted payload (Info.Seq set by the caller, for
      the error message). Raises ERepoCorrupt. Public for the tests. }
    procedure DecodePayload(const Data: TBytes; var Info: TCommitInfo);

    { Called inside the commit's transaction, after the commit is written
      (the session logs it there, so commit and log entry go together). }
    property OnCommitted: TCommitEvent read FOnCommitted write FOnCommitted;

    function HasCommits: Boolean;
    { nil when there are no commits yet. }
    function HeadHash: TBytes;
    function CommitCount: Integer;
    { Raises ERepoError if unknown, ERepoCorrupt if it fails to verify. }
    function ReadCommit(const Hash: TBytes): TCommitInfo;
    function ReadCommitBySeq(Seq: Int64): TCommitInfo;

    { The tree at HEAD (empty when there are no commits). Caller frees. }
    function LoadTree: TNotebookTree;
    function LoadTreeAt(const CommitHash: TBytes): TNotebookTree;
    function GetTitle(const Page: TPageEntry): string;
    function GetText(const Page: TPageEntry): string;
    { The page's text in the version of CommitHash (page history). Raises
      ERepoError when the page did not exist in that version. }
    function PageTextAt(const PageId: string; const CommitHash: TBytes): string;
    { '' when the commit has no message. }
    function GetMessage(const Info: TCommitInfo): string;
    { A term of a replace commit (ReplaceFind, ReplaceWith). Raises
      EObjectMissing. }
    function GetTerm(const Id: TBytes): string;
    { Not in the Trash, and no ancestor in the Trash. }
    class function IsVisible(Tree: TNotebookTree; const PageId: string): Boolean;

    { Matching commits, newest first. }
    function Log(const Filter: TLogFilter): TCommitInfoArray;
    { Commits that changed the page's text (create, edit, revert), newest first. }
    function PageVersions(const PageId: string): TCommitInfoArray;
    { Pages in the Trash, most recently deleted first. Subpages hidden with
      a deleted page are counted, not listed. }
    function ListTrash: TTrashEntryArray;

    { RF10. ParentId '' = top level. Returns the new page id. }
    function CreatePage(const ParentId, Title, Text: string;
      Position: Integer = -1): string;
    { RF25. False (and no commit) when the text is unchanged. }
    function EditPage(const PageId, Text: string; const Message: string = ''): Boolean;
    { RF11. False when the title is unchanged. }
    function RenamePage(const PageId, Title: string): Boolean;
    { RF11. Same parent = ReorderPage. }
    procedure MovePage(const PageId, NewParentId: string; Position: Integer = -1);
    { RF12 (manual order). False when the position is unchanged. }
    function ReorderPage(const PageId: string; Position: Integer): Boolean;
    { RF13. Without the children, they move up to the page's parent, in
      the page's place. }
    procedure DeletePage(const PageId: string; WithChildren: Boolean);
    { Back from the Trash, with its subtree. To the top level when its
      parent is not visible. }
    procedure RestorePage(const PageId: string);
    { New version with the text the page had in FromCommit. False when it
      is the same as now. }
    function RevertPage(const PageId: string; const FromCommit: TBytes): Boolean;

    { Phase 5.4: the whole notebook as it was in FromCommit, as a new
      commit (nothing is rewritten). Pages created later go to the Trash
      instead of vanishing. Raises ERepoError when that version has
      content deleted permanently. }
    function PlanRestoreNotebook(const FromCommit: TBytes): TRestorePlan;
    { False (and no commit) when the notebook is already like that. }
    function RestoreNotebook(const FromCommit: TBytes): Boolean;
    { The pages whose text a commit set: the page of a create, edit or
      revert; the pages of a replace; the pages a notebook restore gave
      another text. }
    function PagesChangedBy(const Info: TCommitInfo): TStringArray;

    { RF34 (phase 5.6): the new texts of several pages as one commit
      "replace", which also keeps the two terms (encrypted, as objects of
      kind message). Pages whose text would not change are left out of the
      commit; False (and no commit) when none changes. Every page must be
      visible; FindTerm must not be empty; a page listed twice is refused. }
    function ReplaceInPages(const Changes: TPageTextChangeArray;
      const FindTerm, WithTerm: string): Boolean;
  end;

function CommitKindName(Kind: TCommitKind): string;
function DefaultLogFilter: TLogFilter;
function UtcNowIso: string;
{ Parses YYYY-MM-DDThh:mm:ssZ. }
function TryParseUtcIso(const S: string; out Value: TDateTime): Boolean;

implementation

uses
  Classes, DateUtils, fpjson, jsonparser, uCrypto, uBytes, uStore;

resourcestring
  SUnknownCommit = 'The version %s does not exist.';
  SCorruptCommit = 'Version %d of the notebook is damaged.';
  SNoPage = 'The page does not exist.';
  SPageNotVisible = 'The page is in the Trash.';
  SPageNotInTrash = 'The page is not in the Trash.';
  SEmptyTitle = 'The page title cannot be empty.';
  SBadParent = 'The chosen parent page does not exist or is in the Trash.';
  SMoveIntoItself = 'A page cannot be moved into itself or into one of its subpages.';
  SPageNotInVersion = 'The page did not exist in that version.';
  SRestoreMissing = 'That version cannot be restored: some of its content is missing ' +
    'from the file.';
  SEmptyFindTerm = 'The text to find cannot be empty.';
  SPageTwice = 'The same page appears twice in the replacement.';

const
  KindNames: array[TCommitKind] of string = ('create', 'edit', 'rename', 'move',
    'reorder', 'delete', 'restore', 'revert', 'replace', 'restore_notebook');
  PayloadVersion = 1;

function CommitKindName(Kind: TCommitKind): string;
begin
  Result := KindNames[Kind];
end;

function DefaultLogFilter: TLogFilter;
begin
  Result := Default(TLogFilter);
end;

function UtcNowIso: string;
begin
  Result := FormatDateTime('yyyy"-"mm"-"dd"T"hh":"nn":"ss"Z"',
    LocalTimeToUniversal(Now));
end;

function TryParseUtcIso(const S: string; out Value: TDateTime): Boolean;
var
  Y, Mo, D, H, Mi, Se: Integer;
begin
  Result := False;
  Value := 0;
  if (Length(S) <> 20) or (S[5] <> '-') or (S[8] <> '-') or (S[11] <> 'T') or
    (S[14] <> ':') or (S[17] <> ':') or (S[20] <> 'Z') then
    Exit;
  if not TryStrToInt(Copy(S, 1, 4), Y) or not TryStrToInt(Copy(S, 6, 2), Mo) or
    not TryStrToInt(Copy(S, 9, 2), D) or not TryStrToInt(Copy(S, 12, 2), H) or
    not TryStrToInt(Copy(S, 15, 2), Mi) or not TryStrToInt(Copy(S, 18, 2), Se) then
    Exit;
  Result := TryEncodeDateTime(Y, Mo, D, H, Mi, Se, 0, Value);
end;

function KindFromName(const S: string; out Kind: TCommitKind): Boolean;
var
  K: TCommitKind;
begin
  for K := Low(TCommitKind) to High(TCommitKind) do
    if KindNames[K] = S then
    begin
      Kind := K;
      Exit(True);
    end;
  Kind := ckEdit;
  Result := False;
end;

{ TRepository }

constructor TRepository.Create(AVault: TVault);
begin
  inherited Create;
  FVault := AVault;
  FObjects := TObjectStore.Create(AVault);
end;

destructor TRepository.Destroy;
begin
  FObjects.Free;
  inherited Destroy;
end;

function TRepository.CommitAad(Seq: Int64; const Parent, Tree: TBytes): TBytes;
var
  ParentText: string;
begin
  if Length(Parent) = 0 then
    ParentText := 'none'
  else
    ParentText := BytesToHex(Parent);
  Result := AsciiBytes(Format('estrato/v1/commit/%d/%s/%s',
    [Seq, ParentText, BytesToHex(Tree)]));
end;

function TRepository.ComputeHash(const Parent, Tree, Payload: TBytes): TBytes;
begin
  Result := Sha256(ConcatBytes(ConcatBytes(Parent, Tree), Payload));
end;

function TRepository.EncodePayload(const Info: TCommitInfo): TBytes;
var
  Root, Params: TJSONObject;
  List: TJSONArray;
  Text: TJSONStringType;
  I: Integer;
begin
  Root := TJSONObject.Create;
  try
    Root.Add('v', PayloadVersion);
    Root.Add('time', Info.Time);
    Root.Add('kind', KindNames[Info.Kind]);
    Root.Add('page', Info.PageId);
    Params := TJSONObject.Create;
    Root.Add('params', Params);
    case Info.Kind of
      ckMove:
        begin
          Params.Add('from', Info.FromParent);
          Params.Add('to', Info.ToParent);
        end;
      ckDelete:
        Params.Add('children', Info.WithChildren);
      ckRevert, ckRestoreNotebook:
        Params.Add('source', BytesToHex(Info.Source));
      ckReplace:
        begin
          List := TJSONArray.Create;
          for I := 0 to High(Info.ReplacePages) do
            List.Add(Info.ReplacePages[I]);
          Params.Add('pages', List);
          Params.Add('find', BytesToHex(Info.ReplaceFind));
          Params.Add('with', BytesToHex(Info.ReplaceWith));
        end;
    end;
    Root.Add('message', BytesToHex(Info.MessageId));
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

procedure TRepository.DecodePayload(const Data: TBytes; var Info: TCommitInfo);
var
  Text: TJSONStringType;
  Parsed, Item: TJSONData;
  Root, Params: TJSONObject;

  procedure Bad;
  begin
    raise ERepoCorrupt.CreateFmt(SCorruptCommit, [Info.Seq]);
  end;

  function Str(Obj: TJSONObject; const Name: string): string;
  begin
    Item := Obj.Find(Name);
    if (Item = nil) or (Item.JSONType <> jtString) then
      Bad;
    Result := Item.AsString;
  end;

  function Hex(Obj: TJSONObject; const Name: string; AllowEmpty: Boolean): TBytes;
  var
    S: string;
  begin
    S := Str(Obj, Name);
    if (S = '') and AllowEmpty then
      Exit(nil);
    if (Length(S) <> 64) or not TryHexToBytes(S, Result) then
      Bad;
  end;

  function UuidList(Obj: TJSONObject; const Name: string): TStringArray;
  var
    Arr: TJSONArray;
    I: Integer;
  begin
    Item := Obj.Find(Name);
    if (Item = nil) or (Item.JSONType <> jtArray) then
      Bad;
    Arr := TJSONArray(Item);
    if Arr.Count = 0 then
      Bad;
    Result := nil;
    SetLength(Result, Arr.Count);
    for I := 0 to Arr.Count - 1 do
    begin
      if Arr.Items[I].JSONType <> jtString then
        Bad;
      Result[I] := Arr.Items[I].AsString;
      if not IsValidUuid(Result[I]) then
        Bad;
    end;
  end;

var
  Stamp: TDateTime;
begin
  Text := '';
  SetLength(Text, Length(Data));
  if Length(Data) > 0 then
    Move(Data[0], Text[1], Length(Data));
  try
    Parsed := GetJSON(Text);
  except
    Parsed := nil;
  end;
  if (Parsed = nil) then
    Bad;
  try
    if Parsed.JSONType <> jtObject then
      Bad;
    Root := TJSONObject(Parsed);
    Item := Root.Find('v');
    if (Item = nil) or (Item.JSONType <> jtNumber) or (Item.AsInteger <> PayloadVersion) then
      Bad;
    Info.Time := Str(Root, 'time');
    if not TryParseUtcIso(Info.Time, Stamp) then
      Bad;
    if not KindFromName(Str(Root, 'kind'), Info.Kind) then
      Bad;
    Info.PageId := Str(Root, 'page');
    // Version 3: a replace and a notebook restore are about no single page.
    if not IsValidUuid(Info.PageId) and
      not ((Info.PageId = '') and (Info.Kind in [ckReplace, ckRestoreNotebook])) then
      Bad;
    Item := Root.Find('params');
    if (Item = nil) or (Item.JSONType <> jtObject) then
      Bad;
    Params := TJSONObject(Item);
    case Info.Kind of
      ckMove:
        begin
          Info.FromParent := Str(Params, 'from');
          Info.ToParent := Str(Params, 'to');
        end;
      ckDelete:
        begin
          Item := Params.Find('children');
          if (Item = nil) or (Item.JSONType <> jtBoolean) then
            Bad;
          Info.WithChildren := Item.AsBoolean;
        end;
      ckRevert, ckRestoreNotebook:
        Info.Source := Hex(Params, 'source', False);
      ckReplace:
        begin
          Info.ReplacePages := UuidList(Params, 'pages');
          Info.ReplaceFind := Hex(Params, 'find', False);
          Info.ReplaceWith := Hex(Params, 'with', False);
        end;
    end;
    Info.MessageId := Hex(Root, 'message', True);
  finally
    Parsed.Free;
  end;
end;

function TRepository.HeadHash: TBytes;
begin
  if not FVault.Store.GetRef(HeadRef, Result) then
    Result := nil;
end;

function TRepository.HasCommits: Boolean;
begin
  Result := Length(HeadHash) > 0;
end;

function TRepository.CommitCount: Integer;
begin
  Result := FVault.Store.CommitCount;
end;

function InfoFromRecord(const Rec: TCommitRecord): TCommitInfo;
begin
  Result := Default(TCommitInfo);
  Result.Seq := Rec.Seq;
  Result.Hash := Rec.Hash;
  Result.ParentHash := Rec.ParentHash;
  Result.TreeId := Rec.TreeId;
end;

function TRepository.ReadCommit(const Hash: TBytes): TCommitInfo;
var
  Rec: TCommitRecord;
  Plain: TBytes;
begin
  if not FVault.Store.GetCommitByHash(Hash, Rec) then
    raise ERepoError.CreateFmt(SUnknownCommit, [BytesToHex(Hash)]);
  Result := InfoFromRecord(Rec);
  if not BytesEqual(ComputeHash(Rec.ParentHash, Rec.TreeId, Rec.Payload), Rec.Hash) then
    raise ERepoCorrupt.CreateFmt(SCorruptCommit, [Rec.Seq]);
  try
    Plain := FVault.OpenWith(vkObject, CommitAad(Rec.Seq, Rec.ParentHash, Rec.TreeId),
      Rec.Payload);
  except
    on ECryptoAuthError do
      raise ERepoCorrupt.CreateFmt(SCorruptCommit, [Rec.Seq]);
  end;
  DecodePayload(Plain, Result);
end;

function TRepository.ReadCommitBySeq(Seq: Int64): TCommitInfo;
var
  Rec: TCommitRecord;
begin
  if not FVault.Store.GetCommitBySeq(Seq, Rec) then
    raise ERepoError.CreateFmt(SUnknownCommit, [IntToStr(Seq)]);
  Result := ReadCommit(Rec.Hash);
end;

function TRepository.LoadTreeAt(const CommitHash: TBytes): TNotebookTree;
var
  Info: TCommitInfo;
begin
  Info := ReadCommit(CommitHash);
  Result := TNotebookTree.FromJson(FObjects.Get(okTree, Info.TreeId));
end;

function TRepository.LoadTree: TNotebookTree;
var
  Head: TBytes;
begin
  Head := HeadHash;
  if Length(Head) = 0 then
    Result := TNotebookTree.Create
  else
    Result := LoadTreeAt(Head);
end;

function TRepository.GetTitle(const Page: TPageEntry): string;
begin
  Result := Utf8ToString(FObjects.Get(okTitle, Page.TitleId));
end;

function TRepository.GetText(const Page: TPageEntry): string;
begin
  Result := Utf8ToString(FObjects.Get(okContent, Page.ContentId));
end;

function TRepository.PageTextAt(const PageId: string; const CommitHash: TBytes): string;
var
  Tree: TNotebookTree;
  Page: TPageEntry;
begin
  Tree := LoadTreeAt(CommitHash);
  try
    if not Tree.Find(PageId, Page) then
      raise ERepoError.Create(SPageNotInVersion);
    Result := GetText(Page);
  finally
    Tree.Free;
  end;
end;

function TRepository.GetMessage(const Info: TCommitInfo): string;
begin
  if Length(Info.MessageId) = 0 then
    Result := ''
  else
    Result := Utf8ToString(FObjects.Get(okMessage, Info.MessageId));
end;

function TRepository.GetTerm(const Id: TBytes): string;
begin
  Result := Utf8ToString(FObjects.Get(okMessage, Id));
end;

class function TRepository.IsVisible(Tree: TNotebookTree; const PageId: string): Boolean;
var
  Page: TPageEntry;
  ParentId: string;
  Steps: Integer;
begin
  Result := False;
  if not Tree.Find(PageId, Page) then
    Exit;
  Steps := 0;
  repeat
    if Page.Deleted then
      Exit;
    if Page.ParentId = '' then
      Exit(True);
    // Copy first: Find's "out Page" clears Page (and Page.ParentId) on entry.
    ParentId := Page.ParentId;
    if not Tree.Find(ParentId, Page) then
      Exit;
    Inc(Steps);
  until Steps > Tree.Count;
end;

function TRepository.Log(const Filter: TLogFilter): TCommitInfoArray;
var
  Hash: TBytes;
  Info: TCommitInfo;
  Matched, N, Steps, Total: Integer;
  Needle, Message: UnicodeString;
begin
  Result := nil;
  N := 0;
  Matched := 0;
  Steps := 0;
  Total := CommitCount;
  Needle := WideLowerCase(UnicodeString(Filter.MessageContains));
  Hash := HeadHash;
  while Length(Hash) > 0 do
  begin
    Inc(Steps);
    if Steps > Total then  // a loop in the chain
      raise ERepoCorrupt.CreateFmt(SCorruptCommit, [0]);
    Info := ReadCommit(Hash);
    Hash := Info.ParentHash;

    if (Filter.PageId <> '') and (Info.PageId <> Filter.PageId) then
      Continue;
    if (Filter.Kinds <> []) and not (Info.Kind in Filter.Kinds) then
      Continue;
    if (Filter.FromUtc <> '') and (Info.Time < Filter.FromUtc) then
      Continue;
    if (Filter.ToUtc <> '') and (Info.Time > Filter.ToUtc) then
      Continue;
    if Needle <> '' then
    begin
      try
        Message := WideLowerCase(UnicodeString(GetMessage(Info)));
      except
        on EObjectMissing do
          Message := '';  // unreadable message
      end;
      if Pos(Needle, Message) = 0 then
        Continue;
    end;

    Inc(Matched);
    if Matched <= Filter.Offset then
      Continue;
    SetLength(Result, N + 1);
    Result[N] := Info;
    Inc(N);
    if (Filter.Limit > 0) and (N >= Filter.Limit) then
      Break;
  end;
end;

function TRepository.PageVersions(const PageId: string): TCommitInfoArray;
var
  All: TCommitInfoArray;
  Changed: TStringArray;
  I, J, N: Integer;
begin
  // Commits about this page, and the multi-page ones that changed it.
  Result := nil;
  N := 0;
  All := Log(DefaultLogFilter);
  for I := 0 to High(All) do
  begin
    if All[I].Kind in [ckCreate, ckEdit, ckRevert] then
    begin
      if All[I].PageId <> PageId then
        Continue;
    end
    else if All[I].Kind in [ckReplace, ckRestoreNotebook] then
    begin
      Changed := PagesChangedBy(All[I]);
      J := 0;
      while (J <= High(Changed)) and (Changed[J] <> PageId) do
        Inc(J);
      if J > High(Changed) then
        Continue;
    end
    else
      Continue;
    SetLength(Result, N + 1);
    Result[N] := All[I];
    Inc(N);
  end;
end;

function TRepository.PagesChangedBy(const Info: TCommitInfo): TStringArray;
var
  Tree, Parent: TNotebookTree;
  Page, Before: TPageEntry;
  I, N: Integer;
begin
  Result := nil;
  case Info.Kind of
    ckCreate, ckEdit, ckRevert:
      begin
        SetLength(Result, 1);
        Result[0] := Info.PageId;
      end;
    ckReplace:
      Result := Copy(Info.ReplacePages, 0, Length(Info.ReplacePages));
    ckRestoreNotebook:
      begin
        Tree := LoadTreeAt(Info.Hash);
        if Length(Info.ParentHash) > 0 then
          Parent := LoadTreeAt(Info.ParentHash)
        else
          Parent := TNotebookTree.Create;
        try
          N := 0;
          for I := 0 to Tree.Count - 1 do
          begin
            Page := Tree[I];
            if Parent.Find(Page.Id, Before) and BytesEqual(Before.ContentId, Page.ContentId) then
              Continue;
            SetLength(Result, N + 1);
            Result[N] := Page.Id;
            Inc(N);
          end;
        finally
          Parent.Free;
          Tree.Free;
        end;
      end;
  end;
end;

{ The tree of FromCommit, plus the pages created after it, in the Trash
  (only the top one of each new branch is marked). Caller frees. }
function BuildRestoredTree(Repo: TRepository; Store: TStore;
  const FromCommit: TBytes): TNotebookTree;
var
  Head: TNotebookTree;
  Page: TPageEntry;
  Pending: TStringList;
  I, Before: Integer;
  AddedIds: TStringList;
begin
  Result := Repo.LoadTreeAt(FromCommit);
  Head := nil;
  Pending := TStringList.Create;
  AddedIds := TStringList.Create;
  try
    for I := 0 to Result.Count - 1 do
      if not Store.HasObject(Result[I].TitleId) or not Store.HasObject(Result[I].ContentId) then
        raise ERepoError.Create(SRestoreMissing);
    Head := Repo.LoadTree;
    for I := 0 to Head.Count - 1 do
      if Result.IndexOf(Head[I].Id) < 0 then
        Pending.Add(Head[I].Id);
    AddedIds.Assign(Pending);
    // Parents first; a page whose parent is not new is the top of a branch.
    repeat
      Before := Pending.Count;
      for I := Pending.Count - 1 downto 0 do
      begin
        Head.Find(Pending[I], Page);
        if (Page.ParentId = '') or (Result.IndexOf(Page.ParentId) >= 0) then
        begin
          if AddedIds.IndexOf(Page.ParentId) < 0 then
            Page.Deleted := True;
          Result.Add(Page);
          Pending.Delete(I);
        end;
      end;
    until (Pending.Count = 0) or (Pending.Count = Before);
  except
    Result.Free;
    Head.Free;
    Pending.Free;
    AddedIds.Free;
    raise;
  end;
  Head.Free;
  Pending.Free;
  AddedIds.Free;
end;

function TRepository.PlanRestoreNotebook(const FromCommit: TBytes): TRestorePlan;
var
  Head, Target: TNotebookTree;
  NowPage, Page: TPageEntry;
  I: Integer;
  VisibleNow, VisibleAfter: Boolean;
begin
  Result := Default(TRestorePlan);
  Target := BuildRestoredTree(Self, FVault.Store, FromCommit);
  Head := LoadTree;
  try
    for I := 0 to Target.Count - 1 do
    begin
      Page := Target[I];
      VisibleAfter := IsVisible(Target, Page.Id);
      VisibleNow := Head.Find(Page.Id, NowPage) and IsVisible(Head, Page.Id);
      if VisibleAfter and not VisibleNow then
        Inc(Result.BackFromTrash)
      else if VisibleNow and not VisibleAfter then
        Inc(Result.ToTrash)
      else if VisibleNow and VisibleAfter then
      begin
        if not BytesEqual(NowPage.ContentId, Page.ContentId) then
          Inc(Result.TextChanges);
        if not BytesEqual(NowPage.TitleId, Page.TitleId) or
          (NowPage.ParentId <> Page.ParentId) or (NowPage.SortOrder <> Page.SortOrder) then
          Inc(Result.OtherChanges);
      end;
    end;
  finally
    Head.Free;
    Target.Free;
  end;
end;

function TRepository.RestoreNotebook(const FromCommit: TBytes): Boolean;
var
  Head, Target: TNotebookTree;
  Info: TCommitInfo;
begin
  Target := BuildRestoredTree(Self, FVault.Store, FromCommit);
  try
    Head := LoadTree;
    try
      if BytesEqual(Target.ToJson, Head.ToJson) then
        Exit(False);
    finally
      Head.Free;
    end;
    FVault.Store.BeginWrite;
    try
      Info := Default(TCommitInfo);
      Info.Kind := ckRestoreNotebook;
      Info.Source := FromCommit;
      RunChange(Target, Info, '');
      FVault.Store.Commit;
    except
      FVault.Store.Rollback;
      raise;
    end;
    Result := True;
  finally
    Target.Free;
  end;
end;

function TRepository.ReplaceInPages(const Changes: TPageTextChangeArray;
  const FindTerm, WithTerm: string): Boolean;
var
  Tree: TNotebookTree;
  Page: TPageEntry;
  Info: TCommitInfo;
  Plain: TBytes;
  Seen: TStringList;
  Pages: array of TPageEntry;
  Texts: array of TBytes;
  I, N: Integer;
  Stamp: string;
begin
  if FindTerm = '' then
    raise ERepoError.Create(SEmptyFindTerm);
  Tree := LoadTree;
  Seen := TStringList.Create;
  try
    Seen.Sorted := True;
    // Check everything before writing anything.
    Pages := nil;
    Texts := nil;
    N := 0;
    for I := 0 to High(Changes) do
    begin
      if Seen.IndexOf(Changes[I].PageId) >= 0 then
        raise ERepoError.Create(SPageTwice);
      Seen.Add(Changes[I].PageId);
      Page := RequireVisible(Tree, Changes[I].PageId);
      Plain := StringToUtf8(Changes[I].Text);
      if BytesEqual(FObjects.ComputeId(okContent, Plain), Page.ContentId) then
        Continue;
      SetLength(Pages, N + 1);
      SetLength(Texts, N + 1);
      Pages[N] := Page;
      Texts[N] := Plain;
      Inc(N);
    end;
    if N = 0 then
      Exit(False);

    FVault.Store.BeginWrite;
    try
      Info := Default(TCommitInfo);
      Info.Kind := ckReplace;
      SetLength(Info.ReplacePages, N);
      Stamp := UtcNowIso;
      for I := 0 to N - 1 do
      begin
        Pages[I].ContentId := FObjects.Put(okContent, Texts[I]);
        Pages[I].ModifiedAt := Stamp;
        Tree.Update(Pages[I]);
        Info.ReplacePages[I] := Pages[I].Id;
      end;
      Info.ReplaceFind := FObjects.Put(okMessage, StringToUtf8(FindTerm));
      Info.ReplaceWith := FObjects.Put(okMessage, StringToUtf8(WithTerm));
      RunChange(Tree, Info, '');
      FVault.Store.Commit;
    except
      FVault.Store.Rollback;
      raise;
    end;
    Result := True;
  finally
    Seen.Free;
    Tree.Free;
  end;
end;

{ The nearest deleted ancestor of PageId (not the page itself), or ''. }
function FirstDeletedAncestor(Tree: TNotebookTree; const PageId: string): string;
var
  Page: TPageEntry;
  ParentId: string;
  Steps: Integer;
begin
  Result := '';
  if not Tree.Find(PageId, Page) then
    Exit;
  ParentId := Page.ParentId;
  Steps := 0;
  while (ParentId <> '') and (Steps <= Tree.Count) do
  begin
    if not Tree.Find(ParentId, Page) then
      Exit;
    if Page.Deleted then
      Exit(Page.Id);
    ParentId := Page.ParentId;
    Inc(Steps);
  end;
end;

function TRepository.ListTrash: TTrashEntryArray;
var
  Tree: TNotebookTree;
  Roots: TTrashEntryArray;
  Found: array of Boolean;
  I, J, N, Missing, Steps, Total: Integer;
  Root: string;
  Hash: TBytes;
  Info: TCommitInfo;
begin
  Result := nil;
  Tree := LoadTree;
  try
    // 1. Pages marked deleted are the Trash entries.
    Roots := nil;
    for I := 0 to Tree.Count - 1 do
      if Tree[I].Deleted then
      begin
        SetLength(Roots, Length(Roots) + 1);
        Roots[High(Roots)] := Default(TTrashEntry);
        Roots[High(Roots)].PageId := Tree[I].Id;
      end;
    if Length(Roots) = 0 then
      Exit;

    // 2. Count the visible-looking pages each one hides (decision R).
    for I := 0 to Tree.Count - 1 do
      if not Tree[I].Deleted then
      begin
        Root := FirstDeletedAncestor(Tree, Tree[I].Id);
        if Root <> '' then
          for J := 0 to High(Roots) do
            if Roots[J].PageId = Root then
              Inc(Roots[J].SubpageCount);
      end;
  finally
    Tree.Free;
  end;

  // 3. Walk the history from the newest commit to find each deletion; the
  //    order found is the order shown (most recent first).
  Found := nil;
  SetLength(Found, Length(Roots));
  Missing := Length(Roots);
  N := 0;
  SetLength(Result, Length(Roots));
  Hash := HeadHash;
  Steps := 0;
  Total := CommitCount;
  while (Length(Hash) > 0) and (Missing > 0) and (Steps < Total) do
  begin
    Inc(Steps);
    Info := ReadCommit(Hash);
    Hash := Info.ParentHash;
    if Info.Kind <> ckDelete then
      Continue;
    for J := 0 to High(Roots) do
      if not Found[J] and (Roots[J].PageId = Info.PageId) then
      begin
        Found[J] := True;
        Dec(Missing);
        Roots[J].DeletedAt := Info.Time;
        Roots[J].DeleteCommit := Info.Hash;
        Result[N] := Roots[J];
        Inc(N);
      end;
  end;
  // Entries whose deletion was not found (should not happen) go last.
  for J := 0 to High(Roots) do
    if not Found[J] then
    begin
      Result[N] := Roots[J];
      Inc(N);
    end;
end;

procedure TRepository.AppendCommit(Tree: TNotebookTree; var Info: TCommitInfo;
  const Message: string);
var
  Rec: TCommitRecord;
begin
  Info.Time := UtcNowIso;
  if Message <> '' then
    Info.MessageId := FObjects.Put(okMessage, StringToUtf8(Message))
  else
    Info.MessageId := nil;
  Rec.TreeId := FObjects.Put(okTree, Tree.ToJson);
  Rec.ParentHash := HeadHash;
  Rec.Seq := FVault.Store.LastCommitSeq + 1;
  Rec.Payload := FVault.SealWith(vkObject,
    CommitAad(Rec.Seq, Rec.ParentHash, Rec.TreeId), EncodePayload(Info));
  Rec.Hash := ComputeHash(Rec.ParentHash, Rec.TreeId, Rec.Payload);
  FVault.Store.InsertCommit(Rec);
  FVault.Store.SetRef(HeadRef, Rec.Hash);
  Info.Seq := Rec.Seq;
  Info.Hash := Rec.Hash;
  Info.ParentHash := Rec.ParentHash;
  Info.TreeId := Rec.TreeId;
  if Assigned(FOnCommitted) then
    FOnCommitted(Info);
end;

procedure TRepository.RunChange(Tree: TNotebookTree; var Info: TCommitInfo;
  const Message: string);
begin
  AppendCommit(Tree, Info, Message);
end;

function TRepository.RequireVisible(Tree: TNotebookTree; const PageId: string): TPageEntry;
begin
  if not Tree.Find(PageId, Result) then
    raise ERepoError.Create(SNoPage);
  if not IsVisible(Tree, PageId) then
    raise ERepoError.Create(SPageNotVisible);
end;

procedure TRepository.CheckTitle(const Title: string);
begin
  if Trim(Title) = '' then
    raise ERepoError.Create(SEmptyTitle);
end;

function TRepository.VisibleIndex(Tree: TNotebookTree; const PageId: string): Integer;
var
  Page: TPageEntry;
  Kids: TPageIndexArray;
  I, N: Integer;
begin
  Result := -1;
  if not Tree.Find(PageId, Page) then
    Exit;
  Kids := Tree.Children(Page.ParentId, False);
  N := 0;
  for I := 0 to High(Kids) do
  begin
    if Tree[Kids[I]].Id = PageId then
      Exit(N);
    Inc(N);
  end;
end;

procedure TRepository.PlaceAt(Tree: TNotebookTree; const PageId, ParentId: string;
  Position: Integer);
var
  Page, Sibling: TPageEntry;
  All: TPageIndexArray;
  Ids: array of string;
  I, N, Visible, InsertAt: Integer;
begin
  Tree.Find(PageId, Page);
  Page.ParentId := ParentId;
  Tree.Update(Page);

  // Siblings in their current order, deleted ones included, without the page.
  All := Tree.Children(ParentId, True);
  Ids := nil;
  SetLength(Ids, Length(All));
  N := 0;
  Visible := 0;
  InsertAt := -1;
  for I := 0 to High(All) do
  begin
    Sibling := Tree[All[I]];
    if Sibling.Id = PageId then
      Continue;
    if (InsertAt < 0) and (Position >= 0) and not Sibling.Deleted and
      (Visible = Position) then
      InsertAt := N;
    if not Sibling.Deleted then
      Inc(Visible);
    Ids[N] := Sibling.Id;
    Inc(N);
  end;
  if InsertAt < 0 then
    InsertAt := N;

  // Renumber: siblings before InsertAt, the page, the rest.
  SetLength(Ids, N + 1);
  for I := N downto InsertAt + 1 do
    Ids[I] := Ids[I - 1];
  Ids[InsertAt] := PageId;
  for I := 0 to High(Ids) do
  begin
    Tree.Find(Ids[I], Sibling);
    if Sibling.SortOrder <> I then
    begin
      Sibling.SortOrder := I;
      Tree.Update(Sibling);
    end;
  end;
end;

function TRepository.CreatePage(const ParentId, Title, Text: string;
  Position: Integer): string;
var
  Tree: TNotebookTree;
  Page: TPageEntry;
  Info: TCommitInfo;
begin
  CheckTitle(Title);
  Tree := LoadTree;
  try
    if (ParentId <> '') and not IsVisible(Tree, ParentId) then
      raise ERepoError.Create(SBadParent);
    FVault.Store.BeginWrite;
    try
      Page := Default(TPageEntry);
      Page.Id := NewUuid;
      Page.ParentId := ParentId;
      Page.SortOrder := 0;
      Page.TitleId := FObjects.Put(okTitle, StringToUtf8(Title));
      Page.ContentId := FObjects.Put(okContent, StringToUtf8(Text));
      Page.Deleted := False;
      Page.CreatedAt := UtcNowIso;
      Page.ModifiedAt := Page.CreatedAt;
      Tree.Add(Page);
      PlaceAt(Tree, Page.Id, ParentId, Position);

      Info := Default(TCommitInfo);
      Info.Kind := ckCreate;
      Info.PageId := Page.Id;
      RunChange(Tree, Info, '');
      FVault.Store.Commit;
    except
      FVault.Store.Rollback;
      raise;
    end;
    Result := Page.Id;
  finally
    Tree.Free;
  end;
end;

function TRepository.EditPage(const PageId, Text: string; const Message: string): Boolean;
var
  Tree: TNotebookTree;
  Page: TPageEntry;
  Info: TCommitInfo;
  Plain: TBytes;
begin
  Tree := LoadTree;
  try
    Page := RequireVisible(Tree, PageId);
    Plain := StringToUtf8(Text);
    if BytesEqual(FObjects.ComputeId(okContent, Plain), Page.ContentId) then
      Exit(False);
    FVault.Store.BeginWrite;
    try
      Page.ContentId := FObjects.Put(okContent, Plain);
      Page.ModifiedAt := UtcNowIso;
      Tree.Update(Page);
      Info := Default(TCommitInfo);
      Info.Kind := ckEdit;
      Info.PageId := PageId;
      RunChange(Tree, Info, Message);
      // RF25: the commit replaces the page's draft, in the same transaction.
      FVault.Store.DeleteDraft(PageId);
      FVault.Store.Commit;
    except
      FVault.Store.Rollback;
      raise;
    end;
    Result := True;
  finally
    Tree.Free;
  end;
end;

function TRepository.RenamePage(const PageId, Title: string): Boolean;
var
  Tree: TNotebookTree;
  Page: TPageEntry;
  Info: TCommitInfo;
  Plain: TBytes;
begin
  CheckTitle(Title);
  Tree := LoadTree;
  try
    Page := RequireVisible(Tree, PageId);
    Plain := StringToUtf8(Title);
    if BytesEqual(FObjects.ComputeId(okTitle, Plain), Page.TitleId) then
      Exit(False);
    FVault.Store.BeginWrite;
    try
      Page.TitleId := FObjects.Put(okTitle, Plain);
      Page.ModifiedAt := UtcNowIso;
      Tree.Update(Page);
      Info := Default(TCommitInfo);
      Info.Kind := ckRename;
      Info.PageId := PageId;
      RunChange(Tree, Info, '');
      FVault.Store.Commit;
    except
      FVault.Store.Rollback;
      raise;
    end;
    Result := True;
  finally
    Tree.Free;
  end;
end;

procedure TRepository.MovePage(const PageId, NewParentId: string; Position: Integer);
var
  Tree: TNotebookTree;
  Page: TPageEntry;
  Info: TCommitInfo;
begin
  Tree := LoadTree;
  try
    Page := RequireVisible(Tree, PageId);
    if Page.ParentId = NewParentId then
    begin
      ReorderPage(PageId, Position);
      Exit;
    end;
    if (NewParentId = PageId) or ((NewParentId <> '') and
      Tree.IsAncestor(PageId, NewParentId)) then
      raise ERepoError.Create(SMoveIntoItself);
    if (NewParentId <> '') and not IsVisible(Tree, NewParentId) then
      raise ERepoError.Create(SBadParent);
    FVault.Store.BeginWrite;
    try
      PlaceAt(Tree, PageId, NewParentId, Position);
      Info := Default(TCommitInfo);
      Info.Kind := ckMove;
      Info.PageId := PageId;
      Info.FromParent := Page.ParentId;
      Info.ToParent := NewParentId;
      RunChange(Tree, Info, '');
      FVault.Store.Commit;
    except
      FVault.Store.Rollback;
      raise;
    end;
  finally
    Tree.Free;
  end;
end;

function TRepository.ReorderPage(const PageId: string; Position: Integer): Boolean;
var
  Tree: TNotebookTree;
  Page: TPageEntry;
  Info: TCommitInfo;
  Current, Last: Integer;
begin
  Tree := LoadTree;
  try
    Page := RequireVisible(Tree, PageId);
    Current := VisibleIndex(Tree, PageId);
    Last := Length(Tree.Children(Page.ParentId, False)) - 1;
    if (Position < 0) or (Position > Last) then
      Position := Last;
    if Position = Current then
      Exit(False);
    FVault.Store.BeginWrite;
    try
      PlaceAt(Tree, PageId, Page.ParentId, Position);
      Info := Default(TCommitInfo);
      Info.Kind := ckReorder;
      Info.PageId := PageId;
      RunChange(Tree, Info, '');
      FVault.Store.Commit;
    except
      FVault.Store.Rollback;
      raise;
    end;
    Result := True;
  finally
    Tree.Free;
  end;
end;

procedure TRepository.DeletePage(const PageId: string; WithChildren: Boolean);
var
  Tree: TNotebookTree;
  Page: TPageEntry;
  Info: TCommitInfo;
  Kids: TPageIndexArray;
  KidIds: array of string;
  Place, I: Integer;
begin
  Tree := LoadTree;
  try
    Page := RequireVisible(Tree, PageId);
    FVault.Store.BeginWrite;
    try
      Place := VisibleIndex(Tree, PageId);
      Kids := Tree.Children(PageId, False);
      KidIds := nil;
      SetLength(KidIds, Length(Kids));
      for I := 0 to High(Kids) do
        KidIds[I] := Tree[Kids[I]].Id;

      Page.Deleted := True;
      Tree.Update(Page);
      // Decision R: with the children, only the page is marked; its
      // subtree is hidden with it and comes back with it.
      if not WithChildren then
        for I := 0 to High(KidIds) do
          PlaceAt(Tree, KidIds[I], Page.ParentId, Place + I);

      Info := Default(TCommitInfo);
      Info.Kind := ckDelete;
      Info.PageId := PageId;
      Info.WithChildren := WithChildren;
      RunChange(Tree, Info, '');
      FVault.Store.Commit;
    except
      FVault.Store.Rollback;
      raise;
    end;
  finally
    Tree.Free;
  end;
end;

procedure TRepository.RestorePage(const PageId: string);
var
  Tree: TNotebookTree;
  Page: TPageEntry;
  Info: TCommitInfo;
begin
  Tree := LoadTree;
  try
    if not Tree.Find(PageId, Page) then
      raise ERepoError.Create(SNoPage);
    if not Page.Deleted then
      raise ERepoError.Create(SPageNotInTrash);
    FVault.Store.BeginWrite;
    try
      Page.Deleted := False;
      Tree.Update(Page);
      if (Page.ParentId <> '') and not IsVisible(Tree, Page.ParentId) then
        PlaceAt(Tree, PageId, '', -1);
      Info := Default(TCommitInfo);
      Info.Kind := ckRestore;
      Info.PageId := PageId;
      RunChange(Tree, Info, '');
      FVault.Store.Commit;
    except
      FVault.Store.Rollback;
      raise;
    end;
  finally
    Tree.Free;
  end;
end;

function TRepository.RevertPage(const PageId: string; const FromCommit: TBytes): Boolean;
var
  Tree, OldTree: TNotebookTree;
  Page, OldPage: TPageEntry;
  Info: TCommitInfo;
begin
  OldTree := LoadTreeAt(FromCommit);
  try
    if not OldTree.Find(PageId, OldPage) then
      raise ERepoError.Create(SPageNotInVersion);
  finally
    OldTree.Free;
  end;
  // The old text must still be there.
  FObjects.Get(okContent, OldPage.ContentId);

  Tree := LoadTree;
  try
    Page := RequireVisible(Tree, PageId);
    if BytesEqual(Page.ContentId, OldPage.ContentId) then
      Exit(False);
    FVault.Store.BeginWrite;
    try
      Page.ContentId := OldPage.ContentId;
      Page.ModifiedAt := UtcNowIso;
      Tree.Update(Page);
      Info := Default(TCommitInfo);
      Info.Kind := ckRevert;
      Info.PageId := PageId;
      Info.Source := FromCommit;
      RunChange(Tree, Info, '');
      FVault.Store.Commit;
    except
      FVault.Store.Rollback;
      raise;
    end;
    Result := True;
  finally
    Tree.Free;
  end;
end;

end.
