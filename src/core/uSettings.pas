unit uSettings;

{ Application settings (window, editor, locking, language), kept OUTSIDE the
  notebook in an .ini file (decision AJ): next to the executable when that
  folder is writable (portable mode), otherwise in the user's config folder.

  Rule 4: nothing sensitive goes here. The only notebook-related value is
  the path of the last notebook opened (RF02), never a password, title or
  text. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

const
  SettingsFileName = 'estrato.ini';
  DefaultZoom = 100;
  MinZoom = 50;
  MaxZoom = 400;

type
  TSettings = class
  private
    FFileName: string;
  public
    // [Notebook]
    LastNotebook: string;
    // [Window]
    WindowLeft, WindowTop, WindowWidth, WindowHeight: Integer;  // -1 = default
    WindowMaximized: Boolean;
    TreeWidth: Integer;
    TreeVisible: Boolean;
    // [Editor]
    FontName: string;
    FontSize: Integer;
    WordWrap: Boolean;
    TreeFontSize: Integer;       // decision AV; 0 = the system default
    Zoom: Integer;               // percent (RF27)
    // [Security] (decision AL)
    LockAfterMinutes: Integer;   // 0 = never
    LockOnMinimize: Boolean;
    LockOnSuspend: Boolean;
    CloseToTray: Boolean;
    MinimizeToTray: Boolean;     // RF08, decision BD
    LockOnCloseToTray: Boolean;  // decision BF
    // [Interface]
    Language: string;            // '' = system language (RF60)
    AlphabeticalTree: Boolean;   // decision Q
    ConfirmTreeMoves: Boolean;   // decision AY: ask before dragging or reordering
    RememberSearchTerms: Boolean; // RF35, decision BU
    // [Backup] (RF52, decisions CQ-CS)
    BackupFolder: string;        // '' = "Estrato Backups" next to the notebook
    BackupEvery: Integer;        // versions since the last backup; 0 = off
    BackupKeep: Integer;         // newest copies kept; 0 = all

    constructor Create(const AFileName: string);
    procedure Load;
    procedure Save;
    procedure Reset;
    property FileName: string read FFileName;

    { The .ini next to the executable if that folder is writable,
      otherwise in the user's config folder. }
    class function DefaultFileName: string;
  end;

function ClampZoom(Value: Integer): Integer;

implementation

uses
  IniFiles, uBackup;

function ClampZoom(Value: Integer): Integer;
begin
  if Value < MinZoom then
    Result := MinZoom
  else if Value > MaxZoom then
    Result := MaxZoom
  else
    Result := Value;
end;

function FolderIsWritable(const Folder: string): Boolean;
var
  Probe: string;
  Handle: THandle;
begin
  Probe := IncludeTrailingPathDelimiter(Folder) + '.estrato-write-test';
  Handle := FileCreate(Probe);
  Result := Handle <> THandle(-1);
  if Result then
  begin
    FileClose(Handle);
    DeleteFile(Probe);
  end;
end;

class function TSettings.DefaultFileName: string;
var
  ExeDir: string;
begin
  ExeDir := ExtractFilePath(ParamStr(0));
  if FileExists(ExeDir + SettingsFileName) or FolderIsWritable(ExeDir) then
    Exit(ExeDir + SettingsFileName);
  Result := IncludeTrailingPathDelimiter(GetAppConfigDir(False)) + SettingsFileName;
end;

constructor TSettings.Create(const AFileName: string);
begin
  inherited Create;
  FFileName := AFileName;
  Reset;
end;

procedure TSettings.Reset;
begin
  LastNotebook := '';
  WindowLeft := -1;
  WindowTop := -1;
  WindowWidth := 800;
  WindowHeight := 550;
  WindowMaximized := False;
  TreeWidth := 220;
  TreeVisible := True;
  FontName := 'Consolas';
  FontSize := 10;
  WordWrap := True;
  TreeFontSize := 0;
  Zoom := DefaultZoom;
  LockAfterMinutes := 10;
  LockOnMinimize := True;
  LockOnSuspend := True;
  CloseToTray := False;
  // Decision CX: not every Linux desktop has a tray, and a window sent to a
  // missing one could not be brought back.
  MinimizeToTray := {$IFDEF WINDOWS}True{$ELSE}False{$ENDIF};
  LockOnCloseToTray := True;
  Language := '';
  AlphabeticalTree := False;
  ConfirmTreeMoves := True;
  RememberSearchTerms := True;
  BackupFolder := '';
  BackupEvery := DefaultBackupEvery;
  BackupKeep := DefaultBackupKeep;
end;

procedure TSettings.Load;
var
  Ini: TIniFile;
begin
  Reset;
  if not FileExists(FFileName) then
    Exit;
  Ini := TIniFile.Create(FFileName);
  try
    LastNotebook := Ini.ReadString('Notebook', 'Last', LastNotebook);
    WindowLeft := Ini.ReadInteger('Window', 'Left', WindowLeft);
    WindowTop := Ini.ReadInteger('Window', 'Top', WindowTop);
    WindowWidth := Ini.ReadInteger('Window', 'Width', WindowWidth);
    WindowHeight := Ini.ReadInteger('Window', 'Height', WindowHeight);
    WindowMaximized := Ini.ReadBool('Window', 'Maximized', WindowMaximized);
    TreeWidth := Ini.ReadInteger('Window', 'TreeWidth', TreeWidth);
    TreeVisible := Ini.ReadBool('Window', 'TreeVisible', TreeVisible);
    FontName := Ini.ReadString('Editor', 'FontName', FontName);
    FontSize := Ini.ReadInteger('Editor', 'FontSize', FontSize);
    WordWrap := Ini.ReadBool('Editor', 'WordWrap', WordWrap);
    TreeFontSize := Ini.ReadInteger('Editor', 'TreeFontSize', TreeFontSize);
    if (TreeFontSize < 0) or (TreeFontSize > 72) then
      TreeFontSize := 0;
    Zoom := ClampZoom(Ini.ReadInteger('Editor', 'Zoom', Zoom));
    LockAfterMinutes := Ini.ReadInteger('Security', 'LockAfterMinutes', LockAfterMinutes);
    if LockAfterMinutes < 0 then
      LockAfterMinutes := 0;
    LockOnMinimize := Ini.ReadBool('Security', 'LockOnMinimize', LockOnMinimize);
    LockOnSuspend := Ini.ReadBool('Security', 'LockOnSuspend', LockOnSuspend);
    CloseToTray := Ini.ReadBool('Security', 'CloseToTray', CloseToTray);
    MinimizeToTray := Ini.ReadBool('Security', 'MinimizeToTray', MinimizeToTray);
    LockOnCloseToTray := Ini.ReadBool('Security', 'LockOnCloseToTray', LockOnCloseToTray);
    Language := Ini.ReadString('Interface', 'Language', Language);
    AlphabeticalTree := Ini.ReadBool('Interface', 'AlphabeticalTree', AlphabeticalTree);
    ConfirmTreeMoves := Ini.ReadBool('Interface', 'ConfirmTreeMoves', ConfirmTreeMoves);
    RememberSearchTerms := Ini.ReadBool('Interface', 'RememberSearchTerms', RememberSearchTerms);
    BackupFolder := Ini.ReadString('Backup', 'Folder', BackupFolder);
    BackupEvery := Ini.ReadInteger('Backup', 'EveryVersions', BackupEvery);
    if BackupEvery < 0 then
      BackupEvery := 0;
    BackupKeep := Ini.ReadInteger('Backup', 'KeepCopies', BackupKeep);
    if BackupKeep < 0 then
      BackupKeep := 0;
  finally
    Ini.Free;
  end;
end;

procedure TSettings.Save;
var
  Ini: TIniFile;
begin
  ForceDirectories(ExtractFilePath(FFileName));
  Ini := TIniFile.Create(FFileName);
  try
    Ini.WriteString('Notebook', 'Last', LastNotebook);
    Ini.WriteInteger('Window', 'Left', WindowLeft);
    Ini.WriteInteger('Window', 'Top', WindowTop);
    Ini.WriteInteger('Window', 'Width', WindowWidth);
    Ini.WriteInteger('Window', 'Height', WindowHeight);
    Ini.WriteBool('Window', 'Maximized', WindowMaximized);
    Ini.WriteInteger('Window', 'TreeWidth', TreeWidth);
    Ini.WriteBool('Window', 'TreeVisible', TreeVisible);
    Ini.WriteString('Editor', 'FontName', FontName);
    Ini.WriteInteger('Editor', 'FontSize', FontSize);
    Ini.WriteBool('Editor', 'WordWrap', WordWrap);
    Ini.WriteInteger('Editor', 'TreeFontSize', TreeFontSize);
    Ini.WriteInteger('Editor', 'Zoom', Zoom);
    Ini.WriteInteger('Security', 'LockAfterMinutes', LockAfterMinutes);
    Ini.WriteBool('Security', 'LockOnMinimize', LockOnMinimize);
    Ini.WriteBool('Security', 'LockOnSuspend', LockOnSuspend);
    Ini.WriteBool('Security', 'CloseToTray', CloseToTray);
    Ini.WriteBool('Security', 'MinimizeToTray', MinimizeToTray);
    Ini.WriteBool('Security', 'LockOnCloseToTray', LockOnCloseToTray);
    Ini.WriteString('Interface', 'Language', Language);
    Ini.WriteBool('Interface', 'AlphabeticalTree', AlphabeticalTree);
    Ini.WriteBool('Interface', 'ConfirmTreeMoves', ConfirmTreeMoves);
    Ini.WriteBool('Interface', 'RememberSearchTerms', RememberSearchTerms);
    Ini.WriteString('Backup', 'Folder', BackupFolder);
    Ini.WriteInteger('Backup', 'EveryVersions', BackupEvery);
    Ini.WriteInteger('Backup', 'KeepCopies', BackupKeep);
    Ini.UpdateFile;
  finally
    Ini.Free;
  end;
end;

end.
