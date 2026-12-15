unit uTestDrafts;

{ Tests for uDrafts (RF26). }

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  SysUtils, fpcunit, testregistry, uCrypto, uBytes, uVault, uNotebook, uRepo,
  uDrafts, uTestHelpers;

type
  TDraftsTest = class(TTestCase)
  private
    FPath: string;
    FVault: TVault;
    FRepo: TRepository;
    FDrafts: TDrafts;
    procedure Reopen;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestSaveAndLoad;
    procedure TestOverwriteKeepsBase;
    procedure TestDiscard;
    procedure TestList;
    procedure TestCommitClearsDraft;
    procedure TestSurvivesReopenAndLock;
    procedure TestStaleDraft;
    procedure TestCommitAll;
    procedure TestRejectsPageInTrash;
    procedure TestNotInClearInFile;
  end;

implementation

const
  Password = 'drafts test password';

procedure TDraftsTest.SetUp;
begin
  FPath := TempNotebookPath;
  FVault := TVault.CreateNotebook(FPath, AsciiBytes(Password), 'Personal', CheapKdf);
  FRepo := TRepository.Create(FVault);
  FDrafts := TDrafts.Create(FVault, FRepo);
end;

procedure TDraftsTest.TearDown;
begin
  FDrafts.Free;
  FRepo.Free;
  FVault.Free;
  DeleteNotebookFiles(FPath);
end;

procedure TDraftsTest.Reopen;
begin
  FreeAndNil(FDrafts);
  FreeAndNil(FRepo);
  FreeAndNil(FVault);
  FVault := TVault.OpenNotebook(FPath, AsciiBytes(Password));
  FRepo := TRepository.Create(FVault);
  FDrafts := TDrafts.Create(FVault, FRepo);
end;

procedure TDraftsTest.TestSaveAndLoad;
var
  A: string;
  D: TDraft;
begin
  A := FRepo.CreatePage('', 'A', 'committed');
  AssertFalse('No draft yet', FDrafts.Load(A, D));
  FDrafts.Save(A, 'typing… ação' + LineEnding + '"quotes" \ backslash');
  AssertTrue('Draft found', FDrafts.Load(A, D));
  AssertEquals('Text', 'typing… ação' + LineEnding + '"quotes" \ backslash', D.Text);
  AssertEquals('Page', A, D.PageId);
  AssertTrue('Base is HEAD', BytesEqual(FRepo.HeadHash, D.BaseCommit));
  AssertTrue('Saved time', D.SavedAt <> '');
  AssertEquals('Not a commit', 1, FRepo.CommitCount);
end;

procedure TDraftsTest.TestOverwriteKeepsBase;
var
  A, B: string;
  Base: TBytes;
  D: TDraft;
begin
  A := FRepo.CreatePage('', 'A', '');
  FDrafts.Save(A, 'one');
  Base := FRepo.HeadHash;
  B := FRepo.CreatePage('', 'B', '');  // HEAD moves on
  FDrafts.Save(A, 'two');
  FDrafts.Load(A, D);
  AssertEquals('Latest text', 'two', D.Text);
  AssertTrue('Base from when editing began', BytesEqual(Base, D.BaseCommit));
  AssertEquals('Still one draft', 1, Length(FDrafts.List));
  AssertTrue('Sanity', B <> '');
end;

procedure TDraftsTest.TestDiscard;
var
  A: string;
  D: TDraft;
  T: TNotebookTree;
begin
  A := FRepo.CreatePage('', 'A', 'kept');
  FDrafts.Save(A, 'thrown away');
  FDrafts.Discard(A);
  AssertFalse('Gone', FDrafts.Load(A, D));
  T := FRepo.LoadTree;
  try
    AssertEquals('Page text unchanged', 'kept', FRepo.GetText(T[0]));
  finally
    T.Free;
  end;
end;

procedure TDraftsTest.TestList;
var
  A, B: string;
  All: TDraftArray;
  Ids: TStringArray;
begin
  A := FRepo.CreatePage('', 'A', '');
  B := FRepo.CreatePage('', 'B', '');
  FRepo.CreatePage('', 'C', '');
  FDrafts.Save(A, 'a');
  FDrafts.Save(B, 'b');
  All := FDrafts.List;
  AssertEquals('Two drafts', 2, Length(All));
  AssertTrue('Both pages',
    ((All[0].PageId = A) and (All[1].PageId = B)) or
    ((All[0].PageId = B) and (All[1].PageId = A)));
  Ids := FDrafts.PageIds;
  AssertEquals('Two ids', 2, Length(Ids));
  AssertEquals('Same order as the list', All[0].PageId, Ids[0]);
  AssertEquals('Same order as the list (2)', All[1].PageId, Ids[1]);
  FDrafts.Discard(A);
  Ids := FDrafts.PageIds;
  AssertEquals('One id after discarding', 1, Length(Ids));
  AssertEquals('The other page', B, Ids[0]);
end;

procedure TDraftsTest.TestCommitClearsDraft;
var
  A: string;
  D: TDraft;
begin
  A := FRepo.CreatePage('', 'A', 'v1');
  FDrafts.Save(A, 'v2');
  FRepo.EditPage(A, 'v2', 'from the draft');
  AssertFalse('Draft removed by the commit', FDrafts.Load(A, D));
end;

procedure TDraftsTest.TestSurvivesReopenAndLock;
var
  A: string;
  D: TDraft;
begin
  A := FRepo.CreatePage('', 'A', 'v1');
  FDrafts.Save(A, 'unsaved work');
  FVault.Lock;
  FVault.Unlock(AsciiBytes(Password));
  AssertTrue('After lock/unlock', FDrafts.Load(A, D));
  Reopen;
  AssertTrue('After reopening', FDrafts.Load(A, D));
  AssertEquals('Text kept', 'unsaved work', D.Text);
end;

procedure TDraftsTest.TestStaleDraft;
var
  A: string;
  First: TBytes;
  D: TDraft;
begin
  A := FRepo.CreatePage('', 'A', 'v1');
  First := FRepo.HeadHash;
  FRepo.EditPage(A, 'v2');
  FDrafts.Save(A, 'editing on top of v2');
  FDrafts.Load(A, D);
  AssertFalse('Fresh draft', FDrafts.IsStale(D));
  FRepo.RevertPage(A, First);  // the text changes under the draft
  FDrafts.Load(A, D);
  AssertTrue('Stale after the text changed', FDrafts.IsStale(D));
end;

procedure TDraftsTest.TestCommitAll;
var
  A, B, C: string;
begin
  A := FRepo.CreatePage('', 'A', 'a1');
  B := FRepo.CreatePage('', 'B', 'b1');
  C := FRepo.CreatePage('', 'C', 'c1');
  FDrafts.Save(A, 'a2');
  FDrafts.Save(B, 'b1');   // unchanged text
  FDrafts.Save(C, 'c2');
  AssertEquals('Two real changes', 2, FDrafts.CommitAll('Commit all drafts'));
  AssertEquals('No drafts left', 0, Length(FDrafts.List));
  AssertEquals('3 creates + 2 edits', 5, FRepo.CommitCount);
end;

procedure TDraftsTest.TestRejectsPageInTrash;
var
  A: string;
begin
  A := FRepo.CreatePage('', 'A', '');
  FRepo.DeletePage(A, True);
  try
    FDrafts.Save(A, 'text');
    Fail('A page in the Trash cannot get a draft');
  except
    on EDraftError do
      ; // expected
  end;
end;

procedure TDraftsTest.TestNotInClearInFile;
const
  Marker = 'DraftMarker5531';
var
  A: string;
begin
  A := FRepo.CreatePage('', 'A', '');
  FDrafts.Save(A, 'work in progress ' + Marker);
  FreeAndNil(FDrafts);
  FreeAndNil(FRepo);
  FreeAndNil(FVault);
  AssertFalse('Draft text not readable in the file', FileContainsAscii(FPath, Marker));
  Reopen;
end;

initialization
  RegisterTest(TDraftsTest);

end.
