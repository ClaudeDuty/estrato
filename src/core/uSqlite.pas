unit uSqlite;

{ Thin wrapper over the SQLite C API (sqlite3dyn, shipped with FPC).

  Only what the store needs: open/close, plain execution, explicit
  transactions and prepared statements with TBytes blobs. Text is UTF-8.
  The library (sqlite3.dll, or libsqlite3.so.0 on Linux) is loaded on
  the first open and released with the last close. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, sqlite3dyn;

type
  ESqliteError = class(Exception)
  private
    FCode: Integer;
  public
    constructor CreateCode(ACode: Integer; const Msg: string);
    property Code: Integer read FCode;
  end;

  TSqliteDb = class;

  TSqliteStatement = class
  private
    FDb: TSqliteDb;
    FStmt: psqlite3_stmt;
    procedure Check(Res: Integer);
  public
    constructor Create(ADb: TSqliteDb; const Sql: string);
    destructor Destroy; override;
    { Parameters are 1-based, as in SQLite. }
    procedure BindText(Index: Integer; const Value: string);
    procedure BindBlob(Index: Integer; const Value: TBytes);
    procedure BindInt(Index: Integer; Value: Int64);
    procedure BindNull(Index: Integer);
    { True when a row is available; False when done. }
    function Step: Boolean;
    { Runs a statement that returns no rows. }
    procedure Execute;
    procedure Reset;
    { Columns are 0-based, as in SQLite. }
    function ColumnText(Index: Integer): string;
    function ColumnBlob(Index: Integer): TBytes;
    function ColumnInt(Index: Integer): Int64;
    function ColumnIsNull(Index: Integer): Boolean;
  end;

  TSqliteDb = class
  private
    FHandle: psqlite3;
    FLibraryLoaded: Boolean;
    FInTransaction: Boolean;
    function ErrorMessage: string;
  public
    { Opens an existing file, or creates it when CreateIfMissing is True. }
    constructor Create(const FileName: string; CreateIfMissing: Boolean);
    destructor Destroy; override;
    procedure Exec(const Sql: string);
    function Prepare(const Sql: string): TSqliteStatement;
    { Single-value helpers for PRAGMAs and simple lookups. }
    function QueryInt(const Sql: string): Int64;
    function QueryText(const Sql: string): string;
    { Write transaction (BEGIN IMMEDIATE takes the write lock up front). }
    procedure BeginWrite;
    procedure Commit;
    procedure Rollback;
    property InTransaction: Boolean read FInTransaction;
  end;

implementation

const
  {$IFDEF LINUX}
  // The name in the runtime package; libsqlite3.so is only in the -dev one.
  SqliteLibrary = 'libsqlite3.so.0';
  {$ELSE}
  SqliteLibrary = '';  // the default of sqlite3dyn
  {$ENDIF}

resourcestring
  SSqliteError = 'Database error (%d): %s';
  SSqliteNoRow = 'The query returned no rows.';
  SSqliteCannotOpen = 'The file cannot be opened.';

{ ESqliteError }

constructor ESqliteError.CreateCode(ACode: Integer; const Msg: string);
begin
  inherited CreateFmt(SSqliteError, [ACode, Msg]);
  FCode := ACode;
end;

{ TSqliteDb }

constructor TSqliteDb.Create(const FileName: string; CreateIfMissing: Boolean);
var
  Flags, Res: Integer;
  Utf8Name: UTF8String;
begin
  inherited Create;
  InitializeSQLite(SqliteLibrary);
  FLibraryLoaded := True;
  Flags := SQLITE_OPEN_READWRITE or SQLITE_OPEN_FULLMUTEX;
  if CreateIfMissing then
    Flags := Flags or SQLITE_OPEN_CREATE;
  Utf8Name := UTF8Encode(UnicodeString(FileName));
  Res := sqlite3_open_v2(PAnsiChar(Utf8Name), @FHandle, Flags, nil);
  if Res <> SQLITE_OK then
    raise ESqliteError.CreateCode(Res, ErrorMessage);
  sqlite3_extended_result_codes(FHandle, 1);
end;

destructor TSqliteDb.Destroy;
begin
  if FHandle <> nil then
  begin
    if FInTransaction then
      sqlite3_exec(FHandle, 'ROLLBACK', nil, nil, nil);
    sqlite3_close_v2(FHandle);
    FHandle := nil;
  end;
  if FLibraryLoaded then
    ReleaseSQLite;
  inherited Destroy;
end;

function TSqliteDb.ErrorMessage: string;
begin
  if FHandle = nil then
    Result := SSqliteCannotOpen
  else
    Result := string(UTF8String(sqlite3_errmsg(FHandle)));
end;

procedure TSqliteDb.Exec(const Sql: string);
var
  Res: Integer;
  Utf8Sql: UTF8String;
begin
  Utf8Sql := UTF8String(Sql);
  Res := sqlite3_exec(FHandle, PAnsiChar(Utf8Sql), nil, nil, nil);
  if Res <> SQLITE_OK then
    raise ESqliteError.CreateCode(Res, ErrorMessage);
end;

function TSqliteDb.Prepare(const Sql: string): TSqliteStatement;
begin
  Result := TSqliteStatement.Create(Self, Sql);
end;

function TSqliteDb.QueryInt(const Sql: string): Int64;
var
  Stmt: TSqliteStatement;
begin
  Stmt := Prepare(Sql);
  try
    if not Stmt.Step then
      raise ESqliteError.CreateCode(SQLITE_DONE, SSqliteNoRow);
    Result := Stmt.ColumnInt(0);
  finally
    Stmt.Free;
  end;
end;

function TSqliteDb.QueryText(const Sql: string): string;
var
  Stmt: TSqliteStatement;
begin
  Stmt := Prepare(Sql);
  try
    if not Stmt.Step then
      raise ESqliteError.CreateCode(SQLITE_DONE, SSqliteNoRow);
    Result := Stmt.ColumnText(0);
  finally
    Stmt.Free;
  end;
end;

procedure TSqliteDb.BeginWrite;
begin
  Exec('BEGIN IMMEDIATE');
  FInTransaction := True;
end;

procedure TSqliteDb.Commit;
begin
  Exec('COMMIT');
  FInTransaction := False;
end;

procedure TSqliteDb.Rollback;
begin
  FInTransaction := False;
  Exec('ROLLBACK');
end;

{ TSqliteStatement }

constructor TSqliteStatement.Create(ADb: TSqliteDb; const Sql: string);
var
  Utf8Sql: UTF8String;
begin
  inherited Create;
  FDb := ADb;
  Utf8Sql := UTF8String(Sql);
  Check(sqlite3_prepare_v2(FDb.FHandle, PAnsiChar(Utf8Sql), -1, @FStmt, nil));
end;

destructor TSqliteStatement.Destroy;
begin
  if FStmt <> nil then
    sqlite3_finalize(FStmt);
  inherited Destroy;
end;

procedure TSqliteStatement.Check(Res: Integer);
begin
  if Res <> SQLITE_OK then
    raise ESqliteError.CreateCode(Res, FDb.ErrorMessage);
end;

procedure TSqliteStatement.BindText(Index: Integer; const Value: string);
var
  Utf8Value: UTF8String;
begin
  Utf8Value := UTF8String(Value);
  Check(sqlite3_bind_text(FStmt, Index, PAnsiChar(Utf8Value), Length(Utf8Value),
    sqlite3_destructor_type(SQLITE_TRANSIENT)));
end;

procedure TSqliteStatement.BindBlob(Index: Integer; const Value: TBytes);
begin
  if Length(Value) = 0 then
    // A zero-length blob, not NULL.
    Check(sqlite3_bind_blob(FStmt, Index, Pointer(1), 0,
      sqlite3_destructor_type(SQLITE_STATIC)))
  else
    Check(sqlite3_bind_blob(FStmt, Index, @Value[0], Length(Value),
      sqlite3_destructor_type(SQLITE_TRANSIENT)));
end;

procedure TSqliteStatement.BindInt(Index: Integer; Value: Int64);
begin
  Check(sqlite3_bind_int64(FStmt, Index, Value));
end;

procedure TSqliteStatement.BindNull(Index: Integer);
begin
  Check(sqlite3_bind_null(FStmt, Index));
end;

function TSqliteStatement.Step: Boolean;
var
  Res: Integer;
begin
  Res := sqlite3_step(FStmt);
  case Res of
    SQLITE_ROW: Result := True;
    SQLITE_DONE: Result := False;
  else
    raise ESqliteError.CreateCode(Res, FDb.ErrorMessage);
  end;
end;

procedure TSqliteStatement.Execute;
begin
  while Step do
    ;
end;

procedure TSqliteStatement.Reset;
begin
  sqlite3_reset(FStmt);
end;

function TSqliteStatement.ColumnText(Index: Integer): string;
var
  P: PAnsiChar;
  Utf8Value: UTF8String;
begin
  P := sqlite3_column_text(FStmt, Index);
  if P = nil then
    Exit('');
  SetString(Utf8Value, P, sqlite3_column_bytes(FStmt, Index));
  Result := string(Utf8Value);
end;

function TSqliteStatement.ColumnBlob(Index: Integer): TBytes;
var
  P: Pointer;
  Len: Integer;
begin
  Result := nil;
  P := sqlite3_column_blob(FStmt, Index);
  Len := sqlite3_column_bytes(FStmt, Index);
  if (P = nil) or (Len <= 0) then
    Exit;
  SetLength(Result, Len);
  Move(P^, Result[0], Len);
end;

function TSqliteStatement.ColumnInt(Index: Integer): Int64;
begin
  Result := sqlite3_column_int64(FStmt, Index);
end;

function TSqliteStatement.ColumnIsNull(Index: Integer): Boolean;
begin
  Result := sqlite3_column_type(FStmt, Index) = SQLITE_NULL;
end;

end.
