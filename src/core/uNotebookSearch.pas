unit uNotebookSearch;

{ Find in Notebook (phase 4.3, RF32, RF33, RF37, decision BQ).

  Searches the committed text (or the titles) of the pages in a scope: the
  current page, the page and its subpages, or the whole notebook, which can
  include the Trash. Old versions can be included too; a text repeated in
  several versions of a page is read once. Drafts are not searched: they
  are not versions.

  The search runs one page or version per Step, so the interface can keep
  the window responsive and stop when asked (Esc). }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, uRepo, uNotebook, uSearch;

type
  TNotebookScope = (nsCurrentPage, nsPageAndSubpages, nsWholeNotebook);

  TNotebookSearchOptions = record
    Scope: TNotebookScope;
    StartPageId: string;          // the page of the first two scopes
    IncludeTrash: Boolean;        // whole notebook only
    IncludeOldVersions: Boolean;  // not with TitlesOnly
    TitlesOnly: Boolean;          // titles as they are now
  end;

  TNotebookMatch = record
    Start, Length: Integer;  // uSearch positions in the text searched
    Line: Integer;           // 1-based
    Snippet: string;         // the line, trimmed (UTF-8)
  end;
  TNotebookMatchArray = array of TNotebookMatch;

  TNotebookHit = record
    PageId: string;          // '' when a step found nothing
    Title: string;           // the title now
    InTrash: Boolean;        // not visible in the tree now
    Commit: TBytes;          // nil = the current text; else an old version
    VersionSeq: Int64;       // 0 for the current text
    VersionTime: string;     // UTC, '' for the current text
    InTitle: Boolean;        // the matches are in the title
    Matches: TNotebookMatchArray;
  end;
  TNotebookHitArray = array of TNotebookHit;

  { Internal: one page, now or in one version. }
  TNotebookSearchJob = record
    PageId: string;
    Commit: TBytes;
    Seq: Int64;
    Time: string;
  end;

  TNotebookSearch = class
  private
    FRepo: TRepository;
    FSearcher: TTextSearcher;
    FOptions: TNotebookSearchOptions;
    FHead: TNotebookTree;
    FJobs: array of TNotebookSearchJob;
    FNext: Integer;
    FSeen: TStringList;  // page id + content id already searched
    procedure AddPage(const PageId: string);
    procedure AddSubtree(const ParentId: string; IncludeDeleted: Boolean);
    function GetCount: Integer;
  public
    { Raises ESearchError for an invalid term (see uSearch). Does not own
      the repository. }
    constructor Create(ARepo: TRepository; const Term: UnicodeString;
      const TextOptions: TSearchOptions; const Options: TNotebookSearchOptions);
    destructor Destroy; override;
    { Searches the next page or version. False when there is nothing left;
      Hit.PageId = '' when this step found nothing. }
    function Step(out Hit: TNotebookHit): Boolean;
    property Position: Integer read FNext;
    property Count: Integer read GetCount;
  end;

implementation

uses
  uBytes, uObjects;

constructor TNotebookSearch.Create(ARepo: TRepository; const Term: UnicodeString;
  const TextOptions: TSearchOptions; const Options: TNotebookSearchOptions);
begin
  inherited Create;
  FRepo := ARepo;
  FOptions := Options;
  if FOptions.TitlesOnly then
    FOptions.IncludeOldVersions := False;
  if FOptions.Scope <> nsWholeNotebook then
    FOptions.IncludeTrash := False;
  FSearcher := TTextSearcher.Create(Term, TextOptions);
  FSeen := TStringList.Create;
  FSeen.Sorted := True;
  FHead := FRepo.LoadTree;
  case FOptions.Scope of
    nsCurrentPage:
      if TRepository.IsVisible(FHead, FOptions.StartPageId) then
        AddPage(FOptions.StartPageId);
    nsPageAndSubpages:
      if TRepository.IsVisible(FHead, FOptions.StartPageId) then
      begin
        AddPage(FOptions.StartPageId);
        AddSubtree(FOptions.StartPageId, False);
      end;
    nsWholeNotebook:
      AddSubtree('', FOptions.IncludeTrash);
  end;
end;

destructor TNotebookSearch.Destroy;
begin
  FHead.Free;
  FSeen.Free;
  FSearcher.Free;
  inherited Destroy;
end;

function TNotebookSearch.GetCount: Integer;
begin
  Result := Length(FJobs);
end;

{ The page now and, when asked, every version that changed its text. }
procedure TNotebookSearch.AddPage(const PageId: string);
var
  Versions: TCommitInfoArray;
  I, N: Integer;
begin
  N := Length(FJobs);
  SetLength(FJobs, N + 1);
  FJobs[N] := Default(TNotebookSearchJob);
  FJobs[N].PageId := PageId;
  if not FOptions.IncludeOldVersions then
    Exit;
  Versions := FRepo.PageVersions(PageId);
  for I := 0 to High(Versions) do
  begin
    N := Length(FJobs);
    SetLength(FJobs, N + 1);
    FJobs[N].PageId := PageId;
    FJobs[N].Commit := Versions[I].Hash;
    FJobs[N].Seq := Versions[I].Seq;
    FJobs[N].Time := Versions[I].Time;
  end;
end;

{ Depth first, in the tree's order. }
procedure TNotebookSearch.AddSubtree(const ParentId: string; IncludeDeleted: Boolean);
var
  Kids: TPageIndexArray;
  I: Integer;
begin
  Kids := FHead.Children(ParentId, IncludeDeleted);
  for I := 0 to High(Kids) do
  begin
    AddPage(FHead[Kids[I]].Id);
    AddSubtree(FHead[Kids[I]].Id, IncludeDeleted);
  end;
end;

function TNotebookSearch.Step(out Hit: TNotebookHit): Boolean;
var
  Job: TNotebookSearchJob;
  HeadPage, Page: TPageEntry;
  Tree: TNotebookTree;
  Key: string;
  Text: UnicodeString;
  Found: TSearchMatchArray;
  I, LineNo: Integer;
begin
  Hit := Default(TNotebookHit);
  if FNext >= Length(FJobs) then
    Exit(False);
  Result := True;
  Job := FJobs[FNext];
  Inc(FNext);
  if not FHead.Find(Job.PageId, HeadPage) then
    Exit;
  try
    if Length(Job.Commit) = 0 then
      Page := HeadPage
    else
    begin
      Tree := FRepo.LoadTreeAt(Job.Commit);
      try
        if not Tree.Find(Job.PageId, Page) then
          Exit;
      finally
        Tree.Free;
      end;
    end;

    if FOptions.TitlesOnly then
      Text := UTF8Decode(FRepo.GetTitle(Page))
    else
    begin
      // A text already searched for this page is not read again (BQ).
      Key := Job.PageId + ':' + BytesToHex(Page.ContentId);
      if FSeen.IndexOf(Key) >= 0 then
        Exit;
      FSeen.Add(Key);
      Text := UTF8Decode(FRepo.GetText(Page));
    end;

    FSearcher.SetText(Text);
    Found := FSearcher.FindAll;
    if Length(Found) = 0 then
      Exit;

    Hit.PageId := Job.PageId;
    Hit.Title := FRepo.GetTitle(HeadPage);
    Hit.InTrash := not TRepository.IsVisible(FHead, Job.PageId);
    Hit.Commit := Job.Commit;
    Hit.VersionSeq := Job.Seq;
    Hit.VersionTime := Job.Time;
    Hit.InTitle := FOptions.TitlesOnly;
    SetLength(Hit.Matches, Length(Found));
    for I := 0 to High(Found) do
    begin
      Hit.Matches[I].Start := Found[I].Start;
      Hit.Matches[I].Length := Found[I].Length;
      Hit.Matches[I].Snippet := UTF8Encode(LineSnippet(Text, Found[I].Start, LineNo));
      Hit.Matches[I].Line := LineNo;
    end;
  except
    on EObjectMissing do
      Hit := Default(TNotebookHit);  // permanently deleted content: skipped
  end;
end;

end.
