unit uTestReplace;

{ Tests for Replace in Notebook (RF34, phase 5.6): the plan (scopes, the
  Trash, titles, drafts), one commit for every page, regular expressions,
  a stale plan, the description, the page history, undoing it with a
  notebook restore, rekey and the checks of TRepository.ReplaceInPages. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpcunit, testregistry, uCrypto, uVault, uSession, uRepo, uNotebook, uDrafts,
  uVerify, uCommitText, uSearch, uNotebookSearch, uNotebookReplace, uTestHelpers;

type
  TReplaceTest = class(TTestCase)
  private
    FPath: string;
    FSession: TSession;
    A, B, C, D: string;
    function TextNow(const PageId: string): string;
    function Plan(const FindTerm, WithTerm: UnicodeString;
      Scope: TNotebookScope = nsWholeNotebook; const StartPageId: string = ''): TReplacePlan;
    function HeadInfo: TCommitInfo;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestPlanWholeNotebook;
    procedure TestPlanScopes;
    procedure TestApplyMakesOneCommit;
    procedure TestTrashAndTitlesUntouched;
    procedure TestRegexGroups;
    procedure TestDraftPageNotChosen;
    procedure TestStalePlanRefused;
    procedure TestNothingToReplace;
    procedure TestDescription;
    procedure TestPageHistoryAndUndo;
    procedure TestRekeyKeepsTerms;
    procedure TestRepositoryChecks;
  end;

implementation

const
  Password = 'replace test password';

procedure TReplaceTest.SetUp;
begin
  FPath := TempNotebookPath;
  FSession := TSession.CreateNew(FPath, AsciiBytes(Password), 'Personal', CheapKdf);
  // A (foo x2) > C (foo x1); B without foo; D in the Trash with foo; the
  // title of B has foo but its text does not.
  A := FSession.Repo.CreatePage('', 'Alpha', 'foo and foo');
  B := FSession.Repo.CreatePage('', 'Bravo foo', 'nothing here');
  C := FSession.Repo.CreatePage(A, 'Charlie', 'one foo');
  D := FSession.Repo.CreatePage('', 'Delta', 'foo in the trash');
  FSession.Repo.DeletePage(D, True);
end;

procedure TReplaceTest.TearDown;
begin
  FSession.Free;
  DeleteNotebookFiles(FPath);
end;

function TReplaceTest.TextNow(const PageId: string): string;
begin
  Result := FSession.Repo.PageTextAt(PageId, FSession.Repo.HeadHash);
end;

function TReplaceTest.Plan(const FindTerm, WithTerm: UnicodeString;
  Scope: TNotebookScope; const StartPageId: string): TReplacePlan;
begin
  Result := PlanReplace(FSession.Repo, FSession.Drafts, FindTerm, WithTerm,
    DefaultSearchOptions, Scope, StartPageId);
end;

function TReplaceTest.HeadInfo: TCommitInfo;
begin
  Result := FSession.Repo.ReadCommit(FSession.Repo.HeadHash);
end;

procedure TReplaceTest.TestPlanWholeNotebook;
var
  P: TReplacePlan;
begin
  P := Plan('foo', 'bar');
  AssertEquals('Two pages', 2, Length(P.Candidates));
  AssertEquals('Alpha first (tree order)', A, P.Candidates[0].PageId);
  AssertEquals('Alpha''s title', 'Alpha', P.Candidates[0].Title);
  AssertEquals('Alpha''s matches', 2, P.Candidates[0].Matches);
  AssertEquals('Alpha before', 'foo and foo', P.Candidates[0].OldText);
  AssertEquals('Alpha after', 'bar and bar', P.Candidates[0].NewText);
  AssertTrue('Alpha chosen', P.Candidates[0].Chosen);
  AssertEquals('Then Charlie', C, P.Candidates[1].PageId);
  AssertEquals('Charlie''s matches', 1, P.Candidates[1].Matches);
  AssertEquals('Total', 3, PlanMatches(P, False));
  AssertEquals('Chosen pages', 2, PlanChosenPages(P));
end;

procedure TReplaceTest.TestPlanScopes;
var
  P: TReplacePlan;
begin
  P := Plan('foo', 'bar', nsCurrentPage, C);
  AssertEquals('Current page: Charlie only', 1, Length(P.Candidates));
  AssertEquals('Charlie', C, P.Candidates[0].PageId);
  P := Plan('foo', 'bar', nsPageAndSubpages, A);
  AssertEquals('Alpha and Charlie', 2, Length(P.Candidates));
  P := Plan('foo', 'bar', nsCurrentPage, D);
  AssertEquals('A page in the Trash: nothing', 0, Length(P.Candidates));
end;

procedure TReplaceTest.TestApplyMakesOneCommit;
var
  P: TReplacePlan;
  Count: Integer;
  Info: TCommitInfo;
begin
  Count := FSession.Repo.CommitCount;
  P := Plan('foo', 'bar');
  AssertEquals('Two pages changed', 2, ApplyReplace(FSession.Repo, FSession.Drafts, P));
  AssertEquals('One commit', Count + 1, FSession.Repo.CommitCount);
  Info := HeadInfo;
  AssertTrue('Kind', Info.Kind = ckReplace);
  AssertEquals('Kind name', 'replace', CommitKindName(Info.Kind));
  AssertEquals('No page of its own', '', Info.PageId);
  AssertEquals('Pages in the commit', 2, Length(Info.ReplacePages));
  AssertEquals('Alpha listed', A, Info.ReplacePages[0]);
  AssertEquals('Charlie listed', C, Info.ReplacePages[1]);
  AssertEquals('Find term kept', 'foo', FSession.Repo.GetTerm(Info.ReplaceFind));
  AssertEquals('With term kept', 'bar', FSession.Repo.GetTerm(Info.ReplaceWith));
  AssertEquals('Alpha''s text', 'bar and bar', TextNow(A));
  AssertEquals('Charlie''s text', 'one bar', TextNow(C));
  AssertEquals('Bravo untouched', 'nothing here', TextNow(B));
  AssertTrue('Integrity', VerifyOk(VerifyNotebook(FSession.Vault)));
end;

procedure TReplaceTest.TestTrashAndTitlesUntouched;
var
  Tree: TNotebookTree;
  Page: TPageEntry;
begin
  ApplyReplace(FSession.Repo, FSession.Drafts, Plan('foo', 'bar'));
  AssertEquals('Delta (Trash) untouched', 'foo in the trash', TextNow(D));
  Tree := FSession.Repo.LoadTree;
  try
    AssertTrue('Bravo', Tree.Find(B, Page));
    AssertEquals('Bravo''s title untouched', 'Bravo foo', FSession.Repo.GetTitle(Page));
  finally
    Tree.Free;
  end;
end;

procedure TReplaceTest.TestRegexGroups;
var
  Options: TSearchOptions;
  P: TReplacePlan;
  E: string;
begin
  E := FSession.Repo.CreatePage('', 'Echo', 'ana@old.com, bob@old.com');
  Options := DefaultSearchOptions;
  Options.Mode := smRegex;
  P := PlanReplace(FSession.Repo, FSession.Drafts, '(\w+)@old', '$1@new', Options,
    nsCurrentPage, E);
  AssertEquals('One page', 1, Length(P.Candidates));
  AssertEquals('Two matches', 2, P.Candidates[0].Matches);
  ApplyReplace(FSession.Repo, FSession.Drafts, P);
  AssertEquals('Groups used', 'ana@new.com, bob@new.com', TextNow(E));
  AssertEquals('Pattern kept as typed', '(\w+)@old',
    FSession.Repo.GetTerm(HeadInfo.ReplaceFind));
end;

procedure TReplaceTest.TestDraftPageNotChosen;
var
  P: TReplacePlan;
  Count: Integer;
  Draft: TDraft;
begin
  FSession.Drafts.Save(C, 'one foo, being edited');
  P := Plan('foo', 'bar');
  AssertEquals('Charlie still listed', 2, Length(P.Candidates));
  AssertTrue('Charlie has a draft', P.Candidates[1].HasDraft);
  AssertFalse('Charlie not chosen', P.Candidates[1].Chosen);
  AssertFalse('Alpha has no draft', P.Candidates[0].HasDraft);

  // Choosing it anyway is refused, and nothing is written.
  Count := FSession.Repo.CommitCount;
  P.Candidates[1].Chosen := True;
  try
    ApplyReplace(FSession.Repo, FSession.Drafts, P);
    Fail('A page with a draft was replaced');
  except
    on E: EReplaceError do
      AssertFalse('Not reported as stale', E is EReplaceStale);
  end;
  AssertEquals('No commit', Count, FSession.Repo.CommitCount);

  // As planned: only Alpha; Charlie and its draft stay as they were.
  P.Candidates[1].Chosen := False;
  AssertEquals('One page', 1, ApplyReplace(FSession.Repo, FSession.Drafts, P));
  AssertEquals('Alpha replaced', 'bar and bar', TextNow(A));
  AssertEquals('Charlie untouched', 'one foo', TextNow(C));
  AssertTrue('Draft kept', FSession.Drafts.Load(C, Draft));
  AssertEquals('Draft text', 'one foo, being edited', Draft.Text);
end;

procedure TReplaceTest.TestStalePlanRefused;
var
  P: TReplacePlan;
  Count: Integer;
begin
  P := Plan('foo', 'bar');
  FSession.Repo.EditPage(C, 'one foo, edited after the preview');
  Count := FSession.Repo.CommitCount;
  try
    ApplyReplace(FSession.Repo, FSession.Drafts, P);
    Fail('A stale plan was applied');
  except
    on EReplaceStale do
      ; // expected
  end;
  AssertEquals('No commit', Count, FSession.Repo.CommitCount);
  AssertEquals('Alpha untouched', 'foo and foo', TextNow(A));

  // A page sent to the Trash after the preview is stale too.
  P := Plan('foo', 'bar');
  FSession.Repo.DeletePage(C, True);
  try
    ApplyReplace(FSession.Repo, FSession.Drafts, P);
    Fail('A page in the Trash was replaced');
  except
    on EReplaceStale do
      ; // expected
  end;
end;

procedure TReplaceTest.TestNothingToReplace;
var
  P: TReplacePlan;
  Count: Integer;
begin
  Count := FSession.Repo.CommitCount;
  P := Plan('zzz', 'bar');
  AssertEquals('No match: no page', 0, Length(P.Candidates));
  // Same text after the replacement: not listed.
  P := Plan('foo', 'FOO');
  AssertEquals('Case changes do count', 2, Length(P.Candidates));
  P := Plan('foo', 'foo');
  AssertEquals('Same text: no page', 0, Length(P.Candidates));
  // Nothing chosen: no commit.
  P := Plan('foo', 'bar');
  P.Candidates[0].Chosen := False;
  P.Candidates[1].Chosen := False;
  AssertEquals('Nothing chosen', 0, ApplyReplace(FSession.Repo, FSession.Drafts, P));
  AssertEquals('No commit', Count, FSession.Repo.CommitCount);
end;

procedure TReplaceTest.TestDescription;
var
  P: TReplacePlan;
  Long: string;
begin
  ApplyReplace(FSession.Repo, FSession.Drafts, Plan('foo', 'bar'));
  AssertEquals('Two pages', 'Replaced "foo" with "bar" in 2 pages',
    DescribeCommit(FSession.Repo, HeadInfo));
  ApplyReplace(FSession.Repo, FSession.Drafts, Plan('bar', '', nsCurrentPage, C));
  AssertEquals('One page, empty term', 'Replaced "bar" with "" in 1 page',
    DescribeCommit(FSession.Repo, HeadInfo));
  // A long term is cut at 40 characters, the last one an ellipsis.
  Long := 'one ' + StringOfChar('x', 50);
  P := Plan('one', UnicodeString(Long), nsCurrentPage, C);
  ApplyReplace(FSession.Repo, FSession.Drafts, P);
  // U+2026 in UTF-8.
  AssertEquals('Long term cut', 'Replaced "one" with "one ' + StringOfChar('x', 35) +
    #$E2#$80#$A6 + '" in 1 page', DescribeCommit(FSession.Repo, HeadInfo));
end;

procedure TReplaceTest.TestPageHistoryAndUndo;
var
  Versions: TCommitInfoArray;
  Before: TBytes;
begin
  Before := FSession.Repo.HeadHash;
  ApplyReplace(FSession.Repo, FSession.Drafts, Plan('foo', 'bar'));
  Versions := FSession.Repo.PageVersions(A);
  AssertEquals('Alpha: create and replace', 2, Length(Versions));
  AssertTrue('Newest is the replace', Versions[0].Kind = ckReplace);
  Versions := FSession.Repo.PageVersions(B);
  AssertEquals('Bravo: only its creation', 1, Length(Versions));
  // RF34: undone by restoring the notebook before it.
  AssertTrue('Restored', FSession.Repo.RestoreNotebook(Before));
  AssertEquals('Alpha back', 'foo and foo', TextNow(A));
  AssertEquals('Charlie back', 'one foo', TextNow(C));
end;

procedure TReplaceTest.TestRekeyKeepsTerms;
var
  Keep: TSlotPasswordArray;
begin
  ApplyReplace(FSession.Repo, FSession.Drafts, Plan('foo', 'bar'));
  Keep := nil;
  SetLength(Keep, 1);
  Keep[0].SlotId := 1;
  Keep[0].Password := AsciiBytes(Password);
  FSession.Rekey(Keep, CheapKdf);
  AssertEquals('Description after rekey', 'Replaced "foo" with "bar" in 2 pages',
    DescribeCommit(FSession.Repo, HeadInfo));
  AssertEquals('Find term after rekey', 'foo', FSession.Repo.GetTerm(HeadInfo.ReplaceFind));
  AssertTrue('Integrity after rekey', VerifyOk(VerifyNotebook(FSession.Vault)));
end;

procedure TReplaceTest.TestRepositoryChecks;
var
  Changes: TPageTextChangeArray;
  Count: Integer;

  procedure ExpectRefused(const What, FindTerm: string);
  begin
    try
      FSession.Repo.ReplaceInPages(Changes, FindTerm, 'x');
      Fail(What + ' was accepted');
    except
      on ERepoError do
        ; // expected
    end;
  end;

begin
  Count := FSession.Repo.CommitCount;
  Changes := nil;
  SetLength(Changes, 1);
  Changes[0].PageId := A;
  Changes[0].Text := 'new';
  ExpectRefused('An empty find term', '');
  SetLength(Changes, 2);
  Changes[1].PageId := A;
  Changes[1].Text := 'other';
  ExpectRefused('A page listed twice', 'foo');
  Changes[1].PageId := D;
  ExpectRefused('A page in the Trash', 'foo');
  AssertEquals('No commit', Count, FSession.Repo.CommitCount);
  // A page whose text stays the same is left out of the commit.
  Changes[1].PageId := B;
  Changes[1].Text := 'nothing here';
  AssertTrue('Replaced', FSession.Repo.ReplaceInPages(Changes, 'foo', 'x'));
  AssertEquals('Only Alpha in the commit', 1, Length(HeadInfo.ReplacePages));
  AssertFalse('Nothing changes', FSession.Repo.ReplaceInPages(Changes, 'foo', 'x'));
end;

initialization
  RegisterTest(TReplaceTest);

end.
