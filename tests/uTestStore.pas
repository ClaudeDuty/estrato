unit uTestStore;

{ Tests for uSqlite and uStore: the .estrato file and its format checks. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, fpcunit, testregistry, uSqlite, uStore, uTestHelpers;

type
  TStoreTest = class(TTestCase)
  private
    FPath: string;
    procedure CreateEmptyNotebook;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestCreateAndReopenKeepsMeta;
    procedure TestHeaderAndPragmas;
    procedure TestCreateRefusesExistingFile;
    procedure TestUncommittedCreateLeavesNoNotebook;
    procedure TestOpenMissingFileFails;
    procedure TestOpenNonSqliteFileRejected;
    procedure TestOpenForeignSqliteRejected;
    procedure TestNewerFormatRejected;
    procedure TestKeySlotRoundTrip;
    procedure TestSlotIdOutOfRangeRejected;
    procedure TestSecondOpenIsLocked;
  end;

implementation

procedure TStoreTest.SetUp;
begin
  FPath := TempNotebookPath;
end;

procedure TStoreTest.TearDown;
begin
  DeleteNotebookFiles(FPath);
end;

procedure TStoreTest.CreateEmptyNotebook;
var
  Store: TStore;
begin
  Store := TStore.CreateNew(FPath);
  try
    Store.Commit;
  finally
    Store.Free;
  end;
end;

procedure TStoreTest.TestCreateAndReopenKeepsMeta;
var
  Store: TStore;
  Id: string;
begin
  Store := TStore.CreateNew(FPath);
  try
    Id := Store.GetMeta(MetaNotebookId);
    Store.Commit;
  finally
    Store.Free;
  end;
  AssertEquals('Notebook id is a UUID', 36, Length(Id));

  Store := TStore.OpenExisting(FPath);
  try
    AssertEquals('format', 'estrato', Store.GetMeta(MetaFormat));
    AssertEquals('format_version', IntToStr(StoreFormatVersion),
      Store.GetMeta(MetaFormatVersion));
    AssertEquals('cipher', 'AES-256-GCM', Store.GetMeta(MetaCipher));
    AssertEquals('kdf', 'Argon2id', Store.GetMeta(MetaKdf));
    AssertEquals('notebook_id survives reopening', Id, Store.GetMeta(MetaNotebookId));
    AssertEquals('failed_attempts', '0', Store.GetMeta(MetaFailedAttempts));
    AssertEquals('Missing key gives the default', 'x', Store.GetMeta('no-such-key', 'x'));
  finally
    Store.Free;
  end;
end;

procedure TStoreTest.TestHeaderAndPragmas;
var
  Store: TStore;
begin
  CreateEmptyNotebook;
  Store := TStore.OpenExisting(FPath);
  try
    AssertEquals('application_id', StoreApplicationId,
      Store.Db.QueryInt('PRAGMA application_id'));
    AssertEquals('user_version', StoreFormatVersion,
      Store.Db.QueryInt('PRAGMA user_version'));
    AssertEquals('journal_mode', 'delete',
      LowerCase(Store.Db.QueryText('PRAGMA journal_mode')));
    AssertEquals('secure_delete', 1, Store.Db.QueryInt('PRAGMA secure_delete'));
  finally
    Store.Free;
  end;
  AssertFalse('No WAL side file', FileExists(FPath + '-wal'));
end;

procedure TStoreTest.TestCreateRefusesExistingFile;
var
  Original: TBytes;
begin
  CreateEmptyNotebook;
  Original := ReadFileBytes(FPath);
  try
    TStore.CreateNew(FPath).Free;
    Fail('CreateNew should refuse an existing file');
  except
    on EStoreAlreadyExists do
      ; // expected
  end;
  AssertTrue('Existing file left untouched',
    Length(Original) = Length(ReadFileBytes(FPath)));
end;

procedure TStoreTest.TestUncommittedCreateLeavesNoNotebook;
begin
  // Simulates a crash before the first commit: the transaction is rolled
  // back, so the file is not a notebook.
  TStore.CreateNew(FPath).Free;
  try
    TStore.OpenExisting(FPath).Free;
    Fail('An uncommitted notebook should not open');
  except
    on EStoreNotANotebook do
      ; // expected
  end;
end;

procedure TStoreTest.TestOpenMissingFileFails;
begin
  try
    TStore.OpenExisting(FPath).Free;
    Fail('Opening a missing file should fail');
  except
    on E: EStoreNotANotebook do
      Fail('Wrong exception: ' + E.ClassName);
    on EStoreError do
      ; // expected
  end;
  AssertFalse('Open must not create the file', FileExists(FPath));
end;

procedure TStoreTest.TestOpenNonSqliteFileRejected;
var
  Lines: TStringList;
begin
  Lines := TStringList.Create;
  try
    Lines.Add('This is just a text file, not a notebook.');
    Lines.SaveToFile(FPath);
  finally
    Lines.Free;
  end;
  try
    TStore.OpenExisting(FPath).Free;
    Fail('A text file should be rejected');
  except
    on EStoreNotANotebook do
      ; // expected
  end;
end;

procedure TStoreTest.TestOpenForeignSqliteRejected;
var
  Db: TSqliteDb;
begin
  Db := TSqliteDb.Create(FPath, True);
  try
    Db.Exec('CREATE TABLE something_else (x INTEGER)');
  finally
    Db.Free;
  end;
  try
    TStore.OpenExisting(FPath).Free;
    Fail('Another program''s SQLite file should be rejected');
  except
    on EStoreNotANotebook do
      ; // expected
  end;
end;

procedure TStoreTest.TestNewerFormatRejected;
var
  Db: TSqliteDb;
begin
  CreateEmptyNotebook;
  Db := TSqliteDb.Create(FPath, False);
  try
    Db.Exec(Format('PRAGMA user_version=%d', [StoreFormatVersion + 1]));
  finally
    Db.Free;
  end;
  try
    TStore.OpenExisting(FPath).Free;
    Fail('A newer format should be rejected');
  except
    on EStoreFormatTooNew do
      ; // expected
  end;
end;

procedure TStoreTest.TestKeySlotRoundTrip;
var
  Store: TStore;
  Slot: TKeySlotRecord;
  Slots: TKeySlotRecords;
begin
  Slot.SlotId := 3;
  Slot.Kind := SlotKindRecovery;
  Slot.KdfParams := 'argon2id;v=19;m=1024;t=1;p=1';
  Slot.Salt := TBytes.Create(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16);
  Slot.WrappedMasterKey := TBytes.Create(200, 201, 202);
  Slot.SealedLabel := nil;  // zero-length blob must round-trip too

  Store := TStore.CreateNew(FPath);
  try
    Store.PutKeySlot(Slot);
    Store.Commit;
  finally
    Store.Free;
  end;

  Store := TStore.OpenExisting(FPath);
  try
    Slots := Store.LoadKeySlots;
  finally
    Store.Free;
  end;
  AssertEquals('One slot', 1, Length(Slots));
  AssertEquals('slot_id', 3, Slots[0].SlotId);
  AssertEquals('kind', SlotKindRecovery, Slots[0].Kind);
  AssertEquals('kdf_params', Slot.KdfParams, Slots[0].KdfParams);
  AssertEquals('salt length', 16, Length(Slots[0].Salt));
  AssertEquals('salt last byte', 16, Slots[0].Salt[15]);
  AssertEquals('wrapped key length', 3, Length(Slots[0].WrappedMasterKey));
  AssertEquals('wrapped key byte', 202, Slots[0].WrappedMasterKey[2]);
  AssertEquals('empty label', 0, Length(Slots[0].SealedLabel));
end;

procedure TStoreTest.TestSlotIdOutOfRangeRejected;
var
  Store: TStore;
  Slot: TKeySlotRecord;
begin
  Slot.SlotId := MaxKeySlots + 1;
  Slot.Kind := SlotKindPassword;
  Slot.KdfParams := 'x';
  Slot.Salt := TBytes.Create(1);
  Slot.WrappedMasterKey := TBytes.Create(1);
  Slot.SealedLabel := TBytes.Create(1);
  Store := TStore.CreateNew(FPath);
  try
    try
      Store.PutKeySlot(Slot);
      Fail('Slot 9 should violate the CHECK constraint');
    except
      on ESqliteError do
        ; // expected
    end;
    Store.Rollback;
  finally
    Store.Free;
  end;
end;

procedure TStoreTest.TestSecondOpenIsLocked;
var
  First: TStore;
begin
  CreateEmptyNotebook;
  First := TStore.OpenExisting(FPath);
  try
    try
      TStore.OpenExisting(FPath).Free;
      Fail('A second open of the same notebook should be refused');
    except
      on EStoreLocked do
        ; // expected
    end;
  finally
    First.Free;
  end;
  // Once the first is closed, it opens again.
  TStore.OpenExisting(FPath).Free;
end;

initialization
  RegisterTest(TStoreTest);

end.
