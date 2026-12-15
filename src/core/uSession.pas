unit uSession;

{ An open notebook, as the interface and estrato-cli use it (decision Y).

  Bundles the vault, repository, drafts and activity log, and writes the
  activity records itself (RF70), so no caller can forget one:
  - opening records "open", plus the wrong passwords since the last open
    (RF73) and any format migration;
  - every commit records "commit" inside the commit's own transaction;
  - lock, unlock, edit begin/end, password operations, rekey and verify
    are recorded by the methods below. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uCrypto, uVault, uRepo, uDrafts, uActivityLog, uVerify, uSearchHistory,
  uBackup;

type
  TSession = class
  private
    FVault: TVault;
    FRepo: TRepository;
    FDrafts: TDrafts;
    FLog: TActivityLog;
    FSearchHistory: TSearchHistory;
    procedure CommitLogged(const Info: TCommitInfo);
    procedure RecordUnlock(IsOpen: Boolean);
  public
    { Internal: wraps an unlocked vault and takes ownership of it. Use Open
      or CreateNew instead. }
    constructor CreateFor(AVault: TVault);
    { Opens and unlocks; records the opening. Raises like TVault.OpenNotebook
      and EStoreLocked when the notebook is open elsewhere. }
    class function Open(const FileName: string; const Password: TBytes): TSession;
    class function CreateNew(const FileName: string; const Password: TBytes;
      const SlotLabel: string; const Kdf: TKdfParams): TSession;
    destructor Destroy; override;

    { RF03. Auto = locked by inactivity, minimizing or suspend. }
    procedure Lock(Auto: Boolean);
    procedure Unlock(const Password: TBytes);
    function IsLocked: Boolean;

    { RF24/RF25: the interface calls these when the edit mode starts and
      ends. Outcome: 'committed', 'draft' or 'discarded'. }
    procedure BeginEdit(const PageId: string);
    procedure EndEdit(const PageId, Outcome: string);

    { Ways to leave the edit mode (RF25, RF26), each recorded with EndEdit.
      CommitEdit: new version and no draft left; True when a version was
      made. An unchanged text makes no version, drops the draft and is
      recorded as 'discarded'. }
    function CommitEdit(const PageId, Text: string; const Message: string = ''): Boolean;
    { Keeps the text as the page's draft, without a version. }
    procedure KeepDraft(const PageId, Text: string);
    { Drops the page's draft, if any. }
    procedure DiscardEdit(const PageId: string);

    { Password operations, recorded. }
    { Returns the number of the slot whose password changed. }
    function ChangePassword(const CurrentPassword, NewPassword: TBytes;
      const Kdf: TKdfParams): Integer;
    function AddSlot(const AuthPassword, NewPassword: TBytes;
      const ALabel: string; const Kdf: TKdfParams): Integer;
    procedure RemoveSlot(SlotId: Integer; const AuthPassword: TBytes);
    function AddRecoveryKey(const AuthPassword: TBytes; const Kdf: TKdfParams;
      out RecoveryKey: TBytes): Integer;
    procedure Rekey(const Keep: TSlotPasswordArray; const Kdf: TKdfParams);

    { RF35 (decisions BP, CB): deletes every saved search term and records
      that it happened (never the terms). }
    procedure ClearSearchHistory;


    { RF53, recorded with the number of issues. }
    function Verify: TVerifyReport;

    { RF52 (phase 6): a checked copy of the notebook file in Folder
      (created if needed), recorded in the log with the version (never the
      path), then the oldest backups beyond Keep are deleted (0 = keep
      all). Needs the notebook unlocked. }
    function Backup(const Folder: string; Keep: Integer): TBackupResult;
    { The version of the newest backup of this notebook in Folder, 0 when
      there is none. }
    function LastBackupSeq(const Folder: string): Int64;

    { RF74: the opening before this one. False on the first ever. }
    function PreviousOpen(out Rec: TActivityRecord): Boolean;

    property Vault: TVault read FVault;
    property Repo: TRepository read FRepo;
    property Drafts: TDrafts read FDrafts;
    property Log: TActivityLog read FLog;
    { RF35: search terms, sealed inside the notebook. }
    property SearchHistory: TSearchHistory read FSearchHistory;
  end;

implementation

uses
  uStore, uRekey;

resourcestring
  SBackupLocked = 'The notebook is locked: unlock it to make a backup.';
  SBackupFolderFailed = 'The backup folder "%s" could not be created.';

constructor TSession.CreateFor(AVault: TVault);
begin
  inherited Create;
  FVault := AVault;
  FRepo := TRepository.Create(FVault);
  FRepo.OnCommitted := @CommitLogged;
  FDrafts := TDrafts.Create(FVault, FRepo);
  FLog := TActivityLog.Create(FVault);
  FSearchHistory := TSearchHistory.Create(FVault);
end;

destructor TSession.Destroy;
begin
  FSearchHistory.Free;
  FLog.Free;
  FDrafts.Free;
  FRepo.Free;
  FVault.Free;
  inherited Destroy;
end;

procedure TSession.CommitLogged(const Info: TCommitInfo);
begin
  // Runs inside the commit's transaction: the record joins it.
  FLog.Add(aeCommit, Info.PageId, CommitKindName(Info.Kind), Info.Seq);
end;

procedure TSession.RecordUnlock(IsOpen: Boolean);
begin
  if FVault.FailedAttemptsBeforeUnlock > 0 then
    FLog.Add(aeFailedAttempts, '', '', FVault.FailedAttemptsBeforeUnlock,
      FVault.LastFailedAtBeforeUnlock);
  if FVault.MigrationBackup <> '' then
    FLog.Add(aeMigrate, '', ExtractFileName(FVault.MigrationBackup),
      FVault.Store.FormatVersion);
  if IsOpen then
    FLog.Add(aeOpen)
  else
    FLog.Add(aeUnlock);
end;

class function TSession.Open(const FileName: string; const Password: TBytes): TSession;
begin
  Result := TSession.CreateFor(TVault.OpenNotebook(FileName, Password));
  try
    Result.RecordUnlock(True);
  except
    Result.Free;
    raise;
  end;
end;

class function TSession.CreateNew(const FileName: string; const Password: TBytes;
  const SlotLabel: string; const Kdf: TKdfParams): TSession;
begin
  Result := TSession.CreateFor(TVault.CreateNotebook(FileName, Password,
    SlotLabel, Kdf));
  try
    Result.FLog.Add(aeOpen);
  except
    Result.Free;
    raise;
  end;
end;

procedure TSession.Lock(Auto: Boolean);
begin
  if FVault.IsLocked then
    Exit;
  // Recorded first: writing a record needs the keys.
  if Auto then
    FLog.Add(aeLock, '', 'auto')
  else
    FLog.Add(aeLock, '', 'manual');
  FVault.Lock;
end;

procedure TSession.Unlock(const Password: TBytes);
begin
  FVault.Unlock(Password);
  RecordUnlock(False);
end;

function TSession.IsLocked: Boolean;
begin
  Result := FVault.IsLocked;
end;

procedure TSession.BeginEdit(const PageId: string);
begin
  FLog.Add(aeEditBegin, PageId);
end;

procedure TSession.EndEdit(const PageId, Outcome: string);
begin
  FLog.Add(aeEditEnd, PageId, Outcome);
end;

function TSession.CommitEdit(const PageId, Text: string; const Message: string): Boolean;
begin
  // EditPage removes the draft in the commit's own transaction.
  Result := FRepo.EditPage(PageId, Text, Message);
  if Result then
    EndEdit(PageId, 'committed')
  else
  begin
    FDrafts.Discard(PageId);
    EndEdit(PageId, 'discarded');
  end;
end;

procedure TSession.KeepDraft(const PageId, Text: string);
begin
  FDrafts.Save(PageId, Text);
  EndEdit(PageId, 'draft');
end;

procedure TSession.DiscardEdit(const PageId: string);
begin
  FDrafts.Discard(PageId);
  EndEdit(PageId, 'discarded');
end;

function TSession.ChangePassword(const CurrentPassword, NewPassword: TBytes;
  const Kdf: TKdfParams): Integer;
begin
  Result := FVault.ChangePassword(CurrentPassword, NewPassword, Kdf);
  // The slot that changed, not necessarily the one in use.
  FLog.Add(aePasswordChanged, '', '', Result);
end;

function TSession.AddSlot(const AuthPassword, NewPassword: TBytes;
  const ALabel: string; const Kdf: TKdfParams): Integer;
begin
  Result := FVault.AddSlot(AuthPassword, NewPassword, ALabel, Kdf);
  FLog.Add(aePasswordAdded, '', '', Result);
end;

procedure TSession.RemoveSlot(SlotId: Integer; const AuthPassword: TBytes);
begin
  FVault.RemoveSlot(SlotId, AuthPassword);
  FLog.Add(aePasswordRemoved, '', '', SlotId);
end;

function TSession.AddRecoveryKey(const AuthPassword: TBytes; const Kdf: TKdfParams;
  out RecoveryKey: TBytes): Integer;
begin
  Result := FVault.AddRecoveryKey(AuthPassword, Kdf, RecoveryKey);
  FLog.Add(aeRecoveryKeyAdded, '', '', Result);
end;

procedure TSession.Rekey(const Keep: TSlotPasswordArray; const Kdf: TKdfParams);
begin
  RekeyNotebook(FVault, Keep, Kdf);
  FLog.Add(aeRekey, '', '', Length(Keep));
end;

procedure TSession.ClearSearchHistory;
var
  Store: TStore;
begin
  Store := FVault.Store;
  Store.BeginWrite;
  try
    FSearchHistory.Clear;
    FLog.Add(aeSearchCleared);
    Store.Commit;
  except
    Store.Rollback;
    raise;
  end;
end;

function TSession.Verify: TVerifyReport;
begin
  Result := VerifyNotebook(FVault);
  FLog.Add(aeVerify, '', '', Length(Result.Issues));
end;

function TSession.Backup(const Folder: string; Keep: Integer): TBackupResult;
var
  Target, NotebookPath: string;
begin
  if FVault.IsLocked then
    raise EVaultLocked.Create(SBackupLocked);
  Result := Default(TBackupResult);
  NotebookPath := FVault.Store.FileName;
  if not ForceDirectories(Folder) then
    raise EBackupError.CreateFmt(SBackupFolderFailed, [Folder]);
  Result.Seq := FVault.Store.LastCommitSeq;
  Target := IncludeTrailingPathDelimiter(Folder) +
    BackupFileName(NotebookPath, Result.Seq, Now);
  FVault.Store.BackupTo(Target);
  Result.FileName := Target;
  FLog.Add(aeBackup, '', '', Result.Seq);
  Result.Removed := RotateBackups(ListBackups(Folder, NotebookPath, FVault.NotebookId),
    Keep, Target);
end;

function TSession.LastBackupSeq(const Folder: string): Int64;
begin
  Result := NewestBackupSeq(ListBackups(Folder, FVault.Store.FileName, FVault.NotebookId));
end;

function TSession.PreviousOpen(out Rec: TActivityRecord): Boolean;
begin
  Result := FLog.PreviousOpen(Rec);
end;

end.
