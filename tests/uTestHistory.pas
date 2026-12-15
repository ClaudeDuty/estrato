unit uTestHistory;

{ Tests for TRepository.Log, PageVersions, PageTextAt and ListTrash. }

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  SysUtils, fpcunit, testregistry, uCrypto, uBytes, uVault, uNotebook, uRepo,
  uTestHelpers;

type
  THistoryTest = class(TTestCase)
  private
    FPath: string;
    FVault: TVault;
    FRepo: TRepository;
    function Kinds(const Commits: TCommitInfoArray): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestLogEmpty;
    procedure TestLogNewestFirst;
    procedure TestLogFilterByPage;
    procedure TestLogFilterByKinds;
    procedure TestLogFilterByPeriod;
    procedure TestLogFilterByMessage;
    procedure TestLogPaging;
    procedure TestPageVersions;
    procedure TestPageTextAt;
    procedure TestPageTextAtMissingPage;
    procedure TestTrashList;
    procedure TestTrashRestoredDisappears;
    procedure TestTrashNestedDeletions;
  end;

implementation

const
  Password = 'history test password';

procedure THistoryTest.SetUp;
begin
  FPath := TempNotebookPath;
  FVault := TVault.CreateNotebook(FPath, AsciiBytes(Password), 'Personal', CheapKdf);
  FRepo := TRepository.Create(FVault);
end;

procedure THistoryTest.TearDown;
begin
  FRepo.Free;
  FVault.Free;
  DeleteNotebookFiles(FPath);
end;

{ "create,edit,..." for the given commits, in order. }
function THistoryTest.Kinds(const Commits: TCommitInfoArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Commits) do
  begin
    if I > 0 then
      Result := Result + ',';
    Result := Result + CommitKindName(Commits[I].Kind);
  end;
end;

procedure THistoryTest.TestLogEmpty;
begin
  AssertEquals('No commits', 0, Length(FRepo.Log(DefaultLogFilter)));
  AssertEquals('No trash', 0, Length(FRepo.ListTrash));
end;

procedure THistoryTest.TestLogNewestFirst;
var
  A: string;
  All: TCommitInfoArray;
begin
  A := FRepo.CreatePage('', 'A', 'v1');
  FRepo.EditPage(A, 'v2');
  FRepo.RenamePage(A, 'B');
  All := FRepo.Log(DefaultLogFilter);
  AssertEquals('Newest first', 'rename,edit,create', Kinds(All));
  AssertEquals('Seq of the newest', 3, All[0].Seq);
end;

procedure THistoryTest.TestLogFilterByPage;
var
  A, B: string;
  F: TLogFilter;
begin
  A := FRepo.CreatePage('', 'A', '');
  B := FRepo.CreatePage('', 'B', '');
  FRepo.EditPage(A, 'x');
  FRepo.EditPage(B, 'y');
  F := DefaultLogFilter;
  F.PageId := A;
  AssertEquals('Only A', 'edit,create', Kinds(FRepo.Log(F)));
end;

procedure THistoryTest.TestLogFilterByKinds;
var
  A: string;
  F: TLogFilter;
begin
  A := FRepo.CreatePage('', 'A', '');
  FRepo.EditPage(A, 'x');
  FRepo.RenamePage(A, 'B');
  FRepo.EditPage(A, 'y');
  F := DefaultLogFilter;
  F.Kinds := [ckEdit];
  AssertEquals('Only edits', 'edit,edit', Kinds(FRepo.Log(F)));
  F.Kinds := [ckCreate, ckRename];
  AssertEquals('Create and rename', 'rename,create', Kinds(FRepo.Log(F)));
end;

procedure THistoryTest.TestLogFilterByPeriod;
var
  F: TLogFilter;
begin
  FRepo.CreatePage('', 'A', '');
  FRepo.CreatePage('', 'B', '');
  F := DefaultLogFilter;
  F.FromUtc := '2000-01-01T00:00:00Z';
  F.ToUtc := '2999-12-31T23:59:59Z';
  AssertEquals('Inside the period', 2, Length(FRepo.Log(F)));
  F.FromUtc := '2999-01-01T00:00:00Z';
  F.ToUtc := '';
  AssertEquals('All before the period', 0, Length(FRepo.Log(F)));
  F.FromUtc := '';
  F.ToUtc := '2000-01-01T00:00:00Z';
  AssertEquals('All after the period', 0, Length(FRepo.Log(F)));
end;

procedure THistoryTest.TestLogFilterByMessage;
var
  A: string;
  F: TLogFilter;
  Found: TCommitInfoArray;
begin
  A := FRepo.CreatePage('', 'A', 'v1');
  FRepo.EditPage(A, 'v2', 'Revisão da AÇÃO principal');
  FRepo.EditPage(A, 'v3', 'Outra coisa');
  FRepo.EditPage(A, 'v4');
  F := DefaultLogFilter;
  F.MessageContains := 'ação';
  Found := FRepo.Log(F);
  AssertEquals('Case-insensitive, with accents', 1, Length(Found));
  AssertEquals('The right commit', 2, Found[0].Seq);
  F.MessageContains := 'nothing like this';
  AssertEquals('No match', 0, Length(FRepo.Log(F)));
end;

procedure THistoryTest.TestLogPaging;
var
  A: string;
  I: Integer;
  F: TLogFilter;
  Page: TCommitInfoArray;
begin
  A := FRepo.CreatePage('', 'A', 'v0');
  for I := 1 to 9 do
    FRepo.EditPage(A, 'v' + IntToStr(I));
  F := DefaultLogFilter;
  F.Limit := 4;
  Page := FRepo.Log(F);
  AssertEquals('First page size', 4, Length(Page));
  AssertEquals('First page starts at the newest', 10, Page[0].Seq);
  F.Offset := 8;
  Page := FRepo.Log(F);
  AssertEquals('Last page size', 2, Length(Page));
  AssertEquals('Last page ends at the oldest', 1, Page[1].Seq);
end;

procedure THistoryTest.TestPageVersions;
var
  A: string;
  Versions: TCommitInfoArray;
  T: TNotebookTree;
  P: TPageEntry;
begin
  A := FRepo.CreatePage('', 'A', 'first');
  FRepo.EditPage(A, 'second');
  FRepo.RenamePage(A, 'Renamed');
  FRepo.MovePage(A, '');  // same parent: no commit
  FRepo.EditPage(A, 'third');
  Versions := FRepo.PageVersions(A);
  AssertEquals('Three text versions', 'edit,edit,create', Kinds(Versions));
  T := FRepo.LoadTreeAt(Versions[1].Hash);
  try
    T.Find(A, P);
    AssertEquals('Text of the middle version', 'second', FRepo.GetText(P));
  finally
    T.Free;
  end;
end;

procedure THistoryTest.TestTrashList;
var
  A, D: string;
  Trash: TTrashEntryArray;
begin
  A := FRepo.CreatePage('', 'A', '');
  FRepo.CreatePage(A, 'B', '');
  FRepo.CreatePage(A, 'C', '');
  D := FRepo.CreatePage('', 'D', '');
  FRepo.DeletePage(A, True);
  FRepo.DeletePage(D, True);
  Trash := FRepo.ListTrash;
  AssertEquals('Two entries', 2, Length(Trash));
  AssertEquals('Most recent first', D, Trash[0].PageId);
  AssertEquals('Then A', A, Trash[1].PageId);
  AssertEquals('A took two subpages', 2, Trash[1].SubpageCount);
  AssertEquals('D alone', 0, Trash[0].SubpageCount);
  AssertTrue('Deletion time set', Trash[1].DeletedAt <> '');
  AssertEquals('Deletion commit of A', 5,
    FRepo.ReadCommit(Trash[1].DeleteCommit).Seq);
end;

procedure THistoryTest.TestTrashRestoredDisappears;
var
  A: string;
begin
  A := FRepo.CreatePage('', 'A', '');
  FRepo.DeletePage(A, True);
  AssertEquals('In the Trash', 1, Length(FRepo.ListTrash));
  FRepo.RestorePage(A);
  AssertEquals('Out of the Trash', 0, Length(FRepo.ListTrash));
end;

procedure THistoryTest.TestTrashNestedDeletions;
var
  A, B: string;
  Trash: TTrashEntryArray;
begin
  A := FRepo.CreatePage('', 'A', '');
  B := FRepo.CreatePage(A, 'B', '');
  FRepo.CreatePage(B, 'B1', '');
  FRepo.CreatePage(A, 'C', '');
  FRepo.DeletePage(B, True);   // B (with B1) first
  FRepo.DeletePage(A, True);   // then A (with C)
  Trash := FRepo.ListTrash;
  AssertEquals('Both deletions listed', 2, Length(Trash));
  AssertEquals('A first (most recent)', A, Trash[0].PageId);
  AssertEquals('A counts only C', 1, Trash[0].SubpageCount);
  AssertEquals('B keeps its own entry', B, Trash[1].PageId);
  AssertEquals('B counts B1', 1, Trash[1].SubpageCount);
end;

procedure THistoryTest.TestPageTextAt;
var
  A: string;
  Versions: TCommitInfoArray;
begin
  A := FRepo.CreatePage('', 'A', 'first');
  FRepo.EditPage(A, 'second');
  FRepo.RenamePage(A, 'A renamed');
  FRepo.EditPage(A, 'third, com acentuação');
  Versions := FRepo.PageVersions(A);
  AssertEquals('Three text versions', 3, Length(Versions));
  AssertEquals('Newest', 'third, com acentuação', FRepo.PageTextAt(A, Versions[0].Hash));
  AssertEquals('Middle', 'second', FRepo.PageTextAt(A, Versions[1].Hash));
  AssertEquals('Oldest', 'first', FRepo.PageTextAt(A, Versions[2].Hash));
  // Any commit works, not only the ones that changed the text.
  AssertEquals('At HEAD', 'third, com acentuação', FRepo.PageTextAt(A, FRepo.HeadHash));
  // A page in the Trash keeps its history.
  FRepo.DeletePage(A, True);
  AssertEquals('After deleting', 'second', FRepo.PageTextAt(A, Versions[1].Hash));
end;

procedure THistoryTest.TestPageTextAtMissingPage;
var
  A, B: string;
  FirstCommit: TBytes;
begin
  A := FRepo.CreatePage('', 'A', 'a');
  FirstCommit := FRepo.HeadHash;
  B := FRepo.CreatePage('', 'B', 'b');
  AssertEquals('A exists', 'a', FRepo.PageTextAt(A, FirstCommit));
  try
    FRepo.PageTextAt(B, FirstCommit);
    Fail('B did not exist yet');
  except
    on ERepoError do
      ; // expected
  end;
end;

initialization
  RegisterTest(THistoryTest);

end.
