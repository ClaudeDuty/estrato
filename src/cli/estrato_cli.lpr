program estrato_cli;

{ estrato-cli: the notebook from the terminal, without the interface.

  Usage: estrato-cli <notebook> <command> [arguments]
  Every command opens the notebook (asking for the password), does one
  thing and closes it. Text is only ever printed to the screen; nothing is
  written to disk in clear (CONTRIBUTING.md, rule 4). All activity is recorded
  by TSession. }

{$mode objfpc}{$H+}
{$codepage utf8}

uses
  {$IFDEF UNIX}
  cthreads, cwstring, clocale,
  {$ENDIF}
  SysUtils, Classes, DateUtils, uCrypto, uBytes, uStore, uVault, uNotebook,
  uRepo, uCommitText, uDrafts, uActivityLog, uVerify, uSession, uConsoleIO;

resourcestring
  SUsage =
    'Usage: estrato-cli <notebook> <command> [arguments]' + LineEnding +
    LineEnding +
    'Notebook:' + LineEnding +
    '  init                         create a new notebook' + LineEnding +
    '  info                         format, slots, commits, previous opening' + LineEnding +
    '  verify                       integrity check (RF53)' + LineEnding +
    '  activity [-n N]              activity log (RF75)' + LineEnding +
    'Pages (<page> = start of its id, at least 4 characters, or its exact title):' + LineEnding +
    '  tree                         pages, with short ids (* = has a draft)' + LineEnding +
    '  cat <page>                   print the text' + LineEnding +
    '  add <parent|-> <title> [--from <file|->]' + LineEnding +
    '  edit <page> --from <file|-> [-m <message>]' + LineEnding +
    '  rename <page> <title>' + LineEnding +
    '  mv <page> <parent|-> [position]' + LineEnding +
    '  reorder <page> <position>' + LineEnding +
    '  rm <page> [--keep-children]  move to the Trash' + LineEnding +
    '  restore <page>               back from the Trash' + LineEnding +
    '  trash                        list the Trash' + LineEnding +
    'History:' + LineEnding +
    '  log [--page <page>] [--kind <kind>] [-n N]' + LineEnding +
    '  show <seq>                   one commit' + LineEnding +
    '  versions <page>              text versions of a page' + LineEnding +
    '  revert <page> <seq>          bring back the text of commit <seq>' + LineEnding +
    'Drafts:' + LineEnding +
    '  draft save <page> --from <file|->' + LineEnding +
    '  draft show <page> | draft discard <page>' + LineEnding +
    '  drafts | commit-drafts [-m <message>]' + LineEnding +
    'Passwords:' + LineEnding +
    '  slots | passwd | slot add <label> | slot rm <id> | recovery' + LineEnding +
    '  rekey <slot id> [<slot id> ...]   new master key; other slots are removed';
  SPassword = 'Password: ';
  SNewPassword = 'New password: ';
  SRepeatPassword = 'Repeat the new password: ';
  SCurrentPassword = 'Current password: ';
  SPasswordForSlot = 'Password for slot %d: ';
  SLabelPrompt = 'Label for this password (e.g. Personal): ';
  SPasswordsDiffer = 'The passwords do not match.';
  SCalibrating = 'Measuring this computer for the key derivation (about 2 seconds)...';
  SCreated = 'Notebook created: %s';
  SNoSuchCommand = 'Unknown command "%s". Run estrato-cli without arguments for help.';
  SMissingArgument = 'Missing argument. Run estrato-cli without arguments for help.';
  SMissingFrom = 'Give the text with --from <file> or --from - (standard input).';
  SNoPageMatch = 'No page matches "%s".';
  SManyPagesMatch = '"%s" matches more than one page; use more of its id.';
  SBadNumber = '"%s" is not a number.';
  SBadKind = 'Unknown commit kind "%s".';
  SNothingChanged = 'Nothing changed: no commit made.';
  SCommitted = 'Commit #%d: %s';
  SNoDraft = 'This page has no draft.';
  SDraftSaved = 'Draft saved.';
  SDraftDiscarded = 'Draft discarded.';
  SDraftStale = '(the page changed after this draft began)';
  SDraftsCommitted = '%d draft(s) committed.';
  SEmptyTrash = 'The Trash is empty.';
  STrashLine = '[%s] %s  (deleted %s, %d subpage(s))';
  SInfoFile = 'File: %s';
  SInfoId = 'Notebook id: %s';
  SInfoFormat = 'Format version: %d';
  SInfoSlots = 'Passwords: %d';
  SInfoCommits = 'Commits: %d';
  SInfoPrevious = 'Previous opening: %s, on %s';
  SInfoNoPrevious = 'Previous opening: none';
  SInfoFailed = 'Wrong passwords before this opening: %d (last at %s)';
  SVerifyOk = 'Integrity check passed: %d commits, %d objects, %d drafts, %d slots, %d orphan object(s).';
  SVerifyFailed = 'Integrity check found %d problem(s):';
  SVerifyIssue = '  %s (commit/slot %d) %s';
  SSlotLine = '  %d  %-8s  %s';
  SSlotAdded = 'Password added in slot %d.';
  SSlotRemoved = 'Slot %d removed.';
  SPasswordChanged = 'Password changed.';
  SRecoveryKey = 'Recovery key (slot %d). Write it down or print it; it is shown only now:';
  SRekeyDone = 'New master key in place. Slots kept: %d.';
  SMigrated = 'This notebook was upgraded to the current format. Backup: %s';
  SError = 'Error: %s';

const
  // Stable codes (not prose) for the integrity issues.
  IssueCodes: array[TVerifyIssueKind] of string = ('broken-chain',
    'corrupt-commit', 'head-mismatch', 'missing-object', 'corrupt-object',
    'corrupt-tree', 'corrupt-draft', 'corrupt-slot-label');

var
  NotebookPath: string;
  Args: TStringList;        // positional arguments after the command
  Options: TStringList;     // name=value for -m, --from, --page, --kind, -n
  Flags: TStringList;       // --keep-children

{ ---------- argument helpers ---------- }

procedure ParseArguments;
var
  I: Integer;
  A: string;
begin
  I := 3;
  while I <= ArgCount do
  begin
    A := ArgStr(I);
    if (A = '-m') or (A = '--from') or (A = '--page') or (A = '--kind') or (A = '-n') then
    begin
      if I = ArgCount then
        raise Exception.Create(SMissingArgument);
      Options.Values[A] := ArgStr(I + 1);
      Inc(I, 2);
      Continue;
    end;
    if A = '--keep-children' then
      Flags.Add(A)
    else
      Args.Add(A);
    Inc(I);
  end;
end;

function Arg(Index: Integer): string;
begin
  if Index >= Args.Count then
    raise Exception.Create(SMissingArgument);
  Result := Args[Index];
end;

function ArgInt(Index: Integer): Integer;
begin
  if not TryStrToInt(Arg(Index), Result) then
    raise Exception.CreateFmt(SBadNumber, [Arg(Index)]);
end;

function OptionInt(const Name: string; Default: Integer): Integer;
begin
  if Options.Values[Name] = '' then
    Exit(Default);
  if not TryStrToInt(Options.Values[Name], Result) then
    raise Exception.CreateFmt(SBadNumber, [Options.Values[Name]]);
end;

{ The text given with --from: a file (read, never written) or stdin. }
function TextFromOption(Required: Boolean): string;
var
  Source: string;
  Stream: TFileStream;
  Data: TBytes;
begin
  Source := Options.Values['--from'];
  if Source = '' then
  begin
    if Required then
      raise Exception.Create(SMissingFrom);
    Exit('');
  end;
  if Source = '-' then
    Data := ReadAllStdin
  else
  begin
    Stream := TFileStream.Create(Source, fmOpenRead or fmShareDenyWrite);
    try
      Data := nil;
      SetLength(Data, Stream.Size);
      if Stream.Size > 0 then
        Stream.ReadBuffer(Data[0], Stream.Size);
    finally
      Stream.Free;
    end;
  end;
  Result := Utf8ToString(Data);
end;

function ShortId(const Id: string): string;
begin
  Result := Copy(Id, 1, 8);
end;

function LocalTime(const Utc: string): string;
var
  Value: TDateTime;
begin
  if TryParseUtcIso(Utc, Value) then
    Result := DateTimeToStr(UniversalTimeToLocal(Value))
  else
    Result := Utc;
end;

{ Page by id prefix (>= 4 chars) or exact title (decision AB). }
function ResolvePage(Session: TSession; const Ref: string; AllowDeleted: Boolean): string;
var
  Tree: TNotebookTree;
  I, Found: Integer;
begin
  Result := '';
  Found := 0;
  Tree := Session.Repo.LoadTree;
  try
    if Length(Ref) >= 4 then
      for I := 0 to Tree.Count - 1 do
        if (Copy(Tree[I].Id, 1, Length(Ref)) = LowerCase(Ref)) and
          (AllowDeleted or TRepository.IsVisible(Tree, Tree[I].Id)) then
        begin
          Result := Tree[I].Id;
          Inc(Found);
        end;
    if Found = 0 then
      for I := 0 to Tree.Count - 1 do
        if (AllowDeleted or TRepository.IsVisible(Tree, Tree[I].Id)) and
          (Session.Repo.GetTitle(Tree[I]) = Ref) then
        begin
          Result := Tree[I].Id;
          Inc(Found);
        end;
  finally
    Tree.Free;
  end;
  if Found = 0 then
    raise Exception.CreateFmt(SNoPageMatch, [Ref]);
  if Found > 1 then
    raise Exception.CreateFmt(SManyPagesMatch, [Ref]);
end;

function ParentArg(Session: TSession; const Ref: string): string;
begin
  if Ref = '-' then
    Result := ''
  else
    Result := ResolvePage(Session, Ref, False);
end;

function ReadNewPassword: TBytes;
var
  Again: TBytes;
begin
  Result := ReadPassword(SNewPassword);
  Again := ReadPassword(SRepeatPassword);
  try
    if not SecureEquals(Result, Again) then
    begin
      Wipe(Result);
      raise Exception.Create(SPasswordsDiffer);
    end;
  finally
    Wipe(Again);
  end;
end;

function CalibratedKdf: TKdfParams;
begin
  WriteLn(SCalibrating);
  Result := CalibrateKdf(1000);
end;

procedure ReportCommit(Session: TSession; Changed: Boolean);
var
  Info: TCommitInfo;
begin
  if not Changed then
  begin
    WriteLn(SNothingChanged);
    Exit;
  end;
  Info := Session.Repo.ReadCommit(Session.Repo.HeadHash);
  WriteLn(Format(SCommitted, [Info.Seq, DescribeCommit(Session.Repo, Info)]));
end;

{ ---------- commands ---------- }

procedure CmdInit;
var
  Password: TBytes;
  ALabel: string;
  Kdf: TKdfParams;
begin
  Password := ReadNewPassword;
  try
    ALabel := ReadVisibleLine(SLabelPrompt);
    Kdf := CalibratedKdf;
    TSession.CreateNew(NotebookPath, Password, ALabel, Kdf).Free;
  finally
    Wipe(Password);
  end;
  WriteLn(Format(SCreated, [NotebookPath]));
end;

procedure PrintTree(Session: TSession; Tree: TNotebookTree; const ParentId: string;
  Depth: Integer);
var
  Kids: TPageIndexArray;
  I: Integer;
  D: TDraft;
  Mark: string;
begin
  Kids := Tree.Children(ParentId, False);
  for I := 0 to High(Kids) do
  begin
    if Session.Drafts.Load(Tree[Kids[I]].Id, D) then
      Mark := ' *'
    else
      Mark := '';
    WriteLn(StringOfChar(' ', Depth * 2) + '[' + ShortId(Tree[Kids[I]].Id) + '] ' +
      Session.Repo.GetTitle(Tree[Kids[I]]) + Mark);
    PrintTree(Session, Tree, Tree[Kids[I]].Id, Depth + 1);
  end;
end;

procedure CmdTree(Session: TSession);
var
  Tree: TNotebookTree;
begin
  Tree := Session.Repo.LoadTree;
  try
    PrintTree(Session, Tree, '', 0);
  finally
    Tree.Free;
  end;
end;

procedure CmdCat(Session: TSession);
var
  Tree: TNotebookTree;
  Page: TPageEntry;
begin
  Tree := Session.Repo.LoadTree;
  try
    Tree.Find(ResolvePage(Session, Arg(0), True), Page);
    WriteLn(Session.Repo.GetText(Page));
  finally
    Tree.Free;
  end;
end;

procedure CmdAdd(Session: TSession);
var
  Id: string;
begin
  Id := Session.Repo.CreatePage(ParentArg(Session, Arg(0)), Arg(1), TextFromOption(False));
  ReportCommit(Session, True);
  WriteLn('[' + ShortId(Id) + ']');
end;

procedure CmdEdit(Session: TSession);
var
  Id: string;
  Changed: Boolean;
begin
  Id := ResolvePage(Session, Arg(0), False);
  Session.BeginEdit(Id);
  Changed := Session.Repo.EditPage(Id, TextFromOption(True), Options.Values['-m']);
  if Changed then
    Session.EndEdit(Id, 'committed')
  else
    Session.EndEdit(Id, 'discarded');
  ReportCommit(Session, Changed);
end;

procedure CmdRename(Session: TSession);
begin
  ReportCommit(Session, Session.Repo.RenamePage(ResolvePage(Session, Arg(0), False), Arg(1)));
end;

procedure CmdMove(Session: TSession);
var
  Position: Integer;
  Before: Integer;
begin
  Position := -1;
  if Args.Count > 2 then
    Position := ArgInt(2);
  Before := Session.Repo.CommitCount;
  Session.Repo.MovePage(ResolvePage(Session, Arg(0), False),
    ParentArg(Session, Arg(1)), Position);
  ReportCommit(Session, Session.Repo.CommitCount > Before);
end;

procedure CmdReorder(Session: TSession);
begin
  ReportCommit(Session, Session.Repo.ReorderPage(ResolvePage(Session, Arg(0), False),
    ArgInt(1)));
end;

procedure CmdRemove(Session: TSession);
begin
  Session.Repo.DeletePage(ResolvePage(Session, Arg(0), False),
    Flags.IndexOf('--keep-children') < 0);
  ReportCommit(Session, True);
end;

procedure CmdRestore(Session: TSession);
begin
  Session.Repo.RestorePage(ResolvePage(Session, Arg(0), True));
  ReportCommit(Session, True);
end;

procedure CmdTrash(Session: TSession);
var
  Trash: TTrashEntryArray;
  Tree: TNotebookTree;
  Page: TPageEntry;
  I: Integer;
begin
  Trash := Session.Repo.ListTrash;
  if Length(Trash) = 0 then
  begin
    WriteLn(SEmptyTrash);
    Exit;
  end;
  Tree := Session.Repo.LoadTree;
  try
    for I := 0 to High(Trash) do
    begin
      Tree.Find(Trash[I].PageId, Page);
      WriteLn(Format(STrashLine, [ShortId(Trash[I].PageId), Session.Repo.GetTitle(Page),
        LocalTime(Trash[I].DeletedAt), Trash[I].SubpageCount]));
    end;
  finally
    Tree.Free;
  end;
end;

procedure PrintCommits(Session: TSession; const Commits: TCommitInfoArray);
var
  I: Integer;
  Message: string;
begin
  for I := 0 to High(Commits) do
  begin
    Message := Session.Repo.GetMessage(Commits[I]);
    if Message <> '' then
      Message := '  - ' + Message;
    WriteLn(Format('#%-4d %s  %s%s', [Commits[I].Seq, FormatCommitTime(Commits[I]),
      DescribeCommit(Session.Repo, Commits[I]), Message]));
  end;
end;

procedure CmdLog(Session: TSession);
var
  Filter: TLogFilter;
  K: TCommitKind;
  Found: Boolean;
begin
  Filter := DefaultLogFilter;
  if Options.Values['--page'] <> '' then
    Filter.PageId := ResolvePage(Session, Options.Values['--page'], True);
  if Options.Values['--kind'] <> '' then
  begin
    Found := False;
    for K := Low(TCommitKind) to High(TCommitKind) do
      if CommitKindName(K) = Options.Values['--kind'] then
      begin
        Filter.Kinds := [K];
        Found := True;
      end;
    if not Found then
      raise Exception.CreateFmt(SBadKind, [Options.Values['--kind']]);
  end;
  Filter.Limit := OptionInt('-n', 0);
  PrintCommits(Session, Session.Repo.Log(Filter));
end;

procedure CmdShow(Session: TSession);
var
  One: TCommitInfoArray;
  Info: TCommitInfo;
begin
  Info := Session.Repo.ReadCommitBySeq(ArgInt(0));
  One := nil;
  SetLength(One, 1);
  One[0] := Info;
  PrintCommits(Session, One);
  WriteLn('  hash   ' + BytesToHex(Info.Hash));
  WriteLn('  page   ' + Info.PageId);
end;

procedure CmdVersions(Session: TSession);
begin
  PrintCommits(Session, Session.Repo.PageVersions(ResolvePage(Session, Arg(0), True)));
end;

procedure CmdRevert(Session: TSession);
begin
  ReportCommit(Session, Session.Repo.RevertPage(ResolvePage(Session, Arg(0), False),
    Session.Repo.ReadCommitBySeq(ArgInt(1)).Hash));
end;

procedure CmdDraft(Session: TSession);
var
  Id: string;
  D: TDraft;
begin
  Id := ResolvePage(Session, Arg(1), False);
  if Arg(0) = 'save' then
  begin
    Session.Drafts.Save(Id, TextFromOption(True));
    WriteLn(SDraftSaved);
  end
  else if Arg(0) = 'show' then
  begin
    if not Session.Drafts.Load(Id, D) then
      raise Exception.Create(SNoDraft);
    WriteLn(D.Text);
    if Session.Drafts.IsStale(D) then
      WriteLn(SDraftStale);
  end
  else if Arg(0) = 'discard' then
  begin
    Session.Drafts.Discard(Id);
    Session.EndEdit(Id, 'discarded');
    WriteLn(SDraftDiscarded);
  end
  else
    raise Exception.CreateFmt(SNoSuchCommand, ['draft ' + Arg(0)]);
end;

procedure CmdDrafts(Session: TSession);
var
  All: TDraftArray;
  Tree: TNotebookTree;
  Page: TPageEntry;
  I: Integer;
begin
  All := Session.Drafts.List;
  Tree := Session.Repo.LoadTree;
  try
    for I := 0 to High(All) do
    begin
      Tree.Find(All[I].PageId, Page);
      WriteLn('[' + ShortId(All[I].PageId) + '] ' + Session.Repo.GetTitle(Page) +
        '  (' + LocalTime(All[I].SavedAt) + ')');
    end;
  finally
    Tree.Free;
  end;
end;

procedure CmdCommitDrafts(Session: TSession);
begin
  WriteLn(Format(SDraftsCommitted, [Session.Drafts.CommitAll(Options.Values['-m'])]));
end;

procedure CmdInfo(Session: TSession);
var
  Prev: TActivityRecord;
begin
  WriteLn(Format(SInfoFile, [NotebookPath]));
  WriteLn(Format(SInfoId, [Session.Vault.NotebookId]));
  WriteLn(Format(SInfoFormat, [Session.Vault.Store.FormatVersion]));
  WriteLn(Format(SInfoSlots, [Length(Session.Vault.SlotIds)]));
  WriteLn(Format(SInfoCommits, [Session.Repo.CommitCount]));
  if Session.PreviousOpen(Prev) then
    WriteLn(Format(SInfoPrevious, [LocalTime(Prev.Time), Prev.Host]))
  else
    WriteLn(SInfoNoPrevious);
end;

procedure CmdVerify(Session: TSession);
var
  R: TVerifyReport;
  I: Integer;
begin
  R := Session.Verify;
  if VerifyOk(R) then
    WriteLn(Format(SVerifyOk, [R.Commits, R.Objects, R.Drafts, R.Slots, R.Orphans]))
  else
  begin
    WriteLn(Format(SVerifyFailed, [Length(R.Issues)]));
    for I := 0 to High(R.Issues) do
      WriteLn(Format(SVerifyIssue, [IssueCodes[R.Issues[I].Kind],
        R.Issues[I].Seq, R.Issues[I].Id]));
    ExitCode := 2;
  end;
end;

procedure CmdActivity(Session: TSession);
var
  Filter: TActivityFilter;
  Recs: TActivityRecordArray;
  I: Integer;
  Extra: string;
begin
  Filter := DefaultActivityFilter;
  Filter.Limit := OptionInt('-n', 30);
  Recs := Session.Log.Query(Filter);
  for I := 0 to High(Recs) do
  begin
    Extra := '';
    if Recs[I].PageId <> '' then
      Extra := Extra + ' [' + ShortId(Recs[I].PageId) + ']';
    if Recs[I].Detail <> '' then
      Extra := Extra + ' ' + Recs[I].Detail;
    if Recs[I].Number <> 0 then
      Extra := Extra + ' ' + IntToStr(Recs[I].Number);
    WriteLn(Format('%s  %-10s %-18s%s', [LocalTime(Recs[I].Time), Recs[I].Host,
      ActivityEventName(Recs[I].Event), Extra]));
  end;
end;

procedure CmdSlots(Session: TSession);
var
  Ids: TSlotIdArray;
  I: Integer;
begin
  Ids := Session.Vault.SlotIds;
  for I := 0 to High(Ids) do
    WriteLn(Format(SSlotLine, [Ids[I], Session.Vault.SlotKind(Ids[I]),
      Session.Vault.SlotLabel(Ids[I])]));
end;

procedure CmdPasswd(Session: TSession);
var
  Current, NewPw: TBytes;
begin
  Current := ReadPassword(SCurrentPassword);
  try
    NewPw := ReadNewPassword;
    try
      Session.ChangePassword(Current, NewPw, CalibratedKdf);
    finally
      Wipe(NewPw);
    end;
  finally
    Wipe(Current);
  end;
  WriteLn(SPasswordChanged);
end;

procedure CmdSlot(Session: TSession);
var
  Auth, NewPw: TBytes;
  Id: Integer;
begin
  Auth := ReadPassword(SCurrentPassword);
  try
    if Arg(0) = 'add' then
    begin
      NewPw := ReadNewPassword;
      try
        Id := Session.AddSlot(Auth, NewPw, Arg(1), CalibratedKdf);
      finally
        Wipe(NewPw);
      end;
      WriteLn(Format(SSlotAdded, [Id]));
    end
    else if Arg(0) = 'rm' then
    begin
      Session.RemoveSlot(ArgInt(1), Auth);
      WriteLn(Format(SSlotRemoved, [ArgInt(1)]));
    end
    else
      raise Exception.CreateFmt(SNoSuchCommand, ['slot ' + Arg(0)]);
  finally
    Wipe(Auth);
  end;
end;

procedure CmdRecovery(Session: TSession);
var
  Auth, Key: TBytes;
  Id: Integer;
begin
  Auth := ReadPassword(SCurrentPassword);
  try
    Id := Session.AddRecoveryKey(Auth, CalibratedKdf, Key);
  finally
    Wipe(Auth);
  end;
  try
    WriteLn(Format(SRecoveryKey, [Id]));
    WriteLn;
    WriteLn('    ' + Utf8ToString(Key));
    WriteLn;
  finally
    Wipe(Key);
  end;
end;

procedure CmdRekey(Session: TSession);
var
  Keep: TSlotPasswordArray;
  I: Integer;
begin
  Keep := nil;
  SetLength(Keep, Args.Count);
  try
    for I := 0 to Args.Count - 1 do
    begin
      Keep[I].SlotId := ArgInt(I);
      Keep[I].Password := ReadPassword(Format(SPasswordForSlot, [Keep[I].SlotId]));
    end;
    Session.Rekey(Keep, CalibratedKdf);
  finally
    for I := 0 to High(Keep) do
      Wipe(Keep[I].Password);
  end;
  WriteLn(Format(SRekeyDone, [Length(Keep)]));
end;

{ ---------- main ---------- }

procedure RunCommand(const Command: string);
var
  Session: TSession;
  Password: TBytes;
begin
  if Command = 'init' then
  begin
    CmdInit;
    Exit;
  end;

  Password := ReadPassword(SPassword);
  try
    Session := TSession.Open(NotebookPath, Password);
  finally
    Wipe(Password);
  end;
  try
    if Session.Vault.MigrationBackup <> '' then
      WriteLn(Format(SMigrated, [Session.Vault.MigrationBackup]));
    if Session.Vault.FailedAttemptsBeforeUnlock > 0 then
      WriteLn(Format(SInfoFailed, [Session.Vault.FailedAttemptsBeforeUnlock,
        LocalTime(Session.Vault.LastFailedAtBeforeUnlock)]));

    if Command = 'info' then CmdInfo(Session)
    else if Command = 'tree' then CmdTree(Session)
    else if Command = 'cat' then CmdCat(Session)
    else if Command = 'add' then CmdAdd(Session)
    else if Command = 'edit' then CmdEdit(Session)
    else if Command = 'rename' then CmdRename(Session)
    else if Command = 'mv' then CmdMove(Session)
    else if Command = 'reorder' then CmdReorder(Session)
    else if Command = 'rm' then CmdRemove(Session)
    else if Command = 'restore' then CmdRestore(Session)
    else if Command = 'trash' then CmdTrash(Session)
    else if Command = 'log' then CmdLog(Session)
    else if Command = 'show' then CmdShow(Session)
    else if Command = 'versions' then CmdVersions(Session)
    else if Command = 'revert' then CmdRevert(Session)
    else if Command = 'draft' then CmdDraft(Session)
    else if Command = 'drafts' then CmdDrafts(Session)
    else if Command = 'commit-drafts' then CmdCommitDrafts(Session)
    else if Command = 'verify' then CmdVerify(Session)
    else if Command = 'activity' then CmdActivity(Session)
    else if Command = 'slots' then CmdSlots(Session)
    else if Command = 'passwd' then CmdPasswd(Session)
    else if Command = 'slot' then CmdSlot(Session)
    else if Command = 'recovery' then CmdRecovery(Session)
    else if Command = 'rekey' then CmdRekey(Session)
    else
      raise Exception.CreateFmt(SNoSuchCommand, [Command]);
  finally
    Session.Free;
  end;
end;

begin
  // Same string handling as the LCL application (LazUTF8 does this there).
  SetMultiByteConversionCodePage(CP_UTF8);
  SetMultiByteRTLFileSystemCodePage(CP_UTF8);
  SetupConsole;

  if ArgCount < 2 then
  begin
    WriteLn(SUsage);
    Exit;
  end;
  NotebookPath := ExpandFileName(ArgStr(1));
  Args := TStringList.Create;
  Options := TStringList.Create;
  Flags := TStringList.Create;
  try
    try
      ParseArguments;
      RunCommand(ArgStr(2));
    except
      on E: Exception do
      begin
        WriteLn(ErrOutput, Format(SError, [E.Message]));
        ExitCode := 1;
      end;
    end;
  finally
    Flags.Free;
    Options.Free;
    Args.Free;
  end;
end.
