unit uTestVerify;

{ Tests for uVerify (RF53): a healthy notebook passes, and each kind of
  damage is reported. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpcunit, testregistry, uCrypto, uBytes, uSqlite, uStore, uVault,
  uObjects, uNotebook, uRepo, uDrafts, uVerify, uTestHelpers;

type
  TVerifyTest = class(TTestCase)
  private
    FPath: string;
    FVault: TVault;
    FRepo: TRepository;
    procedure BuildSample;
    procedure ExecBlob(const Sql: string; const A, B: TBytes);
    function HasIssue(const Report: TVerifyReport; Kind: TVerifyIssueKind): Boolean;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestEmptyNotebookOk;
    procedure TestHealthyNotebookOk;
    procedure TestTamperedPayloadDetected;
    procedure TestDeletedObjectDetected;
    procedure TestBrokenChainDetected;
    procedure TestHeadMismatchDetected;
    procedure TestCorruptDraftDetected;
    procedure TestOrphansCounted;
    procedure TestMigratedFixtureOk;
  end;

implementation

const
  Password = 'verify test password';

procedure TVerifyTest.SetUp;
begin
  FPath := TempNotebookPath;
  FVault := TVault.CreateNotebook(FPath, AsciiBytes(Password), 'Personal', CheapKdf);
  FRepo := TRepository.Create(FVault);
end;

procedure TVerifyTest.TearDown;
begin
  FRepo.Free;
  FVault.Free;
  DeleteNotebookFiles(FPath);
end;

procedure TVerifyTest.BuildSample;
var
  A, B: string;
  Drafts: TDrafts;
begin
  A := FRepo.CreatePage('', 'A', 'text of A');
  B := FRepo.CreatePage(A, 'B', 'text of B');
  FRepo.EditPage(A, 'new text of A', 'a message');
  FRepo.RenamePage(B, 'B renamed');
  FRepo.DeletePage(B, True);
  FRepo.RestorePage(B);
  Drafts := TDrafts.Create(FVault, FRepo);
  try
    Drafts.Save(A, 'draft of A');
  finally
    Drafts.Free;
  end;
end;

procedure TVerifyTest.ExecBlob(const Sql: string; const A, B: TBytes);
var
  Stmt: TSqliteStatement;
begin
  Stmt := FVault.Store.Db.Prepare(Sql);
  try
    if A <> nil then
      Stmt.BindBlob(1, A);
    if B <> nil then
      Stmt.BindBlob(2, B);
    Stmt.Execute;
  finally
    Stmt.Free;
  end;
end;

function TVerifyTest.HasIssue(const Report: TVerifyReport; Kind: TVerifyIssueKind): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Report.Issues) do
    if Report.Issues[I].Kind = Kind then
      Exit(True);
  Result := False;
end;

procedure TVerifyTest.TestEmptyNotebookOk;
var
  R: TVerifyReport;
begin
  R := VerifyNotebook(FVault);
  AssertTrue('Empty notebook is fine', VerifyOk(R));
  AssertEquals('No commits', 0, R.Commits);
  AssertEquals('One slot checked', 1, R.Slots);
end;

procedure TVerifyTest.TestHealthyNotebookOk;
var
  R: TVerifyReport;
begin
  BuildSample;
  R := VerifyNotebook(FVault);
  AssertTrue('Healthy notebook passes', VerifyOk(R));
  AssertEquals('All commits checked', FRepo.CommitCount, R.Commits);
  AssertEquals('Every object referenced', 0, R.Orphans);
  AssertEquals('Every object checked', FVault.Store.ObjectCount, R.Objects);
  AssertEquals('Draft checked', 1, R.Drafts);
end;

procedure TVerifyTest.TestTamperedPayloadDetected;
var
  Rec: TCommitRecord;
  R: TVerifyReport;
begin
  BuildSample;
  FVault.Store.GetCommitBySeq(3, Rec);
  Rec.Payload[NonceSize + 2] := Rec.Payload[NonceSize + 2] xor 1;
  ExecBlob('UPDATE commits SET payload = ? WHERE hash = ?', Rec.Payload, Rec.Hash);
  R := VerifyNotebook(FVault);
  AssertFalse('Not ok', VerifyOk(R));
  AssertTrue('Corrupt commit reported', HasIssue(R, viCorruptCommit));
end;

procedure TVerifyTest.TestDeletedObjectDetected;
var
  T: TNotebookTree;
  ContentId: TBytes;
  R: TVerifyReport;
begin
  BuildSample;
  T := FRepo.LoadTree;
  try
    ContentId := T[0].ContentId;
  finally
    T.Free;
  end;
  ExecBlob('DELETE FROM objects WHERE id = ?', ContentId, nil);
  R := VerifyNotebook(FVault);
  AssertTrue('Missing object reported', HasIssue(R, viMissingObject));
end;

procedure TVerifyTest.TestBrokenChainDetected;
var
  Rec: TCommitRecord;
  R: TVerifyReport;
begin
  BuildSample;
  FVault.Store.GetCommitBySeq(4, Rec);
  ExecBlob('UPDATE commits SET parent_hash = ? WHERE hash = ?', RandomBytes(32), Rec.Hash);
  R := VerifyNotebook(FVault);
  AssertTrue('Broken chain reported', HasIssue(R, viBrokenChain));
end;

procedure TVerifyTest.TestHeadMismatchDetected;
var
  Rec: TCommitRecord;
  R: TVerifyReport;
begin
  BuildSample;
  FVault.Store.GetCommitBySeq(2, Rec);
  FVault.Store.SetRef(HeadRef, Rec.Hash);  // HEAD rolled back
  R := VerifyNotebook(FVault);
  AssertTrue('HEAD mismatch reported', HasIssue(R, viHeadMismatch));
end;

procedure TVerifyTest.TestCorruptDraftDetected;
var
  Ids: TStringArray;
  Payload: TBytes;
  Stmt: TSqliteStatement;
  R: TVerifyReport;
begin
  BuildSample;
  Ids := FVault.Store.DraftPageIds;
  FVault.Store.GetDraft(Ids[0], Payload);
  Payload[High(Payload)] := Payload[High(Payload)] xor 1;
  Stmt := FVault.Store.Db.Prepare('UPDATE drafts SET payload = ? WHERE page_id = ?');
  try
    Stmt.BindBlob(1, Payload);
    Stmt.BindText(2, Ids[0]);
    Stmt.Execute;
  finally
    Stmt.Free;
  end;
  R := VerifyNotebook(FVault);
  AssertTrue('Corrupt draft reported', HasIssue(R, viCorruptDraft));
end;

procedure TVerifyTest.TestOrphansCounted;
var
  Objects: TObjectStore;
  R: TVerifyReport;
begin
  BuildSample;
  Objects := TObjectStore.Create(FVault);
  try
    Objects.Put(okContent, StringToUtf8('referenced by nothing'));
  finally
    Objects.Free;
  end;
  R := VerifyNotebook(FVault);
  AssertEquals('One orphan', 1, R.Orphans);
  AssertTrue('An orphan is not an error', VerifyOk(R));
end;

procedure TVerifyTest.TestMigratedFixtureOk;
var
  Copy1: string;
  Vault: TVault;
  R: TVerifyReport;
begin
  Copy1 := TempNotebookPath;
  try
    CopyFileBytes(FixturesDir + 'v1-basic.estrato', Copy1);
    Vault := TVault.OpenNotebook(Copy1, AsciiBytes('fixture-password-v1'));
    try
      R := VerifyNotebook(Vault);
      AssertTrue('Migrated v1 fixture verifies', VerifyOk(R));
      AssertEquals('Three slot labels checked', 3, R.Slots);
    finally
      Vault.Free;
    end;
  finally
    DeleteNotebookFiles(Copy1);
  end;
end;

initialization
  RegisterTest(TVerifyTest);

end.
