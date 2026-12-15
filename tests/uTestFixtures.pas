unit uTestFixtures;

{ Opens the committed fixtures of every format version (CONTRIBUTING.md, rule 7).

  The fixture is copied to the temp folder first: opening a notebook writes
  to its meta table, and committed fixtures must never change. A missing
  fixture is a failure, not a skip. Format description: docs/FORMAT.md. }

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  SysUtils, Classes, fpcunit, testregistry, uCrypto, uStore, uVault, uNotebook,
  uRepo, uCommitText, uDrafts, uActivityLog, uVerify, uSession, uSearchHistory,
  uTestHelpers;

type
  TFixtureV1Test = class(TTestCase)
  private
    FSource, FCopy: string;
    FInfo: TStringList;
    FSourceHash: string;
    function OpenCopy(const Secret: string): TVault;
    function Info(const Name: string): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestHeaderAndMeta;
    procedure TestOpensWithFirstPassword;
    procedure TestOpensWithSecondPassword;
    procedure TestOpensWithRecoveryKey;
    procedure TestWrongPasswordRejected;
  end;

  { A fixture made by tests/make_fixture, opened as a session (a copy of
    it, with password_1). }
  TFixtureSessionTest = class(TTestCase)
  protected
    FSource, FCopy, FSourceHash: string;
    FInfo: TStringList;
    FSession: TSession;
    function FixtureName: string; virtual; abstract;
    function Info(const Name: string): string;
    function PageByTitle(Tree: TNotebookTree; const Title: string): TPageEntry;
    procedure SetUp; override;
    procedure TearDown; override;
  end;

  { v2-basic: created by tests/make_fixture (format version 2). }
  TFixtureV2Test = class(TFixtureSessionTest)
  protected
    function FixtureName: string; override;
  published
    procedure TestVerifies;
    procedure TestAllSecretsOpen;
    procedure TestPagesAndTexts;
    procedure TestHistoryAndDescriptions;
    procedure TestDraft;
    procedure TestActivityLog;
  end;

  { v3-basic: created by tests/make_fixture (format version 3, phase 5.7):
    the v2 history plus a replace and a notebook restore, and a cleared
    search history. }
  TFixtureV3Test = class(TFixtureSessionTest)
  protected
    function FixtureName: string; override;
  published
    procedure TestVerifies;
    procedure TestAllSecretsOpen;
    procedure TestPagesAndTexts;
    procedure TestHistoryAndDescriptions;
    procedure TestReplaceCommit;
    procedure TestDraft;
    procedure TestSearchHistory;
    procedure TestActivityLog;
  end;

implementation

const
  V1FixtureName = 'v1-basic';
  // Fixed when the fixture was created (see tests/make_fixture.lpr).
  Label1 = 'Personal';
  Label2 = 'Segunda senha ✓';

function HashOfFile(const FileName: string): string;
var
  Digest: TBytes;
  I: Integer;
begin
  Digest := Sha256(ReadFileBytes(FileName));
  Result := '';
  for I := 0 to High(Digest) do
    Result := Result + IntToHex(Digest[I], 2);
end;

procedure TFixtureV1Test.SetUp;
var
  InfoPath: string;
begin
  FSource := FixturesDir + V1FixtureName + '.estrato';
  InfoPath := FixturesDir + V1FixtureName + '.txt';
  if not FileExists(FSource) then
    Fail('Missing fixture ' + FSource + ' (run bin\make_fixture once and commit it)');
  if not FileExists(InfoPath) then
    Fail('Missing fixture companion ' + InfoPath);
  FInfo := TStringList.Create;
  FInfo.LoadFromFile(InfoPath);
  FSourceHash := HashOfFile(FSource);
  FCopy := TempNotebookPath;
  CopyFileBytes(FSource, FCopy);
end;

procedure TFixtureV1Test.TearDown;
begin
  FInfo.Free;
  DeleteNotebookFiles(FCopy);
  if FSource <> '' then
    AssertEquals('The committed fixture must never change', FSourceHash,
      HashOfFile(FSource));
end;

function TFixtureV1Test.Info(const Name: string): string;
begin
  Result := FInfo.Values[Name];
  if Result = '' then
    Fail('Fixture companion has no "' + Name + '"');
end;

function TFixtureV1Test.OpenCopy(const Secret: string): TVault;
begin
  Result := TVault.OpenNotebook(FCopy, AsciiBytes(Secret));
end;

procedure TFixtureV1Test.TestHeaderAndMeta;
var
  Store: TStore;
begin
  Store := TStore.OpenExisting(FCopy);
  try
    AssertEquals('application_id', StoreApplicationId,
      Store.Db.QueryInt('PRAGMA application_id'));
    AssertEquals('user_version', 1, Store.Db.QueryInt('PRAGMA user_version'));
    AssertEquals('format', 'estrato', Store.GetMeta(MetaFormat));
    AssertEquals('format_version', '1', Store.GetMeta(MetaFormatVersion));
    AssertEquals('notebook_id', Info('notebook_id'), Store.GetMeta(MetaNotebookId));
  finally
    Store.Free;
  end;
end;

procedure TFixtureV1Test.TestOpensWithFirstPassword;
var
  Vault: TVault;
  Ids: TSlotIdArray;
begin
  Vault := OpenCopy(Info('password_1'));
  try
    AssertEquals('Unlocked by slot 1', 1, Vault.CurrentSlotId);
    AssertEquals('notebook_id', Info('notebook_id'), Vault.NotebookId);
    Ids := Vault.SlotIds;
    AssertEquals('Three slots', 3, Length(Ids));
    AssertEquals('Slot 1', 1, Ids[0]);
    AssertEquals('Slot 2', 2, Ids[1]);
    AssertEquals('Slot 3', 3, Ids[2]);
    AssertEquals('Kind 1', SlotKindPassword, Vault.SlotKind(1));
    AssertEquals('Kind 2', SlotKindPassword, Vault.SlotKind(2));
    AssertEquals('Kind 3', SlotKindRecovery, Vault.SlotKind(3));
    // Decrypting the labels proves the HKDF subkey derivation is unchanged.
    AssertEquals('Label 1', Label1, Vault.SlotLabel(1));
    AssertEquals('Label 2 (UTF-8)', Label2, Vault.SlotLabel(2));
    AssertEquals('Label 3', RecoveryKeyLabel, Vault.SlotLabel(3));
  finally
    Vault.Free;
  end;
end;

procedure TFixtureV1Test.TestOpensWithSecondPassword;
var
  Vault: TVault;
begin
  Vault := OpenCopy(Info('password_2'));
  try
    AssertEquals('Unlocked by slot 2', 2, Vault.CurrentSlotId);
  finally
    Vault.Free;
  end;
end;

procedure TFixtureV1Test.TestOpensWithRecoveryKey;
var
  Vault: TVault;
  Key: string;
begin
  Key := Info('recovery_key');
  Vault := OpenCopy(Key);
  try
    AssertEquals('Unlocked by slot 3', 3, Vault.CurrentSlotId);
  finally
    Vault.Free;
  end;
  Vault := OpenCopy(LowerCase(StringReplace(Key, '-', '', [rfReplaceAll])));
  try
    AssertEquals('Unlocked by slot 3 with relaxed spelling', 3, Vault.CurrentSlotId);
  finally
    Vault.Free;
  end;
end;

procedure TFixtureV1Test.TestWrongPasswordRejected;
begin
  try
    OpenCopy('not the fixture password').Free;
    Fail('A wrong password should not open the fixture');
  except
    on EVaultWrongPassword do
      ; // expected
  end;
end;

{ TFixtureSessionTest }

procedure TFixtureSessionTest.SetUp;
var
  InfoPath: string;
begin
  FSource := FixturesDir + FixtureName + '.estrato';
  InfoPath := FixturesDir + FixtureName + '.txt';
  if not FileExists(FSource) then
    Fail('Missing fixture ' + FSource + ' (run bin\make_fixture once and commit it)');
  if not FileExists(InfoPath) then
    Fail('Missing fixture companion ' + InfoPath);
  FInfo := TStringList.Create;
  FInfo.LoadFromFile(InfoPath);
  FSourceHash := HashOfFile(FSource);
  FCopy := TempNotebookPath;
  CopyFileBytes(FSource, FCopy);
  FSession := TSession.Open(FCopy, AsciiBytes(Info('password_1')));
end;

procedure TFixtureSessionTest.TearDown;
begin
  FSession.Free;
  FInfo.Free;
  DeleteNotebookFiles(FCopy);
  if FSource <> '' then
    AssertEquals('The committed fixture must never change', FSourceHash,
      HashOfFile(FSource));
end;

function TFixtureSessionTest.Info(const Name: string): string;
begin
  Result := FInfo.Values[Name];
  if Result = '' then
    Fail('Fixture companion has no "' + Name + '"');
end;

function TFixtureSessionTest.PageByTitle(Tree: TNotebookTree; const Title: string): TPageEntry;
var
  I: Integer;
begin
  for I := 0 to Tree.Count - 1 do
    if FSession.Repo.GetTitle(Tree[I]) = Title then
      Exit(Tree[I]);
  Fail('No page titled "' + Title + '"');
end;

{ TFixtureV2Test }

function TFixtureV2Test.FixtureName: string;
begin
  Result := 'v2-basic';
end;

procedure TFixtureV2Test.TestVerifies;
var
  R: TVerifyReport;
begin
  // Opening the v2 fixture migrates it (format version 3, decision CB).
  AssertEquals('Format version after opening', StoreFormatVersion,
    FSession.Vault.Store.FormatVersion);
  AssertEquals('Backup of the v2 file', FCopy + '.v2-backup', FSession.Vault.MigrationBackup);
  AssertTrue('Backup exists', FileExists(FSession.Vault.MigrationBackup));
  AssertEquals('notebook_id', Info('notebook_id'), FSession.Vault.NotebookId);
  R := VerifyNotebook(FSession.Vault);
  AssertTrue('Integrity check passes', VerifyOk(R));
  AssertEquals('No orphans', 0, R.Orphans);
  AssertEquals('Commits', StrToInt(Info('commit_count')), R.Commits);
end;

procedure TFixtureV2Test.TestAllSecretsOpen;
begin
  FreeAndNil(FSession);
  FSession := TSession.Open(FCopy, AsciiBytes(Info('password_2')));
  AssertEquals('Second password', 2, FSession.Vault.CurrentSlotId);
  AssertEquals('Accented label', 'Segunda senha ✓', FSession.Vault.SlotLabel(2));
  FreeAndNil(FSession);
  FSession := TSession.Open(FCopy, AsciiBytes(Info('recovery_key')));
  AssertEquals('Recovery key', 3, FSession.Vault.CurrentSlotId);
end;

procedure TFixtureV2Test.TestPagesAndTexts;
var
  Tree: TNotebookTree;
  Home, Projects, Regex, Ideas, Sub, Old: TPageEntry;
  Trash: TTrashEntryArray;
begin
  Tree := FSession.Repo.LoadTree;
  try
    AssertEquals('Six pages', 6, Tree.Count);
    Home := PageByTitle(Tree, 'Início');
    Projects := PageByTitle(Tree, 'Projetos');
    Regex := PageByTitle(Tree, 'Regex');
    Ideas := PageByTitle(Tree, 'Ideias soltas');
    Sub := PageByTitle(Tree, 'Sub-ideia');
    Old := PageByTitle(Tree, 'Antiga');
    AssertEquals('Home text', 'Bem-vindo ao caderno de teste.', FSession.Repo.GetText(Home));
    AssertEquals('Regex moved under Início', Home.Id, Regex.ParentId);
    AssertEquals('Regex reverted to v1', 'v1 do regex', FSession.Repo.GetText(Regex));
    AssertEquals('Ideas under Projetos', Projects.Id, Ideas.ParentId);
    AssertTrue('Ideas restored', TRepository.IsVisible(Tree, Ideas.Id));
    AssertTrue('Its subpage came back too', TRepository.IsVisible(Tree, Sub.Id));
    AssertTrue('Antiga in the Trash', Old.Deleted);
  finally
    Tree.Free;
  end;
  Trash := FSession.Repo.ListTrash;
  AssertEquals('One page in the Trash', 1, Length(Trash));
  AssertEquals('It is Antiga', Old.Id, Trash[0].PageId);
end;

procedure TFixtureV2Test.TestHistoryAndDescriptions;
var
  Repo: TRepository;

  function Described(Seq: Integer): string;
  begin
    Result := DescribeCommit(Repo, Repo.ReadCommitBySeq(Seq));
  end;

begin
  Repo := FSession.Repo;
  AssertEquals('Commits', 13, Repo.CommitCount);
  AssertEquals('1', 'Created "Início"', Described(1));
  AssertEquals('4', 'Edited "Regex"', Described(4));
  AssertEquals('Message of 4', 'Primeira revisão — ação',
    Repo.GetMessage(Repo.ReadCommitBySeq(4)));
  AssertEquals('7', 'Renamed "Ideias" to "Ideias soltas"', Described(7));
  AssertEquals('8', 'Moved "Regex" to "Início"', Described(8));
  AssertEquals('9', 'Moved "Ideias soltas" and its subpages to the Trash', Described(9));
  AssertEquals('10', 'Restored "Ideias soltas" from the Trash', Described(10));
  AssertTrue('13', Pos('Restored "Regex" to the version of ', Described(13)) = 1);
end;

procedure TFixtureV2Test.TestDraft;
var
  Tree: TNotebookTree;
  Home: TPageEntry;
  D: TDraft;
begin
  Tree := FSession.Repo.LoadTree;
  try
    Home := PageByTitle(Tree, 'Início');
  finally
    Tree.Free;
  end;
  AssertTrue('Draft present', FSession.Drafts.Load(Home.Id, D));
  AssertEquals('Draft text', 'Rascunho não commitado ✓', D.Text);
  AssertFalse('Not stale', FSession.Drafts.IsStale(D));
end;

procedure TFixtureV2Test.TestActivityLog;
var
  Filter: TActivityFilter;
begin
  Filter := DefaultActivityFilter;
  Filter.Events := [aeCommit];
  AssertEquals('One record per commit', 13, Length(FSession.Log.Query(Filter)));
  Filter.Events := [aePasswordAdded, aeRecoveryKeyAdded, aeEditBegin, aeEditEnd,
    aeLock, aeUnlock];
  AssertEquals('The other recorded events', 6, Length(FSession.Log.Query(Filter)));
  Filter.Events := [aeOpen];
  AssertEquals('Created, then opened by this test', 2, Length(FSession.Log.Query(Filter)));
end;

{ TFixtureV3Test }

function TFixtureV3Test.FixtureName: string;
begin
  Result := 'v3-basic';
end;

procedure TFixtureV3Test.TestVerifies;
var
  R: TVerifyReport;
begin
  // Version 3 is the current format: no migration, no backup.
  AssertEquals('Format version', 3, FSession.Vault.Store.FormatVersion);
  AssertEquals('No migration backup', '', FSession.Vault.MigrationBackup);
  AssertFalse('No backup file', FileExists(FCopy + '.v2-backup'));
  AssertEquals('notebook_id', Info('notebook_id'), FSession.Vault.NotebookId);
  R := VerifyNotebook(FSession.Vault);
  AssertTrue('Integrity check passes', VerifyOk(R));
  AssertEquals('No orphans', 0, R.Orphans);
  AssertEquals('Commits', StrToInt(Info('commit_count')), R.Commits);
end;

procedure TFixtureV3Test.TestAllSecretsOpen;
begin
  AssertEquals('First password', 1, FSession.Vault.CurrentSlotId);
  FreeAndNil(FSession);
  FSession := TSession.Open(FCopy, AsciiBytes(Info('password_2')));
  AssertEquals('Second password', 2, FSession.Vault.CurrentSlotId);
  AssertEquals('Accented label', 'Segunda senha ✓', FSession.Vault.SlotLabel(2));
  FreeAndNil(FSession);
  FSession := TSession.Open(FCopy, AsciiBytes(Info('recovery_key')));
  AssertEquals('Recovery key', 3, FSession.Vault.CurrentSlotId);
end;

procedure TFixtureV3Test.TestPagesAndTexts;
var
  Tree: TNotebookTree;
  Home, Projects, Regex, Ideas, Sub, Old: TPageEntry;
begin
  // The notebook as in commit 11 (restored by commit 15).
  Tree := FSession.Repo.LoadTree;
  try
    AssertEquals('Six pages', 6, Tree.Count);
    Home := PageByTitle(Tree, 'Início');
    Projects := PageByTitle(Tree, 'Projetos');
    Regex := PageByTitle(Tree, 'Regex');
    Ideas := PageByTitle(Tree, 'Ideias soltas');
    Sub := PageByTitle(Tree, 'Sub-ideia');
    Old := PageByTitle(Tree, 'Antiga');
    AssertEquals('Home text (replace undone)', 'Bem-vindo ao caderno de teste.',
      FSession.Repo.GetText(Home));
    AssertEquals('Ideas text', 'ideias', FSession.Repo.GetText(Ideas));
    AssertEquals('Sub text', 'detalhe', FSession.Repo.GetText(Sub));
    AssertEquals('Regex under Início', Home.Id, Regex.ParentId);
    AssertEquals('Regex as before the revert', 'v2 do regex: ação', FSession.Repo.GetText(Regex));
    AssertEquals('Ideas under Projetos', Projects.Id, Ideas.ParentId);
    AssertTrue('Antiga back from the Trash', TRepository.IsVisible(Tree, Old.Id));
    AssertEquals('Antiga''s text', 'para a Lixeira', FSession.Repo.GetText(Old));
  finally
    Tree.Free;
  end;
  AssertEquals('Trash empty', 0, Length(FSession.Repo.ListTrash));
end;

procedure TFixtureV3Test.TestHistoryAndDescriptions;
var
  Repo: TRepository;
  Info15: TCommitInfo;
  Tree: TNotebookTree;
  Versions: TCommitInfoArray;

  function Described(Seq: Integer): string;
  begin
    Result := DescribeCommit(Repo, Repo.ReadCommitBySeq(Seq));
  end;

begin
  Repo := FSession.Repo;
  AssertEquals('Commits', 15, Repo.CommitCount);
  // The v2 part of the history is unchanged.
  AssertEquals('1', 'Created "Início"', Described(1));
  AssertEquals('Message of 4', 'Primeira revisão — ação',
    Repo.GetMessage(Repo.ReadCommitBySeq(4)));
  AssertEquals('7', 'Renamed "Ideias" to "Ideias soltas"', Described(7));
  AssertTrue('13', Pos('Restored "Regex" to the version of ', Described(13)) = 1);
  // Version 3.
  AssertEquals('14', 'Replaced "de" with "DE" in 3 pages', Described(14));
  AssertEquals('15', 'Restored the notebook to version #11', Described(15));
  Info15 := Repo.ReadCommitBySeq(15);
  AssertTrue('15 is a notebook restore', Info15.Kind = ckRestoreNotebook);
  AssertEquals('Its source', 11, Repo.ReadCommit(Info15.Source).Seq);
  // The page history of Início: created, replaced, restored.
  Tree := Repo.LoadTree;
  try
    Versions := Repo.PageVersions(PageByTitle(Tree, 'Início').Id);
  finally
    Tree.Free;
  end;
  AssertEquals('Three versions of Início', 3, Length(Versions));
  AssertTrue('Newest: the restore', Versions[0].Kind = ckRestoreNotebook);
  AssertTrue('Then the replace', Versions[1].Kind = ckReplace);
  AssertTrue('First: the creation', Versions[2].Kind = ckCreate);
end;

procedure TFixtureV3Test.TestReplaceCommit;
var
  Repo: TRepository;
  Info14: TCommitInfo;
  Tree: TNotebookTree;
  Home, Ideas, Sub: string;
begin
  Repo := FSession.Repo;
  Info14 := Repo.ReadCommitBySeq(14);
  AssertTrue('Kind', Info14.Kind = ckReplace);
  AssertEquals('No page of its own', '', Info14.PageId);
  AssertEquals('Find term', 'de', Repo.GetTerm(Info14.ReplaceFind));
  AssertEquals('With term', 'DE', Repo.GetTerm(Info14.ReplaceWith));
  Tree := Repo.LoadTree;
  try
    Home := PageByTitle(Tree, 'Início').Id;
    Ideas := PageByTitle(Tree, 'Ideias soltas').Id;
    Sub := PageByTitle(Tree, 'Sub-ideia').Id;
  finally
    Tree.Free;
  end;
  AssertEquals('Three pages', 3, Length(Info14.ReplacePages));
  AssertEquals('Início first (tree order)', Home, Info14.ReplacePages[0]);
  AssertEquals('Then Ideias soltas', Ideas, Info14.ReplacePages[1]);
  AssertEquals('Then Sub-ideia', Sub, Info14.ReplacePages[2]);
  AssertEquals('Início in 14', 'Bem-vindo ao caDErno DE teste.', Repo.PageTextAt(Home, Info14.Hash));
  AssertEquals('Ideias in 14', 'iDEias', Repo.PageTextAt(Ideas, Info14.Hash));
  AssertEquals('Sub-ideia in 14', 'DEtalhe', Repo.PageTextAt(Sub, Info14.Hash));
end;

procedure TFixtureV3Test.TestDraft;
var
  Tree: TNotebookTree;
  Home: TPageEntry;
  D: TDraft;
begin
  Tree := FSession.Repo.LoadTree;
  try
    Home := PageByTitle(Tree, 'Início');
  finally
    Tree.Free;
  end;
  AssertTrue('Draft present', FSession.Drafts.Load(Home.Id, D));
  AssertEquals('Draft text', 'Rascunho não commitado ✓', D.Text);
  AssertFalse('Not stale', FSession.Drafts.IsStale(D));
end;

procedure TFixtureV3Test.TestSearchHistory;
var
  Terms: TStringArray;
begin
  // Cleared once, then one replace term.
  AssertEquals('No find terms', 0, Length(FSession.SearchHistory.Terms(stkFind)));
  Terms := FSession.SearchHistory.Terms(stkReplace);
  AssertEquals('One replace term', 1, Length(Terms));
  AssertEquals('The term', 'DE', Terms[0]);
end;

procedure TFixtureV3Test.TestActivityLog;
var
  Filter: TActivityFilter;
begin
  Filter := DefaultActivityFilter;
  Filter.Events := [aeCommit];
  AssertEquals('One record per commit', 15, Length(FSession.Log.Query(Filter)));
  Filter.Events := [aeSearchCleared];
  AssertEquals('Search history cleared once', 1, Length(FSession.Log.Query(Filter)));
  Filter.Events := [aePasswordAdded, aeRecoveryKeyAdded, aeEditBegin, aeEditEnd,
    aeLock, aeUnlock];
  AssertEquals('The other recorded events', 6, Length(FSession.Log.Query(Filter)));
  Filter.Events := [aeOpen];
  AssertEquals('Created, then opened by this test', 2, Length(FSession.Log.Query(Filter)));
  Filter.Events := [aeMigrate];
  AssertEquals('Not migrated', 0, Length(FSession.Log.Query(Filter)));
end;

initialization
  RegisterTest(TFixtureV1Test);
  RegisterTest(TFixtureV2Test);
  RegisterTest(TFixtureV3Test);

end.
