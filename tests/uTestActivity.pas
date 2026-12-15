unit uTestActivity;

{ Tests for uActivityLog (RF70-RF75) and the recording done by uSession. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpcunit, testregistry, uCrypto, uStore, uVault, uRepo,
  uActivityLog, uSession, uVerify, uNotebook, uDrafts, uTestHelpers;

type
  TActivityTest = class(TTestCase)
  private
    FPath: string;
    FSession: TSession;
    procedure Reopen;
    function Events(const Recs: TActivityRecordArray): string;
    function All: TActivityRecordArray;
    function PageText(const PageId: string): string;
    function HasDraft(const PageId: string): Boolean;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestRecordFields;
    procedure TestFilters;
    procedure TestOpenAndPreviousOpen;
    procedure TestFailedAttemptsRecorded;
    procedure TestCommitRecordedWithTheCommit;
    procedure TestLockAndUnlockRecorded;
    procedure TestEditBeginEnd;
    procedure TestPasswordOperationsRecorded;
    procedure TestChangePasswordRecordsItsSlot;
    procedure TestVerifyRecorded;
    procedure TestNoTitlesOrTextInLog;
    procedure TestMigrationRecorded;
    // leaving the edit mode (phase 3.3)
    procedure TestCommitEdit;
    procedure TestCommitEditUnchanged;
    procedure TestKeepDraft;
    procedure TestDiscardEdit;
  end;

implementation

const
  Password = 'activity test password';

procedure TActivityTest.SetUp;
begin
  FPath := TempNotebookPath;
  FSession := TSession.CreateNew(FPath, AsciiBytes(Password), 'Personal', CheapKdf);
end;

procedure TActivityTest.TearDown;
begin
  FSession.Free;
  DeleteNotebookFiles(FPath);
end;

procedure TActivityTest.Reopen;
begin
  FreeAndNil(FSession);
  FSession := TSession.Open(FPath, AsciiBytes(Password));
end;

function TActivityTest.Events(const Recs: TActivityRecordArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Recs) do
  begin
    if I > 0 then
      Result := Result + ',';
    Result := Result + ActivityEventName(Recs[I].Event);
  end;
end;

function TActivityTest.All: TActivityRecordArray;
begin
  Result := FSession.Log.Query(DefaultActivityFilter);
end;

function TActivityTest.PageText(const PageId: string): string;
var
  Tree: TNotebookTree;
  Page: TPageEntry;
begin
  Tree := FSession.Repo.LoadTree;
  try
    AssertTrue('Page in the tree', Tree.Find(PageId, Page));
    Result := FSession.Repo.GetText(Page);
  finally
    Tree.Free;
  end;
end;

function TActivityTest.HasDraft(const PageId: string): Boolean;
var
  D: TDraft;
begin
  Result := FSession.Drafts.Load(PageId, D);
end;

procedure TActivityTest.TestRecordFields;
var
  Seq: Int64;
  Recs: TActivityRecordArray;
begin
  Seq := FSession.Log.Add(aeExport, 'aaaaaaaa-1111-4111-8111-111111111111',
    'plain text folder', 42, '2026-12-02T10:00:00Z');
  Recs := All;
  AssertEquals('Newest first', Seq, Recs[0].Seq);
  AssertTrue('Event', Recs[0].Event = aeExport);
  AssertEquals('Page', 'aaaaaaaa-1111-4111-8111-111111111111', Recs[0].PageId);
  AssertEquals('Detail', 'plain text folder', Recs[0].Detail);
  AssertEquals('Number', 42, Recs[0].Number);
  AssertEquals('At', '2026-12-02T10:00:00Z', Recs[0].At);
  AssertEquals('Host (RF71)', ComputerName, Recs[0].Host);
  AssertEquals('UTC time', 20, Length(Recs[0].Time));
end;

procedure TActivityTest.TestFilters;
var
  A: string;
  F: TActivityFilter;
begin
  A := FSession.Repo.CreatePage('', 'A', '');
  FSession.BeginEdit(A);
  FSession.EndEdit(A, 'discarded');
  F := DefaultActivityFilter;
  F.Events := [aeEditBegin, aeEditEnd];
  AssertEquals('By event', 'edit_end,edit_begin', Events(FSession.Log.Query(F)));
  F := DefaultActivityFilter;
  F.PageId := A;
  AssertEquals('By page', 'edit_end,edit_begin,commit', Events(FSession.Log.Query(F)));
  F := DefaultActivityFilter;
  F.FromUtc := '2999-01-01T00:00:00Z';
  AssertEquals('By period', 0, Length(FSession.Log.Query(F)));
  F := DefaultActivityFilter;
  F.Limit := 2;
  AssertEquals('Limit', 2, Length(FSession.Log.Query(F)));
end;

procedure TActivityTest.TestOpenAndPreviousOpen;
var
  Prev: TActivityRecord;
begin
  AssertFalse('No previous open on the first one', FSession.PreviousOpen(Prev));
  Reopen;
  AssertTrue('Previous open exists', FSession.PreviousOpen(Prev));
  AssertEquals('It is the first open', 1, Prev.Seq);
  AssertEquals('Its computer', ComputerName, Prev.Host);
  AssertEquals('Two opens recorded', 'open,open', Events(All));
end;

procedure TActivityTest.TestFailedAttemptsRecorded;
var
  Recs: TActivityRecordArray;
  I: Integer;
begin
  FreeAndNil(FSession);
  for I := 1 to 2 do
    try
      TSession.Open(FPath, AsciiBytes('wrong')).Free;
      Fail('Wrong password');
    except
      on EVaultWrongPassword do
        ; // expected
    end;
  FSession := TSession.Open(FPath, AsciiBytes(Password));
  Recs := All;
  AssertEquals('Open, then the attempts (RF73)', 'open,failed_attempts,open', Events(Recs));
  AssertEquals('Two wrong passwords', 2, Recs[1].Number);
  AssertTrue('Time of the last one', Recs[1].At <> '');
end;

procedure TActivityTest.TestCommitRecordedWithTheCommit;
var
  A: string;
  Recs: TActivityRecordArray;
begin
  A := FSession.Repo.CreatePage('', 'A', 'v1');
  FSession.Repo.EditPage(A, 'v2');
  Recs := All;
  AssertEquals('Commits recorded', 'commit,commit,open', Events(Recs));
  AssertEquals('Kind', 'edit', Recs[0].Detail);
  AssertEquals('Commit seq', 2, Recs[0].Number);
  AssertEquals('Page', A, Recs[0].PageId);
end;

procedure TActivityTest.TestLockAndUnlockRecorded;
var
  Recs: TActivityRecordArray;
begin
  FSession.Lock(False);
  FSession.Unlock(AsciiBytes(Password));
  FSession.Lock(True);
  FSession.Unlock(AsciiBytes(Password));
  Recs := All;
  AssertEquals('Sequence', 'unlock,lock,unlock,lock,open', Events(Recs));
  AssertEquals('Auto lock', 'auto', Recs[1].Detail);
  AssertEquals('Manual lock', 'manual', Recs[3].Detail);
end;

procedure TActivityTest.TestEditBeginEnd;
var
  A: string;
  Recs: TActivityRecordArray;
begin
  A := FSession.Repo.CreatePage('', 'A', '');
  FSession.BeginEdit(A);
  FSession.Repo.EditPage(A, 'new');
  FSession.EndEdit(A, 'committed');
  Recs := All;
  AssertEquals('Edit session', 'edit_end,commit,edit_begin,commit,open', Events(Recs));
  AssertEquals('Outcome', 'committed', Recs[0].Detail);
end;

procedure TActivityTest.TestPasswordOperationsRecorded;
var
  Key: TBytes;
  Recs: TActivityRecordArray;
begin
  FSession.AddSlot(AsciiBytes(Password), AsciiBytes('second'), 'Second', CheapKdf);
  FSession.ChangePassword(AsciiBytes(Password), AsciiBytes('new password'), CheapKdf);
  FSession.AddRecoveryKey(AsciiBytes('new password'), CheapKdf, Key);
  Wipe(Key);
  FSession.RemoveSlot(2, AsciiBytes('new password'));
  Recs := All;
  AssertEquals('Sequence',
    'password_removed,recovery_key_added,password_changed,password_added,open',
    Events(Recs));
  AssertEquals('Slot added', 2, Recs[3].Number);
  AssertEquals('Recovery slot', 3, Recs[1].Number);
end;

procedure TActivityTest.TestChangePasswordRecordsItsSlot;
var
  Recs: TActivityRecordArray;
begin
  // Opened with slot 1; the password of slot 2 changes.
  FSession.AddSlot(AsciiBytes(Password), AsciiBytes('second'), 'Second', CheapKdf);
  AssertEquals('Slot 2 changed', 2,
    FSession.ChangePassword(AsciiBytes('second'), AsciiBytes('third'), CheapKdf));
  AssertEquals('Slot in use', 1, FSession.Vault.CurrentSlotId);
  Recs := All;
  AssertTrue('Recorded', Recs[0].Event = aePasswordChanged);
  AssertEquals('The slot that changed', 2, Recs[0].Number);
end;

procedure TActivityTest.TestVerifyRecorded;
var
  Recs: TActivityRecordArray;
begin
  AssertTrue('Healthy', VerifyOk(FSession.Verify));
  Recs := All;
  AssertTrue('Verify recorded', Recs[0].Event = aeVerify);
  AssertEquals('No issues', 0, Recs[0].Number);
end;

procedure TActivityTest.TestNoTitlesOrTextInLog;
const
  Marker = 'LogMarker7781';
var
  A: string;
  Recs: TActivityRecordArray;
  I: Integer;
begin
  A := FSession.Repo.CreatePage('', Marker, Marker);
  FSession.Repo.RenamePage(A, Marker + ' 2');
  Recs := All;
  for I := 0 to High(Recs) do
    AssertEquals('No title in a record (RF72)', 0,
      Pos(Marker, Recs[I].Detail + Recs[I].PageId + Recs[I].At));
  FreeAndNil(FSession);
  AssertFalse('Log records not readable in the file', FileContainsAscii(FPath, '"host"'));
  AssertFalse('Title not readable in the file', FileContainsAscii(FPath, Marker));
  Reopen;
end;

procedure TActivityTest.TestMigrationRecorded;
var
  Copy1: string;
  Session: TSession;
  Recs: TActivityRecordArray;
begin
  Copy1 := TempNotebookPath;
  try
    CopyFileBytes(FixturesDir + 'v1-basic.estrato', Copy1);
    Session := TSession.Open(Copy1, AsciiBytes('fixture-password-v1'));
    try
      Recs := Session.Log.Query(DefaultActivityFilter);
      AssertEquals('Migration, then open', 'open,migrate', Events(Recs));
      AssertEquals('New format version', StoreFormatVersion, Recs[1].Number);
    finally
      Session.Free;
    end;
  finally
    DeleteNotebookFiles(Copy1);
  end;
end;

procedure TActivityTest.TestCommitEdit;
var
  A: string;
  Recs: TActivityRecordArray;
  Count: Integer;
begin
  A := FSession.Repo.CreatePage('', 'A', 'v1');
  Count := FSession.Repo.CommitCount;
  FSession.BeginEdit(A);
  FSession.Drafts.Save(A, 'v2 in progress');
  AssertTrue('A version was made', FSession.CommitEdit(A, 'v2', 'my message'));
  AssertEquals('One more version', Count + 1, FSession.Repo.CommitCount);
  AssertEquals('Message kept', 'my message',
    FSession.Repo.GetMessage(FSession.Repo.ReadCommit(FSession.Repo.HeadHash)));
  AssertFalse('Draft gone', HasDraft(A));
  Recs := All;
  AssertEquals('Sequence', 'edit_end,commit,edit_begin', Copy(Events(Recs), 1, 26));
  AssertEquals('Outcome', 'committed', Recs[0].Detail);
  Reopen;
  AssertEquals('Text after reopening', 'v2', PageText(A));
  AssertFalse('Still no draft after reopening', HasDraft(A));
end;

procedure TActivityTest.TestCommitEditUnchanged;
var
  A: string;
  Recs: TActivityRecordArray;
  Count: Integer;
begin
  A := FSession.Repo.CreatePage('', 'A', 'v1');
  Count := FSession.Repo.CommitCount;
  FSession.BeginEdit(A);
  FSession.Drafts.Save(A, 'typed and then undone');
  AssertFalse('No version for the same text', FSession.CommitEdit(A, 'v1', 'ignored'));
  AssertEquals('No new version', Count, FSession.Repo.CommitCount);
  AssertFalse('Draft dropped', HasDraft(A));
  Recs := All;
  AssertTrue('Edit end recorded', Recs[0].Event = aeEditEnd);
  AssertEquals('Outcome', 'discarded', Recs[0].Detail);
end;

procedure TActivityTest.TestKeepDraft;
var
  A: string;
  Recs: TActivityRecordArray;
  Count: Integer;
  D: TDraft;
begin
  A := FSession.Repo.CreatePage('', 'A', 'v1');
  Count := FSession.Repo.CommitCount;
  FSession.BeginEdit(A);
  FSession.KeepDraft(A, 'work in progress');
  AssertEquals('No new version', Count, FSession.Repo.CommitCount);
  Recs := All;
  AssertTrue('Edit end recorded', Recs[0].Event = aeEditEnd);
  AssertEquals('Outcome', 'draft', Recs[0].Detail);
  Reopen;
  AssertTrue('Draft survives reopening', FSession.Drafts.Load(A, D));
  AssertEquals('Draft text', 'work in progress', D.Text);
  AssertEquals('Page text unchanged', 'v1', PageText(A));
end;

procedure TActivityTest.TestDiscardEdit;
var
  A: string;
  Recs: TActivityRecordArray;
  Count: Integer;
begin
  A := FSession.Repo.CreatePage('', 'A', 'v1');
  Count := FSession.Repo.CommitCount;
  FSession.BeginEdit(A);
  FSession.Drafts.Save(A, 'not wanted');
  FSession.DiscardEdit(A);
  AssertFalse('Draft gone', HasDraft(A));
  AssertEquals('No new version', Count, FSession.Repo.CommitCount);
  AssertEquals('Page text unchanged', 'v1', PageText(A));
  Recs := All;
  AssertTrue('Edit end recorded', Recs[0].Event = aeEditEnd);
  AssertEquals('Outcome', 'discarded', Recs[0].Detail);
  // Discarding without a draft is harmless.
  FSession.DiscardEdit(A);
end;

initialization
  RegisterTest(TActivityTest);

end.
