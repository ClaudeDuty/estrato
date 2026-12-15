unit uStore;

{ The .estrato file: a single SQLite database. See docs/FORMAT.md.

  - SQLite header: application_id = StoreApplicationId,
    user_version = format version.
  - meta(key, value): plain-text settings that must be readable before
    the notebook is unlocked (format, versions, notebook id, failed
    password attempts). Nothing secret goes here.
  - key_slots (v1): one row per password. The master key and the label are
    stored sealed (nonce || ciphertext || tag, see uCrypto.Seal).
  - objects, commits, refs, drafts, activity_log, search_history (v2):
    notebook content and history, every payload sealed.

  Older files are opened as they are and upgraded with MigrateToCurrent,
  which the vault calls only after a successful unlock.

  This unit knows nothing about keys; uVault does the cryptography. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uSqlite;

const
  StoreApplicationId = $45535452;  // 'ESTR'
  StoreFormatVersion = 3;   // the version this build writes
  StoreOldestVersion = 1;   // the oldest version it can migrate from
  StoreFormatName = 'estrato';
  MaxKeySlots = 8;

  // meta keys
  MetaFormat = 'format';
  MetaFormatVersion = 'format_version';
  MetaCipher = 'cipher';
  MetaKdf = 'kdf';
  MetaNotebookId = 'notebook_id';
  MetaFailedAttempts = 'failed_attempts';
  MetaLastFailedAt = 'last_failed_at';
  MetaLastSlot = 'last_slot';

  // key_slots.kind (stored in clear: reveals whether a recovery key exists)
  SlotKindPassword = 'password';
  SlotKindRecovery = 'recovery';

type
  EStoreError = class(Exception);
  EStoreNotANotebook = class(EStoreError);
  EStoreFormatTooNew = class(EStoreError);
  EStoreAlreadyExists = class(EStoreError);
  { The notebook is open in another window or program (decision O). }
  EStoreLocked = class(EStoreError);

  TKeySlotRecord = record
    SlotId: Integer;
    Kind: string;            // SlotKindPassword or SlotKindRecovery
    KdfParams: string;       // text form, see uVault.FormatKdfParams
    Salt: TBytes;
    WrappedMasterKey: TBytes; // sealed
    SealedLabel: TBytes;      // sealed
  end;
  TKeySlotRecords = array of TKeySlotRecord;

  TBytesArray = array of TBytes;
  TInt64Array = array of Int64;
  // TStringArray comes from SysUtils.

  { A row of activity_log or search_history. }
  TSeqPayload = record
    Seq: Int64;
    Payload: TBytes;  // sealed
  end;
  TSeqPayloadArray = array of TSeqPayload;
  TSeqTable = (stActivityLog, stSearchHistory);

  TCommitRecord = record
    Seq: Int64;
    Hash: TBytes;
    ParentHash: TBytes;  // nil for the first commit
    TreeId: TBytes;
    Payload: TBytes;     // sealed
  end;

  TStore = class
  private
    FDb: TSqliteDb;
    FFileName: string;
    FFormatVersion: Integer;
    procedure ApplyConnectionPragmas;
    procedure CreateSchema;
    procedure CreateTablesV1;
    procedure CreateTablesV2;
    procedure CheckFormat;
    function FreeBackupName(FromVersion: Integer): string;
  public
    { Internal: opens the SQLite file without any checks. Use CreateNew or
      OpenExisting instead. }
    constructor CreateInternal(const AFileName: string; CreateFile: Boolean);
    { Creates a new notebook file and leaves a write transaction OPEN, so
      the caller can add the first key slot atomically. Call Commit.
      Raises EStoreAlreadyExists if the file exists. }
    class function CreateNew(const AFileName: string): TStore;
    { Opens an existing notebook file and checks its format. }
    class function OpenExisting(const AFileName: string): TStore;
    destructor Destroy; override;

    procedure BeginWrite;
    procedure Commit;
    procedure Rollback;

    function GetMeta(const Key: string; const Default: string = ''): string;
    procedure SetMeta(const Key, Value: string);

    function LoadKeySlots: TKeySlotRecords;
    procedure PutKeySlot(const Slot: TKeySlotRecord);
    procedure DeleteKeySlot(SlotId: Integer);

    { True when the file is older than StoreFormatVersion. }
    function NeedsMigration: Boolean;
    { Copies the file to "<name>.v<old>-backup" (VACUUM INTO; still fully
      encrypted), then upgrades it to StoreFormatVersion in one
      transaction. Returns the backup path, or '' when nothing was done. }
    function MigrateToCurrent: string;

    { RF52 (phase 6): a consistent copy of the whole file at Target
      (VACUUM INTO: as encrypted as the original, no key needed). The copy
      is then opened and checked (quick_check, application_id, version);
      a copy that fails is deleted. Raises EStoreAlreadyExists when Target
      exists, EStoreError when the copy fails its check. }
    procedure BackupTo(const Target: string);
    { The notebook_id of the notebook file FileName, read without locking
      it; '' when the file is not a readable Estrato notebook. }
    class function PeekNotebookId(const AFileName: string): string;

    { Objects (v2): content-addressed, sealed payloads. PutObject ignores
      an id that already exists (deduplication). }
    procedure PutObject(const Id, Payload: TBytes);
    function GetObject(const Id: TBytes; out Payload: TBytes): Boolean;
    function HasObject(const Id: TBytes): Boolean;
    function ObjectCount: Integer;

    { Commits (v2). }
    procedure InsertCommit(const Rec: TCommitRecord);
    function GetCommitByHash(const Hash: TBytes; out Rec: TCommitRecord): Boolean;
    function GetCommitBySeq(Seq: Int64; out Rec: TCommitRecord): Boolean;
    { 0 when there are no commits. }
    function LastCommitSeq: Int64;
    function CommitCount: Integer;

    { All object ids and commit seqs, for integrity checks. }
    function ObjectIds: TBytesArray;
    function CommitSeqs: TInt64Array;

    { activity_log and search_history (v2): append-only sealed rows. The
      caller seals with an AAD that includes the seq, so it reads
      LastSeqRow and inserts LastSeqRow + 1 inside one transaction.
      ReplaceSeqRow is for rekey only. }
    function LastSeqRow(Table: TSeqTable): Int64;
    procedure InsertSeqRow(Table: TSeqTable; Seq: Int64; const Payload: TBytes);
    function LoadSeqRows(Table: TSeqTable): TSeqPayloadArray;
    procedure ReplaceSeqRow(Table: TSeqTable; Seq: Int64; const Payload: TBytes);
    { search_history only (decision BP): search terms are not versioned
      content, so old ones are dropped and the history can be cleared.
      The activity log is never deleted (CONTRIBUTING.md, rule 6). }
    procedure DeleteSearchRow(Seq: Int64);

    { Rekey only: replace all objects and the whole commit chain. Must run
      inside the caller's transaction. }
    procedure DeleteAllObjects;
    procedure DeleteAllCommits;

    function InTransaction: Boolean;

    { Drafts (v2): at most one per page, overwritten on each save. }
    procedure PutDraft(const PageId: string; const Payload: TBytes);
    function GetDraft(const PageId: string; out Payload: TBytes): Boolean;
    procedure DeleteDraft(const PageId: string);
    function DraftPageIds: TStringArray;

    { Refs (v2): HEAD and, later, tags. }
    function GetRef(const Name: string; out Hash: TBytes): Boolean;
    procedure SetRef(const Name: string; const Hash: TBytes);

    property FileName: string read FFileName;
    { Format version of the file as it is now on disk. }
    property FormatVersion: Integer read FFormatVersion;
    { Exposed for tests and for later phases of the store. }
    property Db: TSqliteDb read FDb;
  end;

{ A new random UUID in lowercase, without braces. }
function NewUuid: string;

implementation

resourcestring
  SFileExists = 'A file named "%s" already exists.';
  SFileNotFound = 'The file "%s" was not found.';
  SNotANotebook = 'The file "%s" is not an Estrato notebook.';
  SLocked = 'The notebook "%s" is already open in another window or program.';
  SFormatTooNew = 'The notebook "%s" uses format version %d, but this version of ' +
    'Estrato only reads up to version %d. Please update Estrato.';
  SBackupCheckFailed = 'The backup copy "%s" could not be checked, so it was deleted.';

function NewUuid: string;
var
  G: TGUID;
begin
  CreateGUID(G);
  Result := LowerCase(Copy(GUIDToString(G), 2, 36));
end;

{ TStore }

constructor TStore.CreateInternal(const AFileName: string; CreateFile: Boolean);
begin
  inherited Create;
  FFileName := AFileName;
  FDb := TSqliteDb.Create(AFileName, CreateFile);
end;

destructor TStore.Destroy;
begin
  FDb.Free;
  inherited Destroy;
end;

function IsBusyError(E: ESqliteError): Boolean;
begin
  // SQLITE_BUSY (5) or SQLITE_LOCKED (6), with or without extended codes.
  Result := (E.Code and $FF) in [5, 6];
end;

procedure TStore.ApplyConnectionPragmas;
begin
  try
    FDb.Exec('PRAGMA busy_timeout=1000');
    // Decision O: hold an exclusive lock for as long as the notebook is
    // open, so a second window or program cannot open it at the same time.
    FDb.Exec('PRAGMA locking_mode=EXCLUSIVE');
    // A single file on disk: no WAL side files.
    FDb.Exec('PRAGMA journal_mode=DELETE');
    // Overwrite deleted content with zeros.
    FDb.Exec('PRAGMA secure_delete=ON');
    FDb.Exec('PRAGMA foreign_keys=ON');
    // Take the exclusive lock now (it is kept after COMMIT in this mode).
    FDb.Exec('BEGIN EXCLUSIVE');
    FDb.Exec('COMMIT');
  except
    on E: ESqliteError do
      if IsBusyError(E) then
        raise EStoreLocked.CreateFmt(SLocked, [FFileName])
      else
        raise;
  end;
end;

procedure TStore.CreateTablesV1;
begin
  FDb.Exec(
    'CREATE TABLE meta (' +
    '  key TEXT PRIMARY KEY NOT NULL,' +
    '  value TEXT NOT NULL)');
  FDb.Exec(Format(
    'CREATE TABLE key_slots (' +
    '  slot_id INTEGER PRIMARY KEY CHECK (slot_id BETWEEN 1 AND %d),' +
    '  kind TEXT NOT NULL CHECK (kind IN (''password'', ''recovery'')),' +
    '  kdf_params TEXT NOT NULL,' +
    '  salt BLOB NOT NULL,' +
    '  wrapped_master_key BLOB NOT NULL,' +
    '  label BLOB NOT NULL)', [MaxKeySlots]));
end;

procedure TStore.CreateTablesV2;
begin
  // Content-addressed objects (page text, titles, trees). The kind is not
  // stored: it is part of the AAD and known from whoever references the id.
  FDb.Exec(
    'CREATE TABLE objects (' +
    '  id BLOB PRIMARY KEY NOT NULL,' +
    '  payload BLOB NOT NULL)');
  // Linear, hash-chained history. parent_hash is NULL for the first commit.
  FDb.Exec(
    'CREATE TABLE commits (' +
    '  seq INTEGER PRIMARY KEY NOT NULL,' +
    '  hash BLOB NOT NULL UNIQUE,' +
    '  parent_hash BLOB,' +
    '  tree_id BLOB NOT NULL,' +
    '  payload BLOB NOT NULL)');
  FDb.Exec(
    'CREATE TABLE refs (' +
    '  name TEXT PRIMARY KEY NOT NULL,' +
    '  hash BLOB NOT NULL)');
  FDb.Exec(
    'CREATE TABLE drafts (' +
    '  page_id TEXT PRIMARY KEY NOT NULL,' +
    '  payload BLOB NOT NULL)');
  FDb.Exec(
    'CREATE TABLE activity_log (' +
    '  seq INTEGER PRIMARY KEY NOT NULL,' +
    '  payload BLOB NOT NULL)');
  FDb.Exec(
    'CREATE TABLE search_history (' +
    '  seq INTEGER PRIMARY KEY NOT NULL,' +
    '  payload BLOB NOT NULL)');
end;

procedure TStore.CreateSchema;
begin
  FDb.Exec(Format('PRAGMA application_id=%d', [StoreApplicationId]));
  FDb.Exec(Format('PRAGMA user_version=%d', [StoreFormatVersion]));
  CreateTablesV1;
  CreateTablesV2;
  SetMeta(MetaFormat, StoreFormatName);
  SetMeta(MetaFormatVersion, IntToStr(StoreFormatVersion));
  SetMeta(MetaCipher, 'AES-256-GCM');
  SetMeta(MetaKdf, 'Argon2id');
  SetMeta(MetaNotebookId, NewUuid);
  SetMeta(MetaFailedAttempts, '0');
  SetMeta(MetaLastFailedAt, '');
  SetMeta(MetaLastSlot, '0');
end;

procedure TStore.CheckFormat;
var
  AppId, Version: Int64;
begin
  try
    AppId := FDb.QueryInt('PRAGMA application_id');
    Version := FDb.QueryInt('PRAGMA user_version');
  except
    on E: ESqliteError do
      if IsBusyError(E) then
        raise EStoreLocked.CreateFmt(SLocked, [FFileName])
      else  // e.g. SQLITE_NOTADB for a file that is not SQLite
        raise EStoreNotANotebook.CreateFmt(SNotANotebook, [FFileName]);
  end;
  if (AppId <> StoreApplicationId) or (Version < StoreOldestVersion) then
    raise EStoreNotANotebook.CreateFmt(SNotANotebook, [FFileName]);
  if Version > StoreFormatVersion then
    raise EStoreFormatTooNew.CreateFmt(SFormatTooNew,
      [FFileName, Version, StoreFormatVersion]);
  if GetMeta(MetaFormat) <> StoreFormatName then
    raise EStoreNotANotebook.CreateFmt(SNotANotebook, [FFileName]);
  FFormatVersion := Version;
end;

function TStore.NeedsMigration: Boolean;
begin
  Result := FFormatVersion < StoreFormatVersion;
end;

function TStore.FreeBackupName(FromVersion: Integer): string;
var
  N: Integer;
begin
  Result := Format('%s.v%d-backup', [FFileName, FromVersion]);
  N := 2;
  while FileExists(Result) do
  begin
    Result := Format('%s.v%d-backup-%d', [FFileName, FromVersion, N]);
    Inc(N);
  end;
end;

procedure TStore.BackupTo(const Target: string);
var
  Check: TSqliteDb;
  Ok: Boolean;
begin
  if FileExists(Target) then
    raise EStoreAlreadyExists.CreateFmt(SFileExists, [Target]);
  FDb.Exec('VACUUM INTO ''' + StringReplace(Target, '''', '''''',
    [rfReplaceAll]) + '''');
  Ok := False;
  try
    Check := TSqliteDb.Create(Target, False);
    try
      Ok := (Check.QueryText('PRAGMA quick_check') = 'ok') and
        (Check.QueryInt('PRAGMA application_id') = StoreApplicationId) and
        (Check.QueryInt('PRAGMA user_version') = FFormatVersion);
    finally
      Check.Free;
    end;
  except
    on ESqliteError do
      Ok := False;
  end;
  if not Ok then
  begin
    DeleteFile(Target);
    raise EStoreError.CreateFmt(SBackupCheckFailed, [Target]);
  end;
end;

class function TStore.PeekNotebookId(const AFileName: string): string;
var
  PeekDb: TSqliteDb;
  Stmt: TSqliteStatement;
begin
  Result := '';
  if not FileExists(AFileName) then
    Exit;
  try
    PeekDb := TSqliteDb.Create(AFileName, False);
    try
      if PeekDb.QueryInt('PRAGMA application_id') <> StoreApplicationId then
        Exit;
      Stmt := PeekDb.Prepare('SELECT value FROM meta WHERE key = ?');
      try
        Stmt.BindText(1, MetaNotebookId);
        if Stmt.Step then
          Result := Stmt.ColumnText(0);
      finally
        Stmt.Free;
      end;
    finally
      PeekDb.Free;
    end;
  except
    on ESqliteError do
      Result := '';
  end;
end;

function TStore.MigrateToCurrent: string;
var
  Version: Integer;
begin
  Result := '';
  if not NeedsMigration then
    Exit;

  // 1. A consistent copy of the file as it is (VACUUM INTO cannot run
  //    inside a transaction). It is as encrypted as the original.
  Result := FreeBackupName(FFormatVersion);
  FDb.Exec('VACUUM INTO ''' + StringReplace(Result, '''', '''''',
    [rfReplaceAll]) + '''');

  // 2. All steps in one transaction: either fully upgraded or untouched.
  FDb.BeginWrite;
  try
    for Version := FFormatVersion + 1 to StoreFormatVersion do
      case Version of
        2: CreateTablesV2;
        3: ;  // new commit kinds and a log event only (FORMAT.md, version 3)
      end;
    FDb.Exec(Format('PRAGMA user_version=%d', [StoreFormatVersion]));
    SetMeta(MetaFormatVersion, IntToStr(StoreFormatVersion));
    FDb.Commit;
  except
    FDb.Rollback;
    raise;
  end;
  FFormatVersion := StoreFormatVersion;
end;

procedure TStore.PutObject(const Id, Payload: TBytes);
var
  Stmt: TSqliteStatement;
begin
  Stmt := FDb.Prepare('INSERT OR IGNORE INTO objects (id, payload) VALUES (?, ?)');
  try
    Stmt.BindBlob(1, Id);
    Stmt.BindBlob(2, Payload);
    Stmt.Execute;
  finally
    Stmt.Free;
  end;
end;

function TStore.GetObject(const Id: TBytes; out Payload: TBytes): Boolean;
var
  Stmt: TSqliteStatement;
begin
  Payload := nil;
  Stmt := FDb.Prepare('SELECT payload FROM objects WHERE id = ?');
  try
    Stmt.BindBlob(1, Id);
    Result := Stmt.Step;
    if Result then
      Payload := Stmt.ColumnBlob(0);
  finally
    Stmt.Free;
  end;
end;

function TStore.HasObject(const Id: TBytes): Boolean;
var
  Stmt: TSqliteStatement;
begin
  Stmt := FDb.Prepare('SELECT 1 FROM objects WHERE id = ?');
  try
    Stmt.BindBlob(1, Id);
    Result := Stmt.Step;
  finally
    Stmt.Free;
  end;
end;

function TStore.ObjectCount: Integer;
begin
  Result := FDb.QueryInt('SELECT COUNT(*) FROM objects');
end;

procedure TStore.InsertCommit(const Rec: TCommitRecord);
var
  Stmt: TSqliteStatement;
begin
  Stmt := FDb.Prepare(
    'INSERT INTO commits (seq, hash, parent_hash, tree_id, payload) ' +
    'VALUES (?, ?, ?, ?, ?)');
  try
    Stmt.BindInt(1, Rec.Seq);
    Stmt.BindBlob(2, Rec.Hash);
    if Length(Rec.ParentHash) = 0 then
      Stmt.BindNull(3)
    else
      Stmt.BindBlob(3, Rec.ParentHash);
    Stmt.BindBlob(4, Rec.TreeId);
    Stmt.BindBlob(5, Rec.Payload);
    Stmt.Execute;
  finally
    Stmt.Free;
  end;
end;

function ReadCommitRow(Stmt: TSqliteStatement; out Rec: TCommitRecord): Boolean;
begin
  Result := Stmt.Step;
  if not Result then
  begin
    Rec := Default(TCommitRecord);
    Exit;
  end;
  Rec.Seq := Stmt.ColumnInt(0);
  Rec.Hash := Stmt.ColumnBlob(1);
  if Stmt.ColumnIsNull(2) then
    Rec.ParentHash := nil
  else
    Rec.ParentHash := Stmt.ColumnBlob(2);
  Rec.TreeId := Stmt.ColumnBlob(3);
  Rec.Payload := Stmt.ColumnBlob(4);
end;

function TStore.GetCommitByHash(const Hash: TBytes; out Rec: TCommitRecord): Boolean;
var
  Stmt: TSqliteStatement;
begin
  Stmt := FDb.Prepare(
    'SELECT seq, hash, parent_hash, tree_id, payload FROM commits WHERE hash = ?');
  try
    Stmt.BindBlob(1, Hash);
    Result := ReadCommitRow(Stmt, Rec);
  finally
    Stmt.Free;
  end;
end;

function TStore.GetCommitBySeq(Seq: Int64; out Rec: TCommitRecord): Boolean;
var
  Stmt: TSqliteStatement;
begin
  Stmt := FDb.Prepare(
    'SELECT seq, hash, parent_hash, tree_id, payload FROM commits WHERE seq = ?');
  try
    Stmt.BindInt(1, Seq);
    Result := ReadCommitRow(Stmt, Rec);
  finally
    Stmt.Free;
  end;
end;

function TStore.LastCommitSeq: Int64;
begin
  Result := FDb.QueryInt('SELECT COALESCE(MAX(seq), 0) FROM commits');
end;

function TStore.CommitCount: Integer;
begin
  Result := FDb.QueryInt('SELECT COUNT(*) FROM commits');
end;

function TStore.ObjectIds: TBytesArray;
var
  Stmt: TSqliteStatement;
  N: Integer;
begin
  Result := nil;
  N := 0;
  Stmt := FDb.Prepare('SELECT id FROM objects');
  try
    while Stmt.Step do
    begin
      SetLength(Result, N + 1);
      Result[N] := Stmt.ColumnBlob(0);
      Inc(N);
    end;
  finally
    Stmt.Free;
  end;
end;

function TStore.CommitSeqs: TInt64Array;
var
  Stmt: TSqliteStatement;
  N: Integer;
begin
  Result := nil;
  N := 0;
  Stmt := FDb.Prepare('SELECT seq FROM commits ORDER BY seq');
  try
    while Stmt.Step do
    begin
      SetLength(Result, N + 1);
      Result[N] := Stmt.ColumnInt(0);
      Inc(N);
    end;
  finally
    Stmt.Free;
  end;
end;

const
  SeqTableNames: array[TSeqTable] of string = ('activity_log', 'search_history');

function TStore.LastSeqRow(Table: TSeqTable): Int64;
begin
  Result := FDb.QueryInt('SELECT COALESCE(MAX(seq), 0) FROM ' + SeqTableNames[Table]);
end;

procedure TStore.InsertSeqRow(Table: TSeqTable; Seq: Int64; const Payload: TBytes);
var
  Stmt: TSqliteStatement;
begin
  Stmt := FDb.Prepare('INSERT INTO ' + SeqTableNames[Table] +
    ' (seq, payload) VALUES (?, ?)');
  try
    Stmt.BindInt(1, Seq);
    Stmt.BindBlob(2, Payload);
    Stmt.Execute;
  finally
    Stmt.Free;
  end;
end;

function TStore.LoadSeqRows(Table: TSeqTable): TSeqPayloadArray;
var
  Stmt: TSqliteStatement;
  N: Integer;
begin
  Result := nil;
  N := 0;
  Stmt := FDb.Prepare('SELECT seq, payload FROM ' + SeqTableNames[Table] +
    ' ORDER BY seq');
  try
    while Stmt.Step do
    begin
      SetLength(Result, N + 1);
      Result[N].Seq := Stmt.ColumnInt(0);
      Result[N].Payload := Stmt.ColumnBlob(1);
      Inc(N);
    end;
  finally
    Stmt.Free;
  end;
end;

procedure TStore.ReplaceSeqRow(Table: TSeqTable; Seq: Int64; const Payload: TBytes);
var
  Stmt: TSqliteStatement;
begin
  Stmt := FDb.Prepare('UPDATE ' + SeqTableNames[Table] +
    ' SET payload = ? WHERE seq = ?');
  try
    Stmt.BindBlob(1, Payload);
    Stmt.BindInt(2, Seq);
    Stmt.Execute;
  finally
    Stmt.Free;
  end;
end;

procedure TStore.DeleteSearchRow(Seq: Int64);
var
  Stmt: TSqliteStatement;
begin
  Stmt := FDb.Prepare('DELETE FROM search_history WHERE seq = ?');
  try
    Stmt.BindInt(1, Seq);
    Stmt.Execute;
  finally
    Stmt.Free;
  end;
end;

procedure TStore.DeleteAllObjects;
begin
  FDb.Exec('DELETE FROM objects');
end;

procedure TStore.DeleteAllCommits;
begin
  FDb.Exec('DELETE FROM commits');
end;

function TStore.InTransaction: Boolean;
begin
  Result := FDb.InTransaction;
end;

procedure TStore.PutDraft(const PageId: string; const Payload: TBytes);
var
  Stmt: TSqliteStatement;
begin
  Stmt := FDb.Prepare('INSERT OR REPLACE INTO drafts (page_id, payload) VALUES (?, ?)');
  try
    Stmt.BindText(1, PageId);
    Stmt.BindBlob(2, Payload);
    Stmt.Execute;
  finally
    Stmt.Free;
  end;
end;

function TStore.GetDraft(const PageId: string; out Payload: TBytes): Boolean;
var
  Stmt: TSqliteStatement;
begin
  Payload := nil;
  Stmt := FDb.Prepare('SELECT payload FROM drafts WHERE page_id = ?');
  try
    Stmt.BindText(1, PageId);
    Result := Stmt.Step;
    if Result then
      Payload := Stmt.ColumnBlob(0);
  finally
    Stmt.Free;
  end;
end;

procedure TStore.DeleteDraft(const PageId: string);
var
  Stmt: TSqliteStatement;
begin
  Stmt := FDb.Prepare('DELETE FROM drafts WHERE page_id = ?');
  try
    Stmt.BindText(1, PageId);
    Stmt.Execute;
  finally
    Stmt.Free;
  end;
end;

function TStore.DraftPageIds: TStringArray;
var
  Stmt: TSqliteStatement;
  N: Integer;
begin
  Result := nil;
  N := 0;
  Stmt := FDb.Prepare('SELECT page_id FROM drafts ORDER BY page_id');
  try
    while Stmt.Step do
    begin
      SetLength(Result, N + 1);
      Result[N] := Stmt.ColumnText(0);
      Inc(N);
    end;
  finally
    Stmt.Free;
  end;
end;

function TStore.GetRef(const Name: string; out Hash: TBytes): Boolean;
var
  Stmt: TSqliteStatement;
begin
  Hash := nil;
  Stmt := FDb.Prepare('SELECT hash FROM refs WHERE name = ?');
  try
    Stmt.BindText(1, Name);
    Result := Stmt.Step;
    if Result then
      Hash := Stmt.ColumnBlob(0);
  finally
    Stmt.Free;
  end;
end;

procedure TStore.SetRef(const Name: string; const Hash: TBytes);
var
  Stmt: TSqliteStatement;
begin
  Stmt := FDb.Prepare('INSERT OR REPLACE INTO refs (name, hash) VALUES (?, ?)');
  try
    Stmt.BindText(1, Name);
    Stmt.BindBlob(2, Hash);
    Stmt.Execute;
  finally
    Stmt.Free;
  end;
end;

class function TStore.CreateNew(const AFileName: string): TStore;
begin
  if FileExists(AFileName) then
    raise EStoreAlreadyExists.CreateFmt(SFileExists, [AFileName]);
  Result := TStore.CreateInternal(AFileName, True);
  try
    Result.ApplyConnectionPragmas;
    Result.BeginWrite;
    Result.CreateSchema;
    Result.FFormatVersion := StoreFormatVersion;
  except
    Result.Free;
    DeleteFile(AFileName);
    raise;
  end;
end;

class function TStore.OpenExisting(const AFileName: string): TStore;
begin
  if not FileExists(AFileName) then
    raise EStoreError.CreateFmt(SFileNotFound, [AFileName]);
  Result := TStore.CreateInternal(AFileName, False);
  try
    Result.CheckFormat;
    Result.ApplyConnectionPragmas;
  except
    Result.Free;
    raise;
  end;
end;

procedure TStore.BeginWrite;
begin
  FDb.BeginWrite;
end;

procedure TStore.Commit;
begin
  FDb.Commit;
end;

procedure TStore.Rollback;
begin
  FDb.Rollback;
end;

function TStore.GetMeta(const Key: string; const Default: string): string;
var
  Stmt: TSqliteStatement;
begin
  Stmt := FDb.Prepare('SELECT value FROM meta WHERE key = ?');
  try
    Stmt.BindText(1, Key);
    if Stmt.Step then
      Result := Stmt.ColumnText(0)
    else
      Result := Default;
  finally
    Stmt.Free;
  end;
end;

procedure TStore.SetMeta(const Key, Value: string);
var
  Stmt: TSqliteStatement;
begin
  Stmt := FDb.Prepare('INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)');
  try
    Stmt.BindText(1, Key);
    Stmt.BindText(2, Value);
    Stmt.Execute;
  finally
    Stmt.Free;
  end;
end;

function TStore.LoadKeySlots: TKeySlotRecords;
var
  Stmt: TSqliteStatement;
  N: Integer;
begin
  Result := nil;
  Stmt := FDb.Prepare(
    'SELECT slot_id, kind, kdf_params, salt, wrapped_master_key, label ' +
    'FROM key_slots ORDER BY slot_id');
  try
    N := 0;
    while Stmt.Step do
    begin
      SetLength(Result, N + 1);
      Result[N].SlotId := Stmt.ColumnInt(0);
      Result[N].Kind := Stmt.ColumnText(1);
      Result[N].KdfParams := Stmt.ColumnText(2);
      Result[N].Salt := Stmt.ColumnBlob(3);
      Result[N].WrappedMasterKey := Stmt.ColumnBlob(4);
      Result[N].SealedLabel := Stmt.ColumnBlob(5);
      Inc(N);
    end;
  finally
    Stmt.Free;
  end;
end;

procedure TStore.PutKeySlot(const Slot: TKeySlotRecord);
var
  Stmt: TSqliteStatement;
begin
  Stmt := FDb.Prepare(
    'INSERT OR REPLACE INTO key_slots ' +
    '(slot_id, kind, kdf_params, salt, wrapped_master_key, label) ' +
    'VALUES (?, ?, ?, ?, ?, ?)');
  try
    Stmt.BindInt(1, Slot.SlotId);
    Stmt.BindText(2, Slot.Kind);
    Stmt.BindText(3, Slot.KdfParams);
    Stmt.BindBlob(4, Slot.Salt);
    Stmt.BindBlob(5, Slot.WrappedMasterKey);
    Stmt.BindBlob(6, Slot.SealedLabel);
    Stmt.Execute;
  finally
    Stmt.Free;
  end;
end;

procedure TStore.DeleteKeySlot(SlotId: Integer);
var
  Stmt: TSqliteStatement;
begin
  Stmt := FDb.Prepare('DELETE FROM key_slots WHERE slot_id = ?');
  try
    Stmt.BindInt(1, SlotId);
    Stmt.Execute;
  finally
    Stmt.Free;
  end;
end;

end.
