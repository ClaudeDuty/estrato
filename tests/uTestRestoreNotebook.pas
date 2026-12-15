unit uTestRestoreNotebook;

{ Tests for restoring the whole notebook to a version (phase 5.4): the
  state brought back, pages created later going to the Trash, the summary,
  undoing it, refusing a version whose content is missing, the page history,
  the description and rekey. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpcunit, testregistry, uCrypto, uBytes, uVault, uSession, uRepo,
  uNotebook, uVerify, uSqlite, uCommitText, uTestHelpers;

type
  TRestoreNotebookTest = class(TTestCase)
  private
    FPath: string;
    FSession: TSession;
    A, B, C, D: string;
    FVersion: TBytes;   // the notebook to go back to
    function TextNow(const PageId: string): string;
    function TitleNow(const PageId: string): string;
    function Visible(const PageId: string): Boolean;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestStateBroughtBack;
    procedure TestPlan;
    procedure TestNewPagesGoToTrash;
    procedure TestUndo;
    procedure TestNothingToDo;
    procedure TestRefusedWhenContentMissing;
    procedure TestPageHistoryShowsIt;
    procedure TestDescriptionAndRekey;
  end;

implementation

const
  Password = 'restore test password';

procedure TRestoreNotebookTest.SetUp;
begin
  FPath := TempNotebookPath;
  FSession := TSession.CreateNew(FPath, AsciiBytes(Password), 'Personal', CheapKdf);
  A := FSession.Repo.CreatePage('', 'Alpha', 'alpha 1');
  B := FSession.Repo.CreatePage('', 'Bravo', 'bravo 1');
  FVersion := FSession.Repo.HeadHash;
  // After that version: an edit, a rename, a deletion, new pages.
  FSession.Repo.EditPage(A, 'alpha 2');
  FSession.Repo.RenamePage(B, 'Bravo renamed');
  FSession.Repo.DeletePage(B, True);
  C := FSession.Repo.CreatePage('', 'Charlie', 'charlie');
  D := FSession.Repo.CreatePage(C, 'Delta', 'delta');
end;

procedure TRestoreNotebookTest.TearDown;
begin
  FSession.Free;
  DeleteNotebookFiles(FPath);
end;

function TRestoreNotebookTest.TextNow(const PageId: string): string;
begin
  Result := FSession.Repo.PageTextAt(PageId, FSession.Repo.HeadHash);
end;

function TRestoreNotebookTest.TitleNow(const PageId: string): string;
var
  Tree: TNotebookTree;
  Page: TPageEntry;
begin
  Tree := FSession.Repo.LoadTree;
  try
    AssertTrue('Page in the tree', Tree.Find(PageId, Page));
    Result := FSession.Repo.GetTitle(Page);
  finally
    Tree.Free;
  end;
end;

function TRestoreNotebookTest.Visible(const PageId: string): Boolean;
var
  Tree: TNotebookTree;
begin
  Tree := FSession.Repo.LoadTree;
  try
    Result := TRepository.IsVisible(Tree, PageId);
  finally
    Tree.Free;
  end;
end;

procedure TRestoreNotebookTest.TestStateBroughtBack;
var
  Head: TCommitInfo;
begin
  AssertTrue('Restored', FSession.Repo.RestoreNotebook(FVersion));
  AssertEquals('Alpha''s text', 'alpha 1', TextNow(A));
  AssertTrue('Bravo visible again', Visible(B));
  AssertEquals('Bravo''s title', 'Bravo', TitleNow(B));
  Head := FSession.Repo.ReadCommit(FSession.Repo.HeadHash);
  AssertTrue('Kind', Head.Kind = ckRestoreNotebook);
  AssertEquals('Kind name', 'restore_notebook', CommitKindName(Head.Kind));
  AssertEquals('Source', BytesToHex(FVersion), BytesToHex(Head.Source));
  AssertEquals('No page of its own', '', Head.PageId);
  AssertTrue('Integrity', VerifyOk(VerifyNotebook(FSession.Vault)));
  // The later history is still there.
  AssertEquals('Alpha''s later text kept', 'alpha 2',
    FSession.Repo.PageTextAt(A, Head.ParentHash));
end;

procedure TRestoreNotebookTest.TestPlan;
var
  Plan: TRestorePlan;
begin
  Plan := FSession.Repo.PlanRestoreNotebook(FVersion);
  AssertEquals('Alpha gets another text', 1, Plan.TextChanges);
  AssertEquals('Bravo comes back', 1, Plan.BackFromTrash);
  // Charlie (Delta goes with it, hidden under Charlie).
  AssertEquals('Charlie and Delta leave', 2, Plan.ToTrash);
  AssertEquals('Nothing else', 0, Plan.OtherChanges);
end;

procedure TRestoreNotebookTest.TestNewPagesGoToTrash;
var
  Trash: TTrashEntryArray;
begin
  FSession.Repo.RestoreNotebook(FVersion);
  AssertFalse('Charlie hidden', Visible(C));
  AssertFalse('Delta hidden', Visible(D));
  Trash := FSession.Repo.ListTrash;
  AssertEquals('One entry: Charlie, with Delta under it', 1, Length(Trash));
  AssertEquals('Charlie', C, Trash[0].PageId);
  AssertEquals('Delta went along', 1, Trash[0].SubpageCount);
  // Restoring Charlie brings Delta too, texts intact.
  FSession.Repo.RestorePage(C);
  AssertTrue('Delta back', Visible(D));
  AssertEquals('Delta''s text', 'delta', TextNow(D));
end;

procedure TRestoreNotebookTest.TestUndo;
var
  Before: TBytes;
begin
  Before := FSession.Repo.HeadHash;
  FSession.Repo.RestoreNotebook(FVersion);
  // Going back to the notebook before the restore.
  AssertTrue('Undone', FSession.Repo.RestoreNotebook(Before));
  AssertEquals('Alpha again', 'alpha 2', TextNow(A));
  AssertFalse('Bravo in the Trash again', Visible(B));
  AssertTrue('Charlie visible again', Visible(C));
  AssertTrue('Delta visible again', Visible(D));
end;

procedure TRestoreNotebookTest.TestNothingToDo;
var
  Count: Integer;
begin
  Count := FSession.Repo.CommitCount;
  AssertFalse('Already like that', FSession.Repo.RestoreNotebook(FSession.Repo.HeadHash));
  AssertEquals('No commit', Count, FSession.Repo.CommitCount);
end;

procedure TRestoreNotebookTest.TestRefusedWhenContentMissing;
var
  Tree: TNotebookTree;
  Page: TPageEntry;
  Stmt: TSqliteStatement;
begin
  // A damaged file: Alpha's first text is gone, so that notebook cannot
  // come back whole.
  Tree := FSession.Repo.LoadTreeAt(FVersion);
  try
    AssertTrue('Alpha then', Tree.Find(A, Page));
  finally
    Tree.Free;
  end;
  Stmt := FSession.Vault.Store.Db.Prepare('DELETE FROM objects WHERE id = ?');
  try
    Stmt.BindBlob(1, Page.ContentId);
    Stmt.Execute;
  finally
    Stmt.Free;
  end;
  try
    FSession.Repo.PlanRestoreNotebook(FVersion);
    Fail('A version with missing content could be restored');
  except
    on ERepoError do
      ; // expected
  end;
end;

procedure TRestoreNotebookTest.TestPageHistoryShowsIt;
var
  Versions: TCommitInfoArray;
begin
  FSession.Repo.RestoreNotebook(FVersion);
  Versions := FSession.Repo.PageVersions(A);
  AssertTrue('Newest version of Alpha is the restore', Versions[0].Kind = ckRestoreNotebook);
  AssertEquals('Three versions', 3, Length(Versions));
  // Bravo's text did not change: the restore is not one of its versions.
  Versions := FSession.Repo.PageVersions(B);
  AssertTrue('Bravo''s newest is its creation', Versions[0].Kind = ckCreate);
end;

procedure TRestoreNotebookTest.TestDescriptionAndRekey;
var
  Head: TCommitInfo;
  Keep: TSlotPasswordArray;
  SourceSeq: Int64;
begin
  SourceSeq := FSession.Repo.ReadCommit(FVersion).Seq;
  FSession.Repo.RestoreNotebook(FVersion);
  Head := FSession.Repo.ReadCommit(FSession.Repo.HeadHash);
  AssertEquals('Description', Format('Restored the notebook to version #%d', [SourceSeq]),
    DescribeCommit(FSession.Repo, Head));
  Keep := nil;
  SetLength(Keep, 1);
  Keep[0].SlotId := 1;
  Keep[0].Password := AsciiBytes(Password);
  FSession.Rekey(Keep, CheapKdf);
  Head := FSession.Repo.ReadCommit(FSession.Repo.HeadHash);
  AssertEquals('Source follows the rekey', Format('Restored the notebook to version #%d',
    [SourceSeq]), DescribeCommit(FSession.Repo, Head));
  AssertTrue('Integrity after rekey', VerifyOk(VerifyNotebook(FSession.Vault)));
end;

initialization
  RegisterTest(TRestoreNotebookTest);

end.
