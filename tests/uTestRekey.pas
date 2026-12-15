unit uTestRekey;

{ Tests for uRekey (RF07, decision L): the whole notebook survives a new
  master key, with new ids and hashes, in one transaction. }

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  SysUtils, fpcunit, testregistry, uCrypto, uBytes, uStore, uVault, uNotebook,
  uRepo, uDrafts, uActivityLog, uSession, uVerify, uRekey, uTestHelpers;

type
  TRekeyTest = class(TTestCase)
  private
    FPath: string;
    FSession: TSession;
    FPageA, FPageB: string;
    FFirstCommit: TBytes;
    procedure BuildSample;
    procedure Reopen(const Secret: string);
    function KeepOnly(SlotId: Integer; const Secret: string): TSlotPasswordArray;
    function Snapshot: string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestContentSurvives;
    procedure TestIdsAndHashesChange;
    procedure TestRevertSourceRemapped;
    procedure TestDraftSurvivesAndIsNotStale;
    procedure TestActivityLogSurvives;
    procedure TestDroppedSlotNoLongerOpens;
    procedure TestWrongPasswordChangesNothing;
    procedure TestEmptyNotebook;
    procedure TestVerifyOkAfterRekey;
  end;

implementation

const
  Password = 'rekey test password';
  Second = 'second password';

procedure TRekeyTest.SetUp;
begin
  FPath := TempNotebookPath;
  FSession := TSession.CreateNew(FPath, AsciiBytes(Password), 'Personal', CheapKdf);
end;

procedure TRekeyTest.TearDown;
begin
  FSession.Free;
  DeleteNotebookFiles(FPath);
end;

procedure TRekeyTest.Reopen(const Secret: string);
begin
  FreeAndNil(FSession);
  FSession := TSession.Open(FPath, AsciiBytes(Secret));
end;

function TRekeyTest.KeepOnly(SlotId: Integer; const Secret: string): TSlotPasswordArray;
begin
  Result := nil;
  SetLength(Result, 1);
  Result[0].SlotId := SlotId;
  Result[0].Password := AsciiBytes(Secret);
end;

procedure TRekeyTest.BuildSample;
var
  Repo: TRepository;
begin
  Repo := FSession.Repo;
  FPageA := Repo.CreatePage('', 'Ação', 'v1');
  FFirstCommit := Repo.HeadHash;
  FPageB := Repo.CreatePage(FPageA, 'B', 'b1');
  Repo.EditPage(FPageA, 'v2', 'mensagem com acento: ção');
  Repo.RenamePage(FPageB, 'B2');
  Repo.DeletePage(FPageB, True);
  Repo.RestorePage(FPageB);
  Repo.RevertPage(FPageA, FFirstCommit);
  FSession.AddSlot(AsciiBytes(Password), AsciiBytes(Second), 'Second', CheapKdf);
end;

{ Everything a user can see, as one string. }
function TRekeyTest.Snapshot: string;
var
  Repo: TRepository;
  Tree: TNotebookTree;
  Log: TCommitInfoArray;
  I: Integer;
begin
  Repo := FSession.Repo;
  Result := '';
  Tree := Repo.LoadTree;
  try
    for I := 0 to Tree.Count - 1 do
      Result := Result + Tree[I].Id + '|' + Tree[I].ParentId + '|' +
        Repo.GetTitle(Tree[I]) + '|' + Repo.GetText(Tree[I]) + '|' +
        BoolToStr(Tree[I].Deleted, True) + '|' + Tree[I].ModifiedAt + ';';
  finally
    Tree.Free;
  end;
  Log := Repo.Log(DefaultLogFilter);
  for I := 0 to High(Log) do
    Result := Result + IntToStr(Log[I].Seq) + ':' + CommitKindName(Log[I].Kind) +
      ':' + Log[I].PageId + ':' + Log[I].Time + ':' + Repo.GetMessage(Log[I]) + ';';
end;

procedure TRekeyTest.TestContentSurvives;
var
  Before: string;
begin
  BuildSample;
  Before := Snapshot;
  FSession.Rekey(KeepOnly(1, Password), CheapKdf);
  AssertEquals('Same content right after the rekey', Before, Snapshot);
  Reopen(Password);
  AssertEquals('Same content after reopening', Before, Snapshot);
end;

procedure TRekeyTest.TestIdsAndHashesChange;
var
  OldHead, OldContent: TBytes;
  T: TNotebookTree;
  P: TPageEntry;
  Rec: TCommitRecord;
begin
  BuildSample;
  OldHead := FSession.Repo.HeadHash;
  T := FSession.Repo.LoadTree;
  try
    T.Find(FPageA, P);
    OldContent := P.ContentId;
  finally
    T.Free;
  end;
  FSession.Rekey(KeepOnly(1, Password), CheapKdf);
  AssertFalse('New HEAD hash', BytesEqual(OldHead, FSession.Repo.HeadHash));
  T := FSession.Repo.LoadTree;
  try
    T.Find(FPageA, P);
    AssertFalse('New content id', BytesEqual(OldContent, P.ContentId));
  finally
    T.Free;
  end;
  AssertFalse('Old HEAD gone', FSession.Vault.Store.GetCommitByHash(OldHead, Rec));
end;

procedure TRekeyTest.TestRevertSourceRemapped;
var
  Info, Source: TCommitInfo;
begin
  BuildSample;
  FSession.Rekey(KeepOnly(1, Password), CheapKdf);
  Info := FSession.Repo.Log(DefaultLogFilter)[0];  // the revert is the newest commit
  AssertTrue('Newest commit is the revert', Info.Kind = ckRevert);
  Source := FSession.Repo.ReadCommit(Info.Source);
  AssertEquals('Source is still the first commit', 1, Source.Seq);
end;

procedure TRekeyTest.TestDraftSurvivesAndIsNotStale;
var
  D: TDraft;
begin
  BuildSample;
  FSession.Drafts.Save(FPageA, 'rascunho em andamento');
  FSession.Rekey(KeepOnly(1, Password), CheapKdf);
  Reopen(Password);
  AssertTrue('Draft still there', FSession.Drafts.Load(FPageA, D));
  AssertEquals('Draft text', 'rascunho em andamento', D.Text);
  AssertFalse('Base commit remapped: not stale', FSession.Drafts.IsStale(D));
end;

procedure TRekeyTest.TestActivityLogSurvives;
var
  Before, After: TActivityRecordArray;
begin
  BuildSample;
  Before := FSession.Log.Query(DefaultActivityFilter);
  FSession.Rekey(KeepOnly(1, Password), CheapKdf);
  After := FSession.Log.Query(DefaultActivityFilter);
  AssertEquals('One more record (the rekey)', Length(Before) + 1, Length(After));
  AssertTrue('Rekey recorded', After[0].Event = aeRekey);
  AssertEquals('Oldest record intact', Before[High(Before)].Time, After[High(After)].Time);
end;

procedure TRekeyTest.TestDroppedSlotNoLongerOpens;
begin
  BuildSample;
  FSession.Rekey(KeepOnly(1, Password), CheapKdf);
  FreeAndNil(FSession);
  try
    TSession.Open(FPath, AsciiBytes(Second)).Free;
    Fail('The dropped password must not open the notebook');
  except
    on EVaultWrongPassword do
      ; // expected
  end;
  FSession := TSession.Open(FPath, AsciiBytes(Password));
end;

procedure TRekeyTest.TestWrongPasswordChangesNothing;
var
  Keep: TSlotPasswordArray;
  Before: string;
  OldHead: TBytes;
begin
  BuildSample;
  Before := Snapshot;
  OldHead := FSession.Repo.HeadHash;
  Keep := nil;
  SetLength(Keep, 2);
  Keep[0].SlotId := 1;
  Keep[0].Password := AsciiBytes(Password);
  Keep[1].SlotId := 2;
  Keep[1].Password := AsciiBytes('not the second password');
  try
    FSession.Rekey(Keep, CheapKdf);
    Fail('A wrong password must abort the rekey');
  except
    on EVaultWrongPassword do
      ; // expected
  end;
  AssertTrue('HEAD unchanged', BytesEqual(OldHead, FSession.Repo.HeadHash));
  AssertEquals('Content unchanged', Before, Snapshot);
  Reopen(Second);
end;

procedure TRekeyTest.TestEmptyNotebook;
begin
  FSession.Rekey(KeepOnly(1, Password), CheapKdf);
  Reopen(Password);
  AssertEquals('Still empty', 0, FSession.Repo.CommitCount);
end;

procedure TRekeyTest.TestVerifyOkAfterRekey;
var
  R: TVerifyReport;
begin
  BuildSample;
  FSession.Drafts.Save(FPageB, 'draft');
  FSession.Rekey(KeepOnly(1, Password), CheapKdf);
  R := FSession.Verify;
  AssertTrue('Integrity check passes', VerifyOk(R));
  AssertEquals('No orphans', 0, R.Orphans);
end;

initialization
  RegisterTest(TRekeyTest);

end.
