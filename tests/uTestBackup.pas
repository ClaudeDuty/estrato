unit uTestBackup;

{ Tests for backups (RF52, phase 6.1, decisions CQ-CT): backup names, the
  copy (it opens with the password and holds the same notebook), the log
  record, rotation (only this notebook's backups, never the new one), the
  rule for the automatic backup and the default folder. }

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  SysUtils, Classes, fpcunit, testregistry, uCrypto, uStore, uVault, uSession,
  uRepo, uNotebook, uVerify, uActivityLog, uBackup, uTestHelpers;

type
  TBackupTest = class(TTestCase)
  private
    FPath, FFolder: string;
    FSession: TSession;
    procedure RemoveFolder;
    procedure Touch(const FileName: string);
    function FirstPageId: string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestNames;
    procedure TestBackupOpensWithPassword;
    procedure TestBackupLoggedWithVersion;
    procedure TestRotationKeepsNewest;
    procedure TestRotationOnlyThisNotebook;
    procedure TestKeepZeroKeepsAll;
    procedure TestAutoBackupRule;
    procedure TestRefusedWhenLocked;
    procedure TestDefaultFolder;
  end;

implementation

const
  Password = 'backup test password';

procedure TBackupTest.SetUp;
begin
  FPath := TempNotebookPath;
  FFolder := ChangeFileExt(FPath, '') + '-backups';
  FSession := TSession.CreateNew(FPath, AsciiBytes(Password), 'Personal', CheapKdf);
  FSession.Repo.CreatePage('', 'Alpha', 'alpha text');
end;

procedure TBackupTest.TearDown;
begin
  FSession.Free;
  DeleteNotebookFiles(FPath);
  RemoveFolder;
end;

procedure TBackupTest.RemoveFolder;
var
  Search: TSearchRec;
  Dir: string;
begin
  Dir := IncludeTrailingPathDelimiter(FFolder);
  if FindFirst(Dir + '*', faAnyFile, Search) = 0 then
  try
    repeat
      if (Search.Attr and faDirectory) = 0 then
        DeleteFile(Dir + Search.Name);
    until FindNext(Search) <> 0;
  finally
    FindClose(Search);
  end;
  RemoveDir(FFolder);
end;

procedure TBackupTest.Touch(const FileName: string);
var
  F: TFileStream;
begin
  F := TFileStream.Create(FileName, fmCreate);
  F.Free;
end;

function TBackupTest.FirstPageId: string;
var
  Tree: TNotebookTree;
begin
  Tree := FSession.Repo.LoadTree;
  try
    Result := Tree[0].Id;
  finally
    Tree.Free;
  end;
end;

procedure TBackupTest.TestNames;
var
  BackupName: string;
  Seq: Int64;
  Stamp: TDateTime;
begin
  BackupName := BackupFileName('C:\Notas\Diário.estrato', 1500, EncodeDate(2026, 12, 3) +
    EncodeTime(21, 5, 9, 0));
  AssertEquals('Name', 'Diário 2026-12-03 210509 #1500.estrato', BackupName);
  AssertTrue('Parsed', ParseBackupName('C:\Notas\Diário.estrato', BackupName, Seq, Stamp));
  AssertEquals('Version', 1500, Seq);
  AssertEquals('Time', '2026-12-03 21:05:09', FormatDateTime('yyyy"-"mm"-"dd hh":"nn":"ss', Stamp));
  AssertTrue('Case of the name ignored',
    ParseBackupName('C:\Notas\Diário.estrato', 'DIÁRIO 2026-12-03 210509 #7.ESTRATO', Seq, Stamp));
  AssertFalse('The notebook itself',
    ParseBackupName('C:\Notas\Diário.estrato', 'Diário.estrato', Seq, Stamp));
  AssertFalse('Another notebook',
    ParseBackupName('C:\Notas\Diário.estrato', 'Trabalho 2026-12-03 210509 #7.estrato', Seq, Stamp));
  AssertFalse('Another extension',
    ParseBackupName('C:\Notas\Diário.estrato', 'Diário 2026-12-03 210509 #7.txt', Seq, Stamp));
  AssertFalse('No version',
    ParseBackupName('C:\Notas\Diário.estrato', 'Diário 2026-12-03 210509 #.estrato', Seq, Stamp));
  AssertFalse('Bad date',
    ParseBackupName('C:\Notas\Diário.estrato', 'Diário 2026-13-03 210509 #7.estrato', Seq, Stamp));
  AssertFalse('Something after the version',
    ParseBackupName('C:\Notas\Diário.estrato', 'Diário 2026-12-03 210509 #7 (2).estrato', Seq, Stamp));
end;

procedure TBackupTest.TestBackupOpensWithPassword;
var
  R: TBackupResult;
  Restored: TSession;
  Tree: TNotebookTree;
begin
  R := FSession.Backup(FFolder, DefaultBackupKeep);
  AssertTrue('File made', FileExists(R.FileName));
  AssertEquals('In the folder', IncludeTrailingPathDelimiter(FFolder),
    ExtractFilePath(R.FileName));
  AssertEquals('Version of the backup', FSession.Repo.CommitCount, R.Seq);
  AssertEquals('Nothing rotated', 0, R.Removed);
  AssertFalse('No plain text in the copy', FileContainsAscii(R.FileName, 'alpha text'));
  Restored := TSession.Open(R.FileName, AsciiBytes(Password));
  try
    AssertEquals('Same notebook', FSession.Vault.NotebookId, Restored.Vault.NotebookId);
    Tree := Restored.Repo.LoadTree;
    try
      AssertEquals('One page', 1, Tree.Count);
      AssertEquals('Its text', 'alpha text', Restored.Repo.GetText(Tree[0]));
    finally
      Tree.Free;
    end;
    AssertTrue('Integrity', VerifyOk(VerifyNotebook(Restored.Vault)));
  finally
    Restored.Free;
  end;
  AssertEquals('Last backup', R.Seq, FSession.LastBackupSeq(FFolder));
end;

procedure TBackupTest.TestBackupLoggedWithVersion;
var
  R: TBackupResult;
  Filter: TActivityFilter;
  Records: TActivityRecordArray;
begin
  R := FSession.Backup(FFolder, DefaultBackupKeep);
  Filter := DefaultActivityFilter;
  Filter.Events := [aeBackup];
  Records := FSession.Log.Query(Filter);
  AssertEquals('One backup record', 1, Length(Records));
  AssertEquals('With the version', R.Seq, Records[0].Number);
  AssertEquals('Never the path', '', Records[0].Detail);
end;

procedure TBackupTest.TestRotationKeepsNewest;
var
  Made: array[1..4] of TBackupResult;
  Left: TBackupInfoArray;
  I: Integer;
begin
  for I := 1 to 4 do
  begin
    FSession.Repo.EditPage(FirstPageId, 'text ' + IntToStr(I));
    Made[I] := FSession.Backup(FFolder, 2);
  end;
  AssertEquals('Last call removed one', 1, Made[4].Removed);
  Left := ListBackups(FFolder, FPath, FSession.Vault.NotebookId);
  AssertEquals('Two left', 2, Length(Left));
  AssertEquals('The third', Made[3].FileName, Left[0].FileName);
  AssertEquals('The newest', Made[4].FileName, Left[1].FileName);
  AssertFalse('The first is gone', FileExists(Made[1].FileName));
end;

procedure TBackupTest.TestRotationOnlyThisNotebook;
var
  Other, Unrelated: string;
  Seq: Int64;
  Stamp: TDateTime;
  I: Integer;
begin
  ForceDirectories(FFolder);
  // A file with a backup name but not a notebook, and one of another kind.
  Other := IncludeTrailingPathDelimiter(FFolder) + BackupFileName(FPath, 1, Now - 30);
  Touch(Other);
  Unrelated := IncludeTrailingPathDelimiter(FFolder) + 'notes.estrato';
  Touch(Unrelated);
  AssertTrue('Looks like a backup', ParseBackupName(FPath, ExtractFileName(Other), Seq, Stamp));
  for I := 1 to 3 do
  begin
    FSession.Repo.CreatePage('', 'Page ' + IntToStr(I), '');
    FSession.Backup(FFolder, 1);
  end;
  AssertTrue('Not this notebook''s backup: kept', FileExists(Other));
  AssertTrue('Unrelated file kept', FileExists(Unrelated));
  AssertEquals('One backup of this notebook', 1,
    Length(ListBackups(FFolder, FPath, FSession.Vault.NotebookId)));
end;

procedure TBackupTest.TestKeepZeroKeepsAll;
var
  I: Integer;
begin
  for I := 1 to 3 do
  begin
    FSession.Repo.CreatePage('', 'Page ' + IntToStr(I), '');
    AssertEquals('Nothing removed', 0, FSession.Backup(FFolder, 0).Removed);
  end;
  AssertEquals('All kept', 3, Length(ListBackups(FFolder, FPath, FSession.Vault.NotebookId)));
end;

procedure TBackupTest.TestAutoBackupRule;
begin
  // Decision CQ: versions since the newest backup, not "seq mod N".
  AssertFalse('Off', AutoBackupDue(500, 0, 0));
  AssertFalse('Empty notebook', AutoBackupDue(0, 0, 100));
  AssertFalse('99 since', AutoBackupDue(99, 0, 100));
  AssertTrue('100 since', AutoBackupDue(100, 0, 100));
  AssertTrue('A missed backup is tried again', AutoBackupDue(137, 0, 100));
  AssertFalse('Just backed up', AutoBackupDue(137, 137, 100));
  AssertTrue('100 after the last one', AutoBackupDue(237, 137, 100));
  AssertEquals('No backup yet', 0, FSession.LastBackupSeq(FFolder));
  FSession.Backup(FFolder, DefaultBackupKeep);
  AssertFalse('Due right after a backup', AutoBackupDue(FSession.Repo.CommitCount,
    FSession.LastBackupSeq(FFolder), 1));
  FSession.Repo.CreatePage('', 'Bravo', '');
  AssertTrue('Due one version later (every 1)', AutoBackupDue(FSession.Repo.CommitCount,
    FSession.LastBackupSeq(FFolder), 1));
end;

procedure TBackupTest.TestRefusedWhenLocked;
begin
  FSession.Lock(False);
  try
    FSession.Backup(FFolder, DefaultBackupKeep);
    Fail('A locked notebook was backed up');
  except
    on EVaultLocked do
      ; // expected
  end;
  AssertFalse('No folder made', DirectoryExists(FFolder));
end;

procedure TBackupTest.TestDefaultFolder;
const
  {$IFDEF WINDOWS}
  Folder = 'C:\Notas\';
  Chosen = 'D:\Cópias';
  {$ELSE}
  Folder = '/home/notas/';
  Chosen = '/mnt/Cópias';
  {$ENDIF}
begin
  AssertEquals('Next to the notebook', Folder + 'Estrato Backups',
    DefaultBackupFolder(Folder + 'Diário.estrato'));
  AssertEquals('Empty setting', Folder + 'Estrato Backups',
    ResolveBackupFolder('  ', Folder + 'Diário.estrato'));
  AssertEquals('Chosen folder', Chosen,
    ResolveBackupFolder(Chosen + PathDelim, Folder + 'Diário.estrato'));
end;

initialization
  RegisterTest(TBackupTest);

end.
