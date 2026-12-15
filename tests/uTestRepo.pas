unit uTestRepo;

{ Tests for uRepo (commits and page operations, RF10-RF14, RF25) and
  uCommitText (RF65). Each test uses a fresh notebook with a cheap KDF. }

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  SysUtils, fpcunit, testregistry, uCrypto, uBytes, uSqlite, uStore, uVault,
  uObjects, uNotebook, uRepo, uCommitText, uTestHelpers;

type
  TRepoTest = class(TTestCase)
  private
    FPath: string;
    FVault: TVault;
    FRepo: TRepository;
    procedure Reopen;
    function Tree: TNotebookTree;
    function TitleOf(const PageId: string): string;
    function TextOf(const PageId: string): string;
    function PageOf(const PageId: string): TPageEntry;
    function ChildTitles(const ParentId: string): string;
    function Head: TCommitInfo;
    procedure ExpectRepoError(const What: string; Op: Integer; const A, B: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    // Base
    procedure TestEmptyNotebook;
    procedure TestCreateTopLevelPage;
    procedure TestUnlimitedDepth;
    procedure TestHashChain;
    procedure TestPersistsAcrossReopen;
    procedure TestCreateAtPosition;
    procedure TestCreateRejectsBadInput;
    // Edit
    procedure TestEditChangesText;
    procedure TestEditUnchangedMakesNoCommit;
    procedure TestEditMessage;
    procedure TestEditBackToOldTextReusesObject;
    procedure TestEditDeletedPageRejected;
    // Structure
    procedure TestRename;
    procedure TestMoveToOtherParentAndTop;
    procedure TestMoveIntoItselfRejected;
    procedure TestReorder;
    // Trash
    procedure TestDeleteWithChildrenAndRestore;
    procedure TestDeleteKeepingChildren;
    procedure TestRestoreWithDeletedParentGoesToTop;
    procedure TestDeleteTwiceOrRestoreVisibleFails;
    // Revert
    procedure TestRevertBringsOldText;
    procedure TestRevertSameTextMakesNoCommit;
    // Descriptions (RF65)
    procedure TestDescriptions;
    procedure TestMissingTitleShowsPlaceholder;
    // Security and atomicity
    procedure TestNothingInClearInFile;
    procedure TestTamperedTreeIdRejected;
    procedure TestRequiresUnlockedVault;
    procedure TestRejectedOperationWritesNothing;
  end;

implementation

const
  Password = 'repository test password';
  OpCreateUnder = 1;
  OpMove = 2;
  OpEdit = 3;
  OpRestore = 4;
  OpDelete = 5;

procedure TRepoTest.SetUp;
begin
  FPath := TempNotebookPath;
  FVault := TVault.CreateNotebook(FPath, AsciiBytes(Password), 'Personal', CheapKdf);
  FRepo := TRepository.Create(FVault);
end;

procedure TRepoTest.TearDown;
begin
  FRepo.Free;
  FVault.Free;
  DeleteNotebookFiles(FPath);
end;

procedure TRepoTest.Reopen;
begin
  FreeAndNil(FRepo);
  FreeAndNil(FVault);
  FVault := TVault.OpenNotebook(FPath, AsciiBytes(Password));
  FRepo := TRepository.Create(FVault);
end;

function TRepoTest.Tree: TNotebookTree;
begin
  Result := FRepo.LoadTree;
end;

function TRepoTest.PageOf(const PageId: string): TPageEntry;
var
  T: TNotebookTree;
begin
  T := Tree;
  try
    AssertTrue('Page ' + PageId + ' exists', T.Find(PageId, Result));
  finally
    T.Free;
  end;
end;

function TRepoTest.TitleOf(const PageId: string): string;
begin
  Result := FRepo.GetTitle(PageOf(PageId));
end;

function TRepoTest.TextOf(const PageId: string): string;
begin
  Result := FRepo.GetText(PageOf(PageId));
end;

{ Visible children's titles, comma-separated, in order. }
function TRepoTest.ChildTitles(const ParentId: string): string;
var
  T: TNotebookTree;
  Kids: TPageIndexArray;
  I: Integer;
begin
  Result := '';
  T := Tree;
  try
    Kids := T.Children(ParentId, False);
    for I := 0 to High(Kids) do
    begin
      if I > 0 then
        Result := Result + ',';
      Result := Result + FRepo.GetTitle(T[Kids[I]]);
    end;
  finally
    T.Free;
  end;
end;

function TRepoTest.Head: TCommitInfo;
begin
  Result := FRepo.ReadCommit(FRepo.HeadHash);
end;

procedure TRepoTest.ExpectRepoError(const What: string; Op: Integer; const A, B: string);
var
  Commits: Integer;
begin
  Commits := FRepo.CommitCount;
  try
    case Op of
      OpCreateUnder: FRepo.CreatePage(A, B, '');
      OpMove: FRepo.MovePage(A, B);
      OpEdit: FRepo.EditPage(A, B);
      OpRestore: FRepo.RestorePage(A);
      OpDelete: FRepo.DeletePage(A, True);
    end;
    Fail(What + ': should raise ERepoError');
  except
    on ERepoError do
      ; // expected
  end;
  AssertEquals(What + ': no commit written', Commits, FRepo.CommitCount);
end;

{ Base }

procedure TRepoTest.TestEmptyNotebook;
var
  T: TNotebookTree;
begin
  AssertFalse('No commits', FRepo.HasCommits);
  AssertEquals('No HEAD', 0, Length(FRepo.HeadHash));
  AssertEquals('Count', 0, FRepo.CommitCount);
  T := Tree;
  try
    AssertEquals('Empty tree', 0, T.Count);
  finally
    T.Free;
  end;
end;

procedure TRepoTest.TestCreateTopLevelPage;
var
  Id: string;
  P: TPageEntry;
  Info: TCommitInfo;
begin
  Id := FRepo.CreatePage('', 'Ideas', 'First line' + LineEnding + 'Second line');
  AssertTrue('UUID', IsValidUuid(Id));
  AssertEquals('One commit', 1, FRepo.CommitCount);
  P := PageOf(Id);
  AssertEquals('Top level', '', P.ParentId);
  AssertFalse('Not deleted', P.Deleted);
  AssertTrue('Created time set', P.CreatedAt <> '');
  AssertEquals('Modified = created', P.CreatedAt, P.ModifiedAt);
  AssertEquals('Title', 'Ideas', TitleOf(Id));
  AssertEquals('Text', 'First line' + LineEnding + 'Second line', TextOf(Id));
  Info := Head;
  AssertTrue('Kind create', Info.Kind = ckCreate);
  AssertEquals('Page in commit', Id, Info.PageId);
  AssertEquals('First commit has no parent', 0, Length(Info.ParentHash));
end;

procedure TRepoTest.TestUnlimitedDepth;
var
  Ids: array[0..9] of string;
  I: Integer;
  T: TNotebookTree;
begin
  Ids[0] := FRepo.CreatePage('', 'Level 0', '');
  for I := 1 to 9 do
    Ids[I] := FRepo.CreatePage(Ids[I - 1], 'Level ' + IntToStr(I), '');
  T := Tree;
  try
    AssertEquals('Ten pages', 10, T.Count);
    AssertTrue('Deep ancestry', T.IsAncestor(Ids[0], Ids[9]));
    AssertTrue('Deepest is visible', TRepository.IsVisible(T, Ids[9]));
  finally
    T.Free;
  end;
end;

procedure TRepoTest.TestHashChain;
var
  C1, C2, C3: TCommitInfo;
begin
  FRepo.CreatePage('', 'A', '');
  FRepo.CreatePage('', 'B', '');
  FRepo.CreatePage('', 'C', '');
  C1 := FRepo.ReadCommitBySeq(1);
  C2 := FRepo.ReadCommitBySeq(2);
  C3 := FRepo.ReadCommitBySeq(3);
  AssertEquals('First has no parent', 0, Length(C1.ParentHash));
  AssertTrue('2 -> 1', BytesEqual(C2.ParentHash, C1.Hash));
  AssertTrue('3 -> 2', BytesEqual(C3.ParentHash, C2.Hash));
  AssertTrue('HEAD is the last', BytesEqual(FRepo.HeadHash, C3.Hash));
  AssertEquals('Hash size', 32, Length(C3.Hash));
end;

procedure TRepoTest.TestPersistsAcrossReopen;
var
  A, B: string;
  HeadBefore: TBytes;
begin
  A := FRepo.CreatePage('', 'Ação', 'coração ✓');
  B := FRepo.CreatePage(A, 'Sub', 'texto');
  HeadBefore := FRepo.HeadHash;
  Reopen;
  AssertTrue('Same HEAD', BytesEqual(HeadBefore, FRepo.HeadHash));
  AssertEquals('Title with accents', 'Ação', TitleOf(A));
  AssertEquals('Text with accents', 'coração ✓', TextOf(A));
  AssertEquals('Subpage parent', A, PageOf(B).ParentId);
end;

procedure TRepoTest.TestCreateAtPosition;
begin
  FRepo.CreatePage('', 'A', '');
  FRepo.CreatePage('', 'B', '');
  FRepo.CreatePage('', 'C', '');
  FRepo.CreatePage('', 'X', '', 1);
  AssertEquals('Inserted at position 1', 'A,X,B,C', ChildTitles(''));
  FRepo.CreatePage('', 'First', '', 0);
  AssertEquals('Inserted first', 'First,A,X,B,C', ChildTitles(''));
end;

procedure TRepoTest.TestCreateRejectsBadInput;
var
  A: string;
begin
  ExpectRepoError('Empty title', OpCreateUnder, '', '   ');
  ExpectRepoError('Unknown parent', OpCreateUnder, NewUuid, 'Child');
  A := FRepo.CreatePage('', 'A', '');
  FRepo.DeletePage(A, True);
  ExpectRepoError('Parent in the Trash', OpCreateUnder, A, 'Child');
end;

{ Edit }

procedure TRepoTest.TestEditChangesText;
var
  Id: string;
  P: TPageEntry;
begin
  Id := FRepo.CreatePage('', 'Notes', 'v1');
  AssertTrue('Edit returns True', FRepo.EditPage(Id, 'v2'));
  AssertEquals('Text changed', 'v2', TextOf(Id));
  AssertEquals('Two commits', 2, FRepo.CommitCount);
  AssertTrue('Kind edit', Head.Kind = ckEdit);
  P := PageOf(Id);
  AssertTrue('Modified not before created', P.ModifiedAt >= P.CreatedAt);
end;

procedure TRepoTest.TestEditUnchangedMakesNoCommit;
var
  Id: string;
begin
  Id := FRepo.CreatePage('', 'Notes', 'same');
  AssertFalse('Nothing to commit', FRepo.EditPage(Id, 'same'));
  AssertEquals('Still one commit', 1, FRepo.CommitCount);
end;

procedure TRepoTest.TestEditMessage;
var
  Id: string;
begin
  Id := FRepo.CreatePage('', 'Notes', 'v1');
  FRepo.EditPage(Id, 'v2', 'Fixed the typo');
  AssertEquals('Message', 'Fixed the typo', FRepo.GetMessage(Head));
  FRepo.EditPage(Id, 'v3');
  AssertEquals('No message', '', FRepo.GetMessage(Head));
end;

procedure TRepoTest.TestEditBackToOldTextReusesObject;
var
  Id: string;
  Original: TBytes;
begin
  Id := FRepo.CreatePage('', 'Notes', 'version A');
  Original := PageOf(Id).ContentId;
  FRepo.EditPage(Id, 'version B');
  FRepo.EditPage(Id, 'version A');
  AssertTrue('Same content object as at the start',
    BytesEqual(Original, PageOf(Id).ContentId));
end;

procedure TRepoTest.TestEditDeletedPageRejected;
var
  Id: string;
begin
  Id := FRepo.CreatePage('', 'Notes', 'v1');
  FRepo.DeletePage(Id, True);
  ExpectRepoError('Edit a page in the Trash', OpEdit, Id, 'v2');
end;

{ Structure }

procedure TRepoTest.TestRename;
var
  Id: string;
  OldContent: TBytes;
  OldTree: TNotebookTree;
  P: TPageEntry;
begin
  Id := FRepo.CreatePage('', 'Ideas', 'text');
  OldContent := PageOf(Id).ContentId;
  AssertTrue('Renamed', FRepo.RenamePage(Id, 'Plans'));
  AssertEquals('New title', 'Plans', TitleOf(Id));
  AssertTrue('Content untouched', BytesEqual(OldContent, PageOf(Id).ContentId));
  OldTree := FRepo.LoadTreeAt(Head.ParentHash);
  try
    OldTree.Find(Id, P);
    AssertEquals('Old title kept in history', 'Ideas', FRepo.GetTitle(P));
  finally
    OldTree.Free;
  end;
  AssertFalse('Same title: no commit', FRepo.RenamePage(Id, 'Plans'));
end;

procedure TRepoTest.TestMoveToOtherParentAndTop;
var
  A, B: string;
  Info: TCommitInfo;
begin
  A := FRepo.CreatePage('', 'A', '');
  B := FRepo.CreatePage('', 'B', '');
  FRepo.MovePage(B, A);
  AssertEquals('B under A', A, PageOf(B).ParentId);
  Info := Head;
  AssertTrue('Kind move', Info.Kind = ckMove);
  AssertEquals('From top level', '', Info.FromParent);
  AssertEquals('To A', A, Info.ToParent);
  FRepo.MovePage(B, '');
  AssertEquals('Back to the top level', '', PageOf(B).ParentId);
  AssertEquals('Order at top level', 'A,B', ChildTitles(''));
end;

procedure TRepoTest.TestMoveIntoItselfRejected;
var
  A, B, C, D: string;
begin
  A := FRepo.CreatePage('', 'A', '');
  B := FRepo.CreatePage(A, 'B', '');
  C := FRepo.CreatePage(B, 'C', '');
  D := FRepo.CreatePage('', 'D', '');
  ExpectRepoError('Into itself', OpMove, A, A);
  ExpectRepoError('Into its child', OpMove, A, B);
  ExpectRepoError('Into its grandchild', OpMove, A, C);
  FRepo.DeletePage(D, True);
  ExpectRepoError('Into a page in the Trash', OpMove, B, D);
  ExpectRepoError('Into an unknown page', OpMove, B, NewUuid);
end;

procedure TRepoTest.TestReorder;
var
  Z: string;
begin
  FRepo.CreatePage('', 'X', '');
  FRepo.CreatePage('', 'Y', '');
  Z := FRepo.CreatePage('', 'Z', '');
  AssertTrue('Moved to the front', FRepo.ReorderPage(Z, 0));
  AssertEquals('New order', 'Z,X,Y', ChildTitles(''));
  AssertTrue('Kind reorder', Head.Kind = ckReorder);
  AssertFalse('Same place: no commit', FRepo.ReorderPage(Z, 0));
  AssertTrue('To the end', FRepo.ReorderPage(Z, -1));
  AssertEquals('Back at the end', 'X,Y,Z', ChildTitles(''));
end;

{ Trash }

procedure TRepoTest.TestDeleteWithChildrenAndRestore;
var
  A, B, C: string;
  T: TNotebookTree;
begin
  A := FRepo.CreatePage('', 'A', '');
  B := FRepo.CreatePage(A, 'B', '');
  C := FRepo.CreatePage(B, 'C', '');
  FRepo.DeletePage(A, True);
  T := Tree;
  try
    AssertTrue('A marked deleted', PageOf(A).Deleted);
    AssertFalse('B not marked (decision R)', PageOf(B).Deleted);
    AssertFalse('A hidden', TRepository.IsVisible(T, A));
    AssertFalse('B hidden with it', TRepository.IsVisible(T, B));
    AssertFalse('C hidden with it', TRepository.IsVisible(T, C));
  finally
    T.Free;
  end;
  AssertTrue('Recorded with children', Head.WithChildren);

  FRepo.RestorePage(A);
  T := Tree;
  try
    AssertTrue('A back', TRepository.IsVisible(T, A));
    AssertTrue('C back with the subtree', TRepository.IsVisible(T, C));
  finally
    T.Free;
  end;
  AssertTrue('Kind restore', Head.Kind = ckRestore);
end;

procedure TRepoTest.TestDeleteKeepingChildren;
var
  P, A: string;
begin
  P := FRepo.CreatePage('', 'P', '');
  A := FRepo.CreatePage(P, 'A', '');
  FRepo.CreatePage(A, 'B', '');
  FRepo.CreatePage(A, 'C', '');
  FRepo.CreatePage(P, 'X', '');
  FRepo.DeletePage(A, False);
  AssertEquals('B and C take A''s place under P', 'B,C,X', ChildTitles(P));
  AssertFalse('Recorded without children', Head.WithChildren);
end;

procedure TRepoTest.TestRestoreWithDeletedParentGoesToTop;
var
  A, B: string;
begin
  A := FRepo.CreatePage('', 'A', '');
  B := FRepo.CreatePage(A, 'B', '');
  FRepo.DeletePage(B, True);
  FRepo.DeletePage(A, True);
  FRepo.RestorePage(B);
  AssertEquals('B restored to the top level', '', PageOf(B).ParentId);
  AssertEquals('Only B visible at the top', 'B', ChildTitles(''));
end;

procedure TRepoTest.TestDeleteTwiceOrRestoreVisibleFails;
var
  A: string;
begin
  A := FRepo.CreatePage('', 'A', '');
  ExpectRepoError('Restore a visible page', OpRestore, A, '');
  FRepo.DeletePage(A, True);
  ExpectRepoError('Delete twice', OpDelete, A, '');
end;

{ Revert }

procedure TRepoTest.TestRevertBringsOldText;
var
  Id: string;
  C1, C2: TBytes;
  OldTree: TNotebookTree;
  P: TPageEntry;
begin
  Id := FRepo.CreatePage('', 'Notes', 'v1');
  C1 := FRepo.HeadHash;
  FRepo.EditPage(Id, 'v2');
  C2 := FRepo.HeadHash;
  FRepo.EditPage(Id, 'v3');
  AssertTrue('Reverted', FRepo.RevertPage(Id, C1));
  AssertEquals('Old text back', 'v1', TextOf(Id));
  AssertEquals('A new commit, nothing rewritten', 4, FRepo.CommitCount);
  AssertTrue('Kind revert', Head.Kind = ckRevert);
  AssertTrue('Source recorded', BytesEqual(C1, Head.Source));
  OldTree := FRepo.LoadTreeAt(C2);
  try
    OldTree.Find(Id, P);
    AssertEquals('History intact', 'v2', FRepo.GetText(P));
  finally
    OldTree.Free;
  end;
end;

procedure TRepoTest.TestRevertSameTextMakesNoCommit;
var
  Id: string;
begin
  Id := FRepo.CreatePage('', 'Notes', 'v1');
  AssertFalse('Same text', FRepo.RevertPage(Id, FRepo.HeadHash));
  AssertEquals('Still one commit', 1, FRepo.CommitCount);
end;

{ Descriptions }

procedure TRepoTest.TestDescriptions;
var
  Ideas, Projects: string;
  First: TBytes;

  function Last: string;
  begin
    Result := DescribeCommit(FRepo, Head);
  end;

begin
  Ideas := FRepo.CreatePage('', 'Ideas', 'v1');
  First := FRepo.HeadHash;
  AssertEquals('create', 'Created "Ideas"', Last);
  Projects := FRepo.CreatePage('', 'Projects', '');
  FRepo.EditPage(Ideas, 'v2');
  AssertEquals('edit', 'Edited "Ideas"', Last);
  FRepo.RenamePage(Ideas, 'Plans');
  AssertEquals('rename', 'Renamed "Ideas" to "Plans"', Last);
  FRepo.MovePage(Ideas, Projects);
  AssertEquals('move', 'Moved "Plans" to "Projects"', Last);
  FRepo.MovePage(Ideas, '');
  AssertEquals('move to top', 'Moved "Plans" to the top level', Last);
  FRepo.ReorderPage(Ideas, 0);
  AssertEquals('reorder', 'Changed the position of "Plans"', Last);
  FRepo.DeletePage(Ideas, True);
  AssertEquals('delete', 'Moved "Plans" and its subpages to the Trash', Last);
  FRepo.RestorePage(Ideas);
  AssertEquals('restore', 'Restored "Plans" from the Trash', Last);
  FRepo.DeletePage(Projects, False);
  AssertEquals('delete alone', 'Moved "Projects" to the Trash', Last);
  FRepo.RevertPage(Ideas, First);
  AssertTrue('revert', Pos('Restored "Plans" to the version of ', Last) = 1);
end;

procedure TRepoTest.TestMissingTitleShowsPlaceholder;
var
  Id: string;
  Stmt: TSqliteStatement;
begin
  Id := FRepo.CreatePage('', 'Secret title', '');
  // A damaged file: the title object is gone.
  Stmt := FVault.Store.Db.Prepare('DELETE FROM objects WHERE id = ?');
  try
    Stmt.BindBlob(1, PageOf(Id).TitleId);
    Stmt.Execute;
  finally
    Stmt.Free;
  end;
  AssertEquals('Placeholder', 'Created "(title missing)"',
    DescribeCommit(FRepo, Head));
end;

{ Security and atomicity }

procedure TRepoTest.TestNothingInClearInFile;
const
  TitleMarker = 'TitleMarker4417';
  TextMarker = 'TextMarker8832';
  MessageMarker = 'MessageMarker2209';
var
  Id: string;
begin
  Id := FRepo.CreatePage('', TitleMarker, 'one ' + TextMarker);
  FRepo.EditPage(Id, 'two ' + TextMarker, MessageMarker);
  FreeAndNil(FRepo);
  FreeAndNil(FVault);
  AssertFalse('Title', FileContainsAscii(FPath, TitleMarker));
  AssertFalse('Text', FileContainsAscii(FPath, TextMarker));
  AssertFalse('Message', FileContainsAscii(FPath, MessageMarker));
  AssertFalse('Page id', FileContainsAscii(FPath, Id));
  Reopen;
end;

procedure TRepoTest.TestTamperedTreeIdRejected;
var
  C1, C2: TCommitInfo;
  ForgedHash: TBytes;
  Rec: TCommitRecord;
  Stmt: TSqliteStatement;
begin
  FRepo.CreatePage('', 'A', '');
  FRepo.CreatePage('', 'B', '');
  C1 := FRepo.ReadCommitBySeq(1);
  C2 := FRepo.ReadCommitBySeq(2);
  // An attacker points commit 2 at commit 1's tree and even recomputes
  // the (unkeyed) hash so the chain looks consistent.
  FVault.Store.GetCommitBySeq(2, Rec);
  ForgedHash := Sha256(ConcatBytes(ConcatBytes(Rec.ParentHash, C1.TreeId), Rec.Payload));
  Stmt := FVault.Store.Db.Prepare(
    'UPDATE commits SET tree_id = ?, hash = ? WHERE seq = 2');
  try
    Stmt.BindBlob(1, C1.TreeId);
    Stmt.BindBlob(2, ForgedHash);
    Stmt.Execute;
  finally
    Stmt.Free;
  end;
  FVault.Store.SetRef(HeadRef, ForgedHash);
  try
    FRepo.ReadCommitBySeq(2);
    Fail('A commit pointing at another tree must not verify');
  except
    on ERepoCorrupt do
      ; // expected
  end;
  AssertFalse('Sanity: the trees really differ', BytesEqual(C1.TreeId, C2.TreeId));
end;

procedure TRepoTest.TestRequiresUnlockedVault;
begin
  FRepo.CreatePage('', 'A', '');
  FVault.Lock;
  try
    FRepo.CreatePage('', 'B', '');
    Fail('Writing with a locked vault');
  except
    on EVaultLocked do
      ; // expected
  end;
  try
    FRepo.LoadTree.Free;
    Fail('Reading with a locked vault');
  except
    on EVaultLocked do
      ; // expected
  end;
  FVault.Unlock(AsciiBytes(Password));
  AssertEquals('Nothing written while locked', 1, FRepo.CommitCount);
end;

procedure TRepoTest.TestRejectedOperationWritesNothing;
var
  A, B: string;
  Objects: Integer;
begin
  A := FRepo.CreatePage('', 'A', '');
  B := FRepo.CreatePage(A, 'B', '');
  Objects := FVault.Store.ObjectCount;
  ExpectRepoError('Move into own child', OpMove, A, B);
  AssertEquals('No objects written', Objects, FVault.Store.ObjectCount);
end;

initialization
  RegisterTest(TRepoTest);

end.
