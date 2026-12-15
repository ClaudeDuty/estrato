unit uNotebookReplace;

{ Replace in Notebook (RF34, phase 5.6).

  PlanReplace reads the current text of the visible pages in the scope and
  lists the ones the replacement would change, with the number of matches
  and the text before and after (the preview). ApplyReplace writes the
  chosen pages as one commit "replace".

  Only the text of visible pages, as committed now, is changed: titles,
  pages in the Trash and old versions are not (decision CJ). A page with an
  uncommitted draft is listed but not chosen, and ApplyReplace refuses it
  (decision CK). A page whose text changed after the plan makes
  ApplyReplace refuse everything: the preview must be made again. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, uRepo, uNotebook, uDrafts, uSearch, uNotebookSearch;

type
  EReplaceError = class(Exception);
  { The notebook changed after the plan: make the preview again. }
  EReplaceStale = class(EReplaceError);

  TReplaceCandidate = record
    PageId: string;
    Title: string;       // the title now
    Matches: Integer;
    ContentId: TBytes;   // the text the plan read
    OldText: string;     // UTF-8, for the preview
    NewText: string;
    HasDraft: Boolean;
    Chosen: Boolean;     // starts as "not HasDraft"; the preview changes it
  end;
  TReplaceCandidateArray = array of TReplaceCandidate;

  TReplacePlan = record
    FindTerm: UnicodeString;     // as typed (kept in the commit)
    WithTerm: UnicodeString;
    Candidates: TReplaceCandidateArray;  // in the tree's order
  end;

{ The pages the replacement changes. Scope and StartPageId as in Find in
  Notebook (the start page must be visible for the first two scopes).
  Raises ESearchError for an invalid term. }
function PlanReplace(Repo: TRepository; Drafts: TDrafts;
  const FindTerm, WithTerm: UnicodeString; const TextOptions: TSearchOptions;
  Scope: TNotebookScope; const StartPageId: string): TReplacePlan;

{ All matches of the plan, or only of the chosen pages. }
function PlanMatches(const Plan: TReplacePlan; ChosenOnly: Boolean): Integer;
function PlanChosenPages(const Plan: TReplacePlan): Integer;

{ Writes the chosen pages as one commit and returns how many pages changed
  (0, and no commit, when none is chosen). Raises EReplaceError when a
  chosen page has a draft, EReplaceStale when a chosen page left the tree
  or got another text after the plan. }
function ApplyReplace(Repo: TRepository; Drafts: TDrafts;
  const Plan: TReplacePlan): Integer;

implementation

uses
  uBytes;

resourcestring
  SChosenHasDraft = 'The page "%s" has an uncommitted draft. Commit or discard it, ' +
    'then preview the replacement again.';
  SPlanStale = 'The page "%s" changed after the preview. Preview the replacement again.';

function PlanReplace(Repo: TRepository; Drafts: TDrafts;
  const FindTerm, WithTerm: UnicodeString; const TextOptions: TSearchOptions;
  Scope: TNotebookScope; const StartPageId: string): TReplacePlan;
var
  Searcher: TTextSearcher;
  Tree: TNotebookTree;
  DraftIds: TStringList;
  Plan: TReplacePlan;
  N: Integer;

  procedure Consider(const PageId: string);
  var
    Page: TPageEntry;
    Before, After: UnicodeString;
    Count: Integer;
    Item: TReplaceCandidate;
  begin
    Tree.Find(PageId, Page);
    Before := UTF8Decode(Repo.GetText(Page));
    Searcher.SetText(Before);
    After := Searcher.ReplaceAll(WithTerm, Count);
    if (Count = 0) or (After = Before) then
      Exit;
    Item := Default(TReplaceCandidate);
    Item.PageId := Page.Id;
    Item.Title := Repo.GetTitle(Page);
    Item.Matches := Count;
    Item.ContentId := Page.ContentId;
    Item.OldText := UTF8Encode(Before);
    Item.NewText := UTF8Encode(After);
    Item.HasDraft := DraftIds.IndexOf(Page.Id) >= 0;
    Item.Chosen := not Item.HasDraft;
    SetLength(Plan.Candidates, N + 1);
    Plan.Candidates[N] := Item;
    Inc(N);
  end;

  { Depth first, in the tree's order, visible pages only. }
  procedure ConsiderSubtree(const ParentId: string);
  var
    Kids: TPageIndexArray;
    I: Integer;
    Id: string;
  begin
    Kids := Tree.Children(ParentId, False);
    for I := 0 to High(Kids) do
    begin
      Id := Tree[Kids[I]].Id;
      Consider(Id);
      ConsiderSubtree(Id);
    end;
  end;

var
  Ids: TStringArray;
  I: Integer;
begin
  Plan := Default(TReplacePlan);
  Plan.FindTerm := FindTerm;
  Plan.WithTerm := WithTerm;
  N := 0;
  Searcher := TTextSearcher.Create(FindTerm, TextOptions);
  Tree := nil;
  DraftIds := TStringList.Create;
  try
    DraftIds.Sorted := True;
    Ids := Drafts.PageIds;
    for I := 0 to High(Ids) do
      DraftIds.Add(Ids[I]);
    Tree := Repo.LoadTree;
    case Scope of
      nsCurrentPage:
        if TRepository.IsVisible(Tree, StartPageId) then
          Consider(StartPageId);
      nsPageAndSubpages:
        if TRepository.IsVisible(Tree, StartPageId) then
        begin
          Consider(StartPageId);
          ConsiderSubtree(StartPageId);
        end;
      nsWholeNotebook:
        ConsiderSubtree('');
    end;
  finally
    Tree.Free;
    DraftIds.Free;
    Searcher.Free;
  end;
  Result := Plan;
end;

function PlanMatches(const Plan: TReplacePlan; ChosenOnly: Boolean): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(Plan.Candidates) do
    if Plan.Candidates[I].Chosen or not ChosenOnly then
      Inc(Result, Plan.Candidates[I].Matches);
end;

function PlanChosenPages(const Plan: TReplacePlan): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(Plan.Candidates) do
    if Plan.Candidates[I].Chosen then
      Inc(Result);
end;

function ApplyReplace(Repo: TRepository; Drafts: TDrafts;
  const Plan: TReplacePlan): Integer;
var
  Tree: TNotebookTree;
  Page: TPageEntry;
  DraftIds: TStringArray;
  Changes: TPageTextChangeArray;
  Item: TReplaceCandidate;
  I, J, N: Integer;
begin
  Changes := nil;
  N := 0;
  DraftIds := Drafts.PageIds;
  Tree := Repo.LoadTree;
  try
    for I := 0 to High(Plan.Candidates) do
    begin
      Item := Plan.Candidates[I];
      if not Item.Chosen then
        Continue;
      for J := 0 to High(DraftIds) do
        if DraftIds[J] = Item.PageId then
          raise EReplaceError.CreateFmt(SChosenHasDraft, [Item.Title]);
      // The new text was made from exactly this text.
      if not TRepository.IsVisible(Tree, Item.PageId) or
        not Tree.Find(Item.PageId, Page) or
        not BytesEqual(Page.ContentId, Item.ContentId) then
        raise EReplaceStale.CreateFmt(SPlanStale, [Item.Title]);
      SetLength(Changes, N + 1);
      Changes[N].PageId := Item.PageId;
      Changes[N].Text := Item.NewText;
      Inc(N);
    end;
  finally
    Tree.Free;
  end;
  if N = 0 then
    Exit(0);
  if not Repo.ReplaceInPages(Changes, UTF8Encode(Plan.FindTerm),
    UTF8Encode(Plan.WithTerm)) then
    Exit(0);
  Result := N;
end;

end.
