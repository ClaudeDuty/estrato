unit uNotebook;

(* The page tree in memory: the whole notebook as it is in one commit.

  Serialized (before being stored as a "tree" object) as compact JSON:
    {"v":1,"pages":[{"id":"<uuid>","parent":"<uuid or empty>","order":0,
      "title":"<object id hex>","content":"<object id hex>",
      "deleted":false,"created":"<UTC ISO 8601>","modified":"<UTC ISO 8601>"}]}
  Pages are written sorted by id, so the same tree always gives the same
  bytes (and therefore the same object id). The parser is strict: unknown
  keys, wrong types, bad ids, missing parents and cycles are rejected.

  Titles and text are separate objects referenced by id, so the tree holds
  no readable text at all. *)

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

const
  TreeFormatVersion = 1;

type
  ETreeError = class(Exception);

  TPageEntry = record
    Id: string;          // UUID, lower case, no braces
    ParentId: string;    // '' = top level
    SortOrder: Integer;  // position among siblings (RF12)
    TitleId: TBytes;     // object id of the title (32 bytes)
    ContentId: TBytes;   // object id of the text (32 bytes)
    Deleted: Boolean;    // in the Trash (RF13)
    CreatedAt: string;   // UTC, YYYY-MM-DDThh:mm:ssZ (RF14)
    ModifiedAt: string;
  end;
  TPageIndexArray = array of Integer;

  TNotebookTree = class
  private
    FPages: array of TPageEntry;
    function GetCount: Integer;
    function GetPage(Index: Integer): TPageEntry;
  public
    function IndexOf(const Id: string): Integer;
    function Find(const Id: string; out Page: TPageEntry): Boolean;
    { Raises ETreeError if the id exists or the parent does not. }
    procedure Add(const Page: TPageEntry);
    { Replaces the page with the same id. Raises ETreeError if missing. }
    procedure Update(const Page: TPageEntry);
    { Indexes of the children of ParentId ('' = top level), sorted by
      SortOrder, then by id. }
    function Children(const ParentId: string; IncludeDeleted: Boolean): TPageIndexArray;
    { True if AncestorId is PageId's parent, grandparent, ... }
    function IsAncestor(const AncestorId, PageId: string): Boolean;
    function Clone: TNotebookTree;
    function ToJson: TBytes;
    { Raises ETreeError on anything invalid. }
    class function FromJson(const Data: TBytes): TNotebookTree;
    property Count: Integer read GetCount;
    property Pages[Index: Integer]: TPageEntry read GetPage; default;
  end;

function IsValidUuid(const S: string): Boolean;

implementation

uses
  fpjson, jsonparser, uBytes;

resourcestring
  SDuplicatePage = 'Page %s already exists in the tree.';
  SUnknownPage = 'Page %s does not exist in the tree.';
  SUnknownParent = 'The parent page %s does not exist.';
  SBadTree = 'The notebook structure is damaged (%s).';

const
  ObjectIdHexLength = 64;

function IsValidUuid(const S: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  if Length(S) <> 36 then
    Exit;
  for I := 1 to 36 do
    case I of
      9, 14, 19, 24:
        if S[I] <> '-' then
          Exit;
    else
      if not (S[I] in ['0'..'9', 'a'..'f']) then
        Exit;
    end;
  Result := True;
end;

procedure BadTree(const Detail: string);
begin
  raise ETreeError.CreateFmt(SBadTree, [Detail]);
end;

{ TNotebookTree }

function TNotebookTree.GetCount: Integer;
begin
  Result := Length(FPages);
end;

function TNotebookTree.GetPage(Index: Integer): TPageEntry;
begin
  Result := FPages[Index];
end;

function TNotebookTree.IndexOf(const Id: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FPages) do
    if FPages[I].Id = Id then
      Exit(I);
  Result := -1;
end;

function TNotebookTree.Find(const Id: string; out Page: TPageEntry): Boolean;
var
  I: Integer;
begin
  I := IndexOf(Id);
  Result := I >= 0;
  if Result then
    Page := FPages[I]
  else
    Page := Default(TPageEntry);
end;

procedure TNotebookTree.Add(const Page: TPageEntry);
begin
  if IndexOf(Page.Id) >= 0 then
    raise ETreeError.CreateFmt(SDuplicatePage, [Page.Id]);
  if (Page.ParentId <> '') and (IndexOf(Page.ParentId) < 0) then
    raise ETreeError.CreateFmt(SUnknownParent, [Page.ParentId]);
  SetLength(FPages, Length(FPages) + 1);
  FPages[High(FPages)] := Page;
end;

procedure TNotebookTree.Update(const Page: TPageEntry);
var
  I: Integer;
begin
  I := IndexOf(Page.Id);
  if I < 0 then
    raise ETreeError.CreateFmt(SUnknownPage, [Page.Id]);
  if (Page.ParentId <> '') and (IndexOf(Page.ParentId) < 0) then
    raise ETreeError.CreateFmt(SUnknownParent, [Page.ParentId]);
  FPages[I] := Page;
end;

function TNotebookTree.Children(const ParentId: string;
  IncludeDeleted: Boolean): TPageIndexArray;
var
  I, J, N, Tmp: Integer;

  function Before(A, B: Integer): Boolean;
  begin
    if FPages[A].SortOrder <> FPages[B].SortOrder then
      Result := FPages[A].SortOrder < FPages[B].SortOrder
    else
      Result := FPages[A].Id < FPages[B].Id;
  end;

begin
  Result := nil;
  SetLength(Result, Length(FPages));
  N := 0;
  for I := 0 to High(FPages) do
    if (FPages[I].ParentId = ParentId) and (IncludeDeleted or not FPages[I].Deleted) then
    begin
      Result[N] := I;
      Inc(N);
    end;
  SetLength(Result, N);
  // Insertion sort: sibling lists are short.
  for I := 1 to N - 1 do
  begin
    J := I;
    while (J > 0) and Before(Result[J], Result[J - 1]) do
    begin
      Tmp := Result[J];
      Result[J] := Result[J - 1];
      Result[J - 1] := Tmp;
      Dec(J);
    end;
  end;
end;

function TNotebookTree.IsAncestor(const AncestorId, PageId: string): Boolean;
var
  I, Steps: Integer;
begin
  Result := False;
  I := IndexOf(PageId);
  Steps := 0;
  while (I >= 0) and (FPages[I].ParentId <> '') and (Steps <= Length(FPages)) do
  begin
    if FPages[I].ParentId = AncestorId then
      Exit(True);
    I := IndexOf(FPages[I].ParentId);
    Inc(Steps);
  end;
end;

function TNotebookTree.Clone: TNotebookTree;
var
  I: Integer;
begin
  Result := TNotebookTree.Create;
  SetLength(Result.FPages, Length(FPages));
  for I := 0 to High(FPages) do
    Result.FPages[I] := FPages[I];
end;

function TNotebookTree.ToJson: TBytes;
var
  Root, Item: TJSONObject;
  List: TJSONArray;
  Order: array of Integer;
  I, J, Tmp: Integer;
  Text: TJSONStringType;
begin
  // Sort by id for a canonical encoding.
  Order := nil;
  SetLength(Order, Length(FPages));
  for I := 0 to High(Order) do
    Order[I] := I;
  for I := 1 to High(Order) do
  begin
    J := I;
    while (J > 0) and (FPages[Order[J]].Id < FPages[Order[J - 1]].Id) do
    begin
      Tmp := Order[J];
      Order[J] := Order[J - 1];
      Order[J - 1] := Tmp;
      Dec(J);
    end;
  end;

  Root := TJSONObject.Create;
  try
    Root.Add('v', TreeFormatVersion);
    List := TJSONArray.Create;
    Root.Add('pages', List);
    for I := 0 to High(Order) do
      with FPages[Order[I]] do
      begin
        Item := TJSONObject.Create;
        List.Add(Item);
        Item.Add('id', Id);
        Item.Add('parent', ParentId);
        Item.Add('order', SortOrder);
        Item.Add('title', BytesToHex(TitleId));
        Item.Add('content', BytesToHex(ContentId));
        Item.Add('deleted', Deleted);
        Item.Add('created', CreatedAt);
        Item.Add('modified', ModifiedAt);
      end;
    Root.CompressedJSON := True;
    Text := Root.AsJSON;
  finally
    Root.Free;
  end;
  Result := nil;
  SetLength(Result, Length(Text));
  if Length(Text) > 0 then
    Move(Text[1], Result[0], Length(Text));
end;

function GetMember(Obj: TJSONObject; const Name: string; Kind: TJSONtype): TJSONData;
begin
  Result := Obj.Find(Name);
  if (Result = nil) or (Result.JSONType <> Kind) then
    BadTree('field "' + Name + '"');
end;

function GetObjectId(Obj: TJSONObject; const Name: string): TBytes;
var
  S: string;
begin
  S := GetMember(Obj, Name, jtString).AsString;
  if (Length(S) <> ObjectIdHexLength) or not TryHexToBytes(S, Result) or
    (S <> BytesToHex(Result)) then  // lower case only
    BadTree('object id');
end;

class function TNotebookTree.FromJson(const Data: TBytes): TNotebookTree;
var
  Text: TJSONStringType;
  Parsed, Version: TJSONData;
  Root, Item: TJSONObject;
  List: TJSONArray;
  Page: TPageEntry;
  I: Integer;
begin
  Text := '';
  SetLength(Text, Length(Data));
  if Length(Data) > 0 then
    Move(Data[0], Text[1], Length(Data));

  try
    Parsed := GetJSON(Text);
  except
    on E: Exception do
      raise ETreeError.CreateFmt(SBadTree, ['JSON']);
  end;
  // GetJSON returns nil (no exception) for empty input.
  if Parsed = nil then
    BadTree('JSON');
  Result := TNotebookTree.Create;
  try
    try
      if Parsed.JSONType <> jtObject then
        BadTree('root');
      Root := TJSONObject(Parsed);
      if Root.Count <> 2 then
        BadTree('root keys');
      Version := GetMember(Root, 'v', jtNumber);
      if (TJSONNumber(Version).NumberType <> ntInteger) or
        (Version.AsInteger <> TreeFormatVersion) then
        BadTree('version');
      List := TJSONArray(GetMember(Root, 'pages', jtArray));

      // First pass: collect pages (parents may come later in the list).
      SetLength(Result.FPages, List.Count);
      for I := 0 to List.Count - 1 do
      begin
        if List.Items[I].JSONType <> jtObject then
          BadTree('page');
        Item := TJSONObject(List.Items[I]);
        if Item.Count <> 8 then
          BadTree('page keys');
        Page.Id := GetMember(Item, 'id', jtString).AsString;
        Page.ParentId := GetMember(Item, 'parent', jtString).AsString;
        if TJSONNumber(GetMember(Item, 'order', jtNumber)).NumberType <> ntInteger then
          BadTree('order');
        Page.SortOrder := Item.Find('order').AsInteger;
        Page.TitleId := GetObjectId(Item, 'title');
        Page.ContentId := GetObjectId(Item, 'content');
        Page.Deleted := GetMember(Item, 'deleted', jtBoolean).AsBoolean;
        Page.CreatedAt := GetMember(Item, 'created', jtString).AsString;
        Page.ModifiedAt := GetMember(Item, 'modified', jtString).AsString;
        if not IsValidUuid(Page.Id) then
          BadTree('page id');
        if (Page.ParentId <> '') and not IsValidUuid(Page.ParentId) then
          BadTree('parent id');
        if Result.IndexOf(Page.Id) >= 0 then
          BadTree('duplicate page');
        Result.FPages[I] := Page;
      end;

      // Second pass: parents exist, no page is its own ancestor.
      for I := 0 to High(Result.FPages) do
      begin
        Page := Result.FPages[I];
        if Page.ParentId = Page.Id then
          BadTree('cycle');
        if (Page.ParentId <> '') and (Result.IndexOf(Page.ParentId) < 0) then
          BadTree('missing parent');
        if Result.IsAncestor(Page.Id, Page.Id) then
          BadTree('cycle');
      end;
    finally
      Parsed.Free;
    end;
  except
    Result.Free;
    raise;
  end;
end;

end.
