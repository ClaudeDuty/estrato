unit uTestMigration;

{ Format migrations (CONTRIBUTING.md, rule 7): v1 -> v2, using the committed v1
  fixture. Every test works on a temporary copy. Decision K: migrate only
  after a successful unlock, with an encrypted backup made first. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, fpcunit, testregistry, uCrypto, uStore, uVault, uTestHelpers;

type
  TMigrationTest = class(TTestCase)
  private
    FPath: string;
    FInfo: TStringList;
    function Secret(const Name: string): TBytes;
    function FileVersion(const FileName: string): Integer;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestNewNotebookIsCurrentVersion;
    procedure TestV1MigratesAfterUnlock;
    procedure TestBackupIsTheOriginalV1;
    procedure TestWrongPasswordDoesNotMigrate;
    procedure TestSecondOpenDoesNotMigrateAgain;
    procedure TestAllSecretsStillOpenAfterMigration;
    procedure TestExistingBackupIsNotOverwritten;
  end;

implementation

procedure TMigrationTest.SetUp;
begin
  if not FileExists(FixturesDir + 'v1-basic.estrato') then
    Fail('Missing fixture v1-basic.estrato');
  FInfo := TStringList.Create;
  FInfo.LoadFromFile(FixturesDir + 'v1-basic.txt');
  FPath := TempNotebookPath;
  CopyFileBytes(FixturesDir + 'v1-basic.estrato', FPath);
end;

procedure TMigrationTest.TearDown;
begin
  FInfo.Free;
  DeleteNotebookFiles(FPath);
end;

function TMigrationTest.Secret(const Name: string): TBytes;
begin
  Result := AsciiBytes(FInfo.Values[Name]);
end;

function TMigrationTest.FileVersion(const FileName: string): Integer;
var
  Store: TStore;
begin
  Store := TStore.OpenExisting(FileName);
  try
    Result := Store.FormatVersion;
    AssertEquals('user_version matches', Result,
      Store.Db.QueryInt('PRAGMA user_version'));
  finally
    Store.Free;
  end;
end;

procedure TMigrationTest.TestNewNotebookIsCurrentVersion;
var
  Path: string;
  Vault: TVault;
begin
  Path := TempNotebookPath;
  try
    Vault := TVault.CreateNotebook(Path, AsciiBytes('password'), 'Personal', CheapKdf);
    try
      AssertEquals('Created in the current version', StoreFormatVersion,
        Vault.Store.FormatVersion);
      AssertEquals('No objects yet', 0, Vault.Store.ObjectCount);
      AssertEquals('No backup for a new file', '', Vault.MigrationBackup);
    finally
      Vault.Free;
    end;
    AssertEquals('Version on disk', StoreFormatVersion, FileVersion(Path));
  finally
    DeleteNotebookFiles(Path);
  end;
end;

procedure TMigrationTest.TestV1MigratesAfterUnlock;
var
  Vault: TVault;
begin
  AssertEquals('Fixture copy starts at v1', 1, FileVersion(FPath));
  Vault := TVault.OpenNotebook(FPath, Secret('password_1'));
  try
    AssertTrue('A backup was made', Vault.MigrationBackup <> '');
    AssertTrue('Backup file exists', FileExists(Vault.MigrationBackup));
    AssertEquals('Backup name', FPath + '.v1-backup', Vault.MigrationBackup);
    AssertEquals('Store reports v2', StoreFormatVersion, Vault.Store.FormatVersion);
    AssertEquals('meta.format_version', IntToStr(StoreFormatVersion),
      Vault.Store.GetMeta(MetaFormatVersion));
    AssertEquals('New tables exist', 0, Vault.Store.ObjectCount);
    AssertEquals('commits table exists', 0,
      Vault.Store.Db.QueryInt('SELECT COUNT(*) FROM commits'));
    AssertEquals('notebook_id kept', FInfo.Values['notebook_id'], Vault.NotebookId);
  finally
    Vault.Free;
  end;
  AssertEquals('Version on disk', StoreFormatVersion, FileVersion(FPath));
end;

procedure TMigrationTest.TestBackupIsTheOriginalV1;
var
  Vault: TVault;
  Backup, BackupCopy: string;
begin
  Vault := TVault.OpenNotebook(FPath, Secret('password_1'));
  try
    Backup := Vault.MigrationBackup;
  finally
    Vault.Free;
  end;
  AssertEquals('Backup is still v1', 1, FileVersion(Backup));
  // The backup is a working notebook protected by the same passwords.
  // Open it through a copy (opening migrates) so the backup stays v1.
  BackupCopy := TempNotebookPath;
  try
    CopyFileBytes(Backup, BackupCopy);
    Vault := TVault.OpenNotebook(BackupCopy, Secret('password_2'));
    try
      AssertEquals('Backup has the same id', FInfo.Values['notebook_id'],
        Vault.NotebookId);
    finally
      Vault.Free;
    end;
  finally
    DeleteNotebookFiles(BackupCopy);
  end;
  AssertEquals('Backup left at v1', 1, FileVersion(Backup));
end;

procedure TMigrationTest.TestWrongPasswordDoesNotMigrate;
begin
  try
    TVault.OpenNotebook(FPath, AsciiBytes('not the password')).Free;
    Fail('Wrong password should fail');
  except
    on EVaultWrongPassword do
      ; // expected
  end;
  AssertEquals('Still v1', 1, FileVersion(FPath));
  AssertFalse('No backup made', FileExists(FPath + '.v1-backup'));
end;

procedure TMigrationTest.TestSecondOpenDoesNotMigrateAgain;
var
  Vault: TVault;
begin
  TVault.OpenNotebook(FPath, Secret('password_1')).Free;
  Vault := TVault.OpenNotebook(FPath, Secret('password_1'));
  try
    AssertEquals('Nothing to migrate the second time', '', Vault.MigrationBackup);
  finally
    Vault.Free;
  end;
  AssertFalse('Only one backup', FileExists(FPath + '.v1-backup-2'));
end;

procedure TMigrationTest.TestAllSecretsStillOpenAfterMigration;
var
  Vault: TVault;
begin
  TVault.OpenNotebook(FPath, Secret('password_1')).Free;
  Vault := TVault.OpenNotebook(FPath, Secret('password_2'));
  try
    AssertEquals('Slot 2', 2, Vault.CurrentSlotId);
    AssertEquals('Labels survive', 'Personal', Vault.SlotLabel(1));
  finally
    Vault.Free;
  end;
  Vault := TVault.OpenNotebook(FPath, Secret('recovery_key'));
  try
    AssertEquals('Recovery slot', 3, Vault.CurrentSlotId);
  finally
    Vault.Free;
  end;
end;

procedure TMigrationTest.TestExistingBackupIsNotOverwritten;
var
  Dummy: TStringList;
  Vault: TVault;
begin
  Dummy := TStringList.Create;
  try
    Dummy.Add('an older backup the user wants to keep');
    Dummy.SaveToFile(FPath + '.v1-backup');
  finally
    Dummy.Free;
  end;
  Vault := TVault.OpenNotebook(FPath, Secret('password_1'));
  try
    AssertEquals('A new name is chosen', FPath + '.v1-backup-2', Vault.MigrationBackup);
  finally
    Vault.Free;
  end;
  AssertTrue('The older backup is untouched',
    FileContainsAscii(FPath + '.v1-backup', 'an older backup'));
end;

initialization
  RegisterTest(TMigrationTest);

end.
