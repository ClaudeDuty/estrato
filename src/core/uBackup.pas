unit uBackup;

{ Backups of the notebook file (RF52, phase 6, decisions CQ-CT).

  A backup is a copy of the whole, still encrypted file, made by
  TStore.BackupTo and named after the notebook, the time and the version:

    "<notebook name> yyyy-mm-dd hhnnss #<version>.estrato"

  The newest backup of a notebook is found in its folder, so nothing about
  backups is stored in the notebook or in the .ini. Only files with that
  name and the same notebook_id count as its backups, and only those are
  ever rotated out. Since nothing is deleted from a notebook, the newest
  backup holds everything the older ones hold. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

const
  BackupFolderName = 'Estrato Backups';  // decision CR: next to the notebook
  DefaultBackupEvery = 100;              // decision CQ: versions; 0 = off
  DefaultBackupKeep = 10;                // decision CS: copies; 0 = keep all

type
  EBackupError = class(Exception);

  TBackupInfo = record
    FileName: string;   // full path
    Seq: Int64;         // the notebook version it holds
    Stamp: TDateTime;   // local time, from the name
  end;
  TBackupInfoArray = array of TBackupInfo;

  TBackupResult = record
    FileName: string;   // the new backup, full path
    Seq: Int64;
    Removed: Integer;   // older backups rotated out
  end;

{ The name (no folder) of a backup of NotebookPath at version Seq. }
function BackupFileName(const NotebookPath: string; Seq: Int64; When: TDateTime): string;
{ True when AName (no folder) is a backup name of NotebookPath. }
function ParseBackupName(const NotebookPath, AName: string; out Seq: Int64;
  out Stamp: TDateTime): Boolean;
{ "<notebook folder>\Estrato Backups". }
function DefaultBackupFolder(const NotebookPath: string): string;
{ The folder setting, or the default when it is empty. }
function ResolveBackupFolder(const Setting, NotebookPath: string): string;
{ The backups of the notebook in Folder, oldest first (by version, then
  time). With NotebookId, only files of that notebook. }
function ListBackups(const Folder, NotebookPath, NotebookId: string): TBackupInfoArray;
{ The version of the newest backup, 0 when there is none. }
function NewestBackupSeq(const Backups: TBackupInfoArray): Int64;
{ Decision CQ: Every versions since the newest backup (not "seq mod
  Every", so a backup that failed is tried again at the next commit). }
function AutoBackupDue(HeadSeq, LastBackupSeq: Int64; Every: Integer): Boolean;
{ Deletes the oldest backups beyond Keep (0 = none), never Spare. Returns
  how many were deleted; a file that cannot be deleted stays. }
function RotateBackups(const Backups: TBackupInfoArray; Keep: Integer;
  const Spare: string): Integer;

implementation

uses
  uStore;

const
  BackupExtension = '.estrato';
  StampFormat = 'yyyy"-"mm"-"dd" "hhnnss';
  StampLength = 17;  // 2026-12-03 210500

function BaseName(const NotebookPath: string): string;
begin
  Result := ChangeFileExt(ExtractFileName(NotebookPath), '');
end;

function SameName(const A, B: string): Boolean;
begin
  // File names on Windows ignore case, accented letters included.
  Result := WideLowerCase(UTF8Decode(A)) = WideLowerCase(UTF8Decode(B));
end;

function BackupFileName(const NotebookPath: string; Seq: Int64; When: TDateTime): string;
begin
  Result := Format('%s %s #%d%s', [BaseName(NotebookPath),
    FormatDateTime(StampFormat, When), Seq, BackupExtension]);
end;

function ParseBackupName(const NotebookPath, AName: string; out Seq: Int64;
  out Stamp: TDateTime): Boolean;
var
  Prefix, Core, Rest, Digits: string;
  Y, Mo, D, H, Mi, S, I: Integer;
begin
  Result := False;
  Seq := 0;
  Stamp := 0;
  if not SameText(ExtractFileExt(AName), BackupExtension) then
    Exit;
  Core := ChangeFileExt(AName, '');
  Prefix := BaseName(NotebookPath) + ' ';
  if (Length(Core) <= Length(Prefix)) or
    not SameName(Copy(Core, 1, Length(Prefix)), Prefix) then
    Exit;
  Rest := Copy(Core, Length(Prefix) + 1, MaxInt);
  // "yyyy-mm-dd hhnnss #<digits>"
  if (Length(Rest) < StampLength + 3) or (Rest[5] <> '-') or (Rest[8] <> '-') or
    (Rest[11] <> ' ') or (Rest[StampLength + 1] <> ' ') or (Rest[StampLength + 2] <> '#') then
    Exit;
  Digits := Copy(Rest, StampLength + 3, MaxInt);
  for I := 1 to Length(Digits) do
    if not (Digits[I] in ['0'..'9']) then
      Exit;
  if (Length(Digits) > 18) or not TryStrToInt64(Digits, Seq) then
    Exit;
  if not TryStrToInt(Copy(Rest, 1, 4), Y) or not TryStrToInt(Copy(Rest, 6, 2), Mo) or
    not TryStrToInt(Copy(Rest, 9, 2), D) or not TryStrToInt(Copy(Rest, 12, 2), H) or
    not TryStrToInt(Copy(Rest, 14, 2), Mi) or not TryStrToInt(Copy(Rest, 16, 2), S) then
    Exit;
  if not TryEncodeDate(Y, Mo, D, Stamp) then
    Exit;
  if (H > 23) or (Mi > 59) or (S > 59) then
    Exit;
  Stamp := Stamp + EncodeTime(H, Mi, S, 0);
  Result := True;
end;

function DefaultBackupFolder(const NotebookPath: string): string;
begin
  Result := ExtractFilePath(ExpandFileName(NotebookPath)) + BackupFolderName;
end;

function ResolveBackupFolder(const Setting, NotebookPath: string): string;
begin
  if Trim(Setting) = '' then
    Result := DefaultBackupFolder(NotebookPath)
  else
    Result := ExcludeTrailingPathDelimiter(Trim(Setting));
end;

function IsOlder(const A, B: TBackupInfo): Boolean;
begin
  Result := (A.Seq < B.Seq) or ((A.Seq = B.Seq) and (A.Stamp < B.Stamp));
end;

function ListBackups(const Folder, NotebookPath, NotebookId: string): TBackupInfoArray;
var
  Search: TSearchRec;
  Dir: string;
  Item: TBackupInfo;
  I, N: Integer;
begin
  Result := nil;
  N := 0;
  Dir := IncludeTrailingPathDelimiter(Folder);
  if FindFirst(Dir + '*' + BackupExtension, faAnyFile and not faDirectory, Search) = 0 then
  try
    repeat
      if (Search.Attr and faDirectory) <> 0 then
        Continue;
      Item := Default(TBackupInfo);
      if not ParseBackupName(NotebookPath, Search.Name, Item.Seq, Item.Stamp) then
        Continue;
      Item.FileName := Dir + Search.Name;
      // Only this notebook's backups (decision CS).
      if (NotebookId <> '') and (TStore.PeekNotebookId(Item.FileName) <> NotebookId) then
        Continue;
      // Insertion sort, oldest first.
      SetLength(Result, N + 1);
      I := N;
      while (I > 0) and IsOlder(Item, Result[I - 1]) do
      begin
        Result[I] := Result[I - 1];
        Dec(I);
      end;
      Result[I] := Item;
      Inc(N);
    until FindNext(Search) <> 0;
  finally
    FindClose(Search);
  end;
end;

function NewestBackupSeq(const Backups: TBackupInfoArray): Int64;
begin
  if Length(Backups) = 0 then
    Result := 0
  else
    Result := Backups[High(Backups)].Seq;
end;

function AutoBackupDue(HeadSeq, LastBackupSeq: Int64; Every: Integer): Boolean;
begin
  Result := (Every > 0) and (HeadSeq > 0) and (HeadSeq - LastBackupSeq >= Every);
end;

function RotateBackups(const Backups: TBackupInfoArray; Keep: Integer;
  const Spare: string): Integer;
var
  Excess, I: Integer;
begin
  Result := 0;
  if Keep <= 0 then
    Exit;
  Excess := Length(Backups) - Keep;
  I := 0;
  while (Excess > 0) and (I <= High(Backups)) do
  begin
    if not SameFileName(Backups[I].FileName, Spare) then
    begin
      if DeleteFile(Backups[I].FileName) then
        Inc(Result);
      Dec(Excess);  // a file that could not be deleted still counts as handled
    end;
    Inc(I);
  end;
end;

end.
