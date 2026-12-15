unit uPreferencesForm;

{ Preferences (phase 7.3, decision CU): the options of the .ini in one
  dialog with the tabs General, Editor, Security and Backup. Nothing is
  changed before OK; the main window then applies what changed. The
  language applies after restarting Estrato (RF60). The Backup tab replaces
  the Backup Options dialog of phase 6.2. Built in code (decision AF). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, StdCtrls, ExtCtrls, ComCtrls,
  Spin, Dialogs, uSettings, uSession;

{ True when the user pressed OK; Settings then holds the new values (not
  saved: the caller saves and applies them). Session may be nil (no
  notebook open); NotebookPath is then ''. }
function ShowPreferences(Settings: TSettings; Session: TSession;
  const NotebookPath: string): Boolean;

implementation

uses
  LCLIntf, uBackup;

resourcestring
  SPrefsCaption = 'Preferences';
  STabGeneral = 'General';
  STabEditor = 'Editor';
  STabSecurity = 'Security';
  STabBackup = 'Backup';
  SOkButton = 'OK';
  SCancelButton = 'Cancel';
  // General
  SLanguageLabel = 'Language:';
  SLanguageSystem = 'System Language';
  SLanguageEnglish = 'English';
  SLanguagePortuguese = 'Português (Brasil)';
  SLanguageNote = 'A new language applies after restarting Estrato.';
  SSortCheck = 'Sort Pages Alphabetically';
  SConfirmCheck = 'Confirm Before Dragging or Reordering Pages';
  SRememberCheck = 'Remember Search Terms';
  // Editor
  SFontLabel = 'Font:';
  SSizeLabel = 'Size:';
  SWrapCheck = 'Word Wrap';
  STreeFontLabel = 'Tree Font Size:';
  STreeFontNote = '(0 = Windows default)';
  // Security
  SLockAfterLabel = 'Lock After';
  SLockMinutesLabel = 'Minutes Without Use (0 = Never)';
  SLockMinimizeCheck = 'Lock When Minimized';
  SLockSuspendCheck = 'Lock When the Computer Sleeps';
  SMinimizeTrayCheck = 'Minimize to the Tray';
  SCloseTrayCheck = 'Close to the Tray';
  SLockCloseTrayCheck = 'Lock When Closing to the Tray';
  // Backup (from the Backup Options dialog of phase 6.2)
  SFolderLabel = 'Backup Folder:';
  SBrowseButton = 'Browse...';
  SFolderHint = 'Leave it empty to use the folder "%s" next to the notebook.';
  SAutoCheck = 'Back Up Automatically Every';
  SVersionsLabel = 'Versions';
  SKeepLabel = 'Keep the Newest';
  SCopiesLabel = 'Copies (0 = Keep All)';
  SLastBackup = 'Last backup in this folder: version #%d, %s.';
  SNoBackup = 'There is no backup of this notebook in this folder yet.';
  SNoNotebook = 'Open a notebook to see its backups.';
  SOpenFolderButton = 'Open Folder';
  SChooseFolder = 'Backup Folder';
  SFolderMissing = 'The folder "%s" does not exist yet. It is created with the first backup.';

const
  LanguageCodes: array[0..2] of string = ('', 'en', 'pt_BR');

type
  TPreferencesForm = class(TForm)
  private
    FSession: TSession;
    FNotebookPath: string;
    FTabs: TPageControl;
    // General
    FLanguageCombo: TComboBox;
    FSortCheck, FConfirmCheck, FRememberCheck: TCheckBox;
    // Editor
    FFontCombo: TComboBox;
    FSizeSpin, FTreeFontSpin: TSpinEdit;
    FWrapCheck: TCheckBox;
    // Security
    FLockSpin: TSpinEdit;
    FLockMinimizeCheck, FLockSuspendCheck, FMinimizeTrayCheck: TCheckBox;
    FCloseTrayCheck, FLockCloseTrayCheck: TCheckBox;
    // Backup
    FFolderEdit: TEdit;
    FAutoCheck: TCheckBox;
    FEverySpin, FKeepSpin: TSpinEdit;
    FLastLabel: TLabel;
    function AddPage(const ACaption: string): TTabSheet;
    function AddRow(AParent: TWinControl; ATop: Integer): TPanel;
    function AddCheck(AParent: TWinControl; ATop: Integer; const ACaption: string;
      AChecked: Boolean): TCheckBox;
    function AddLabel(AParent: TWinControl; const ACaption: string): TLabel;
    function AddSpin(AParent: TWinControl; AMin, AMax, AValue: Integer): TSpinEdit;
    procedure BuildGeneral(Settings: TSettings);
    procedure BuildEditor(Settings: TSettings);
    procedure BuildSecurity(Settings: TSettings);
    procedure BuildBackup(Settings: TSettings);
    function CurrentFolder: string;
    procedure ShowLastBackup;
    procedure FolderEditingDone(Sender: TObject);
    procedure BrowseClick(Sender: TObject);
    procedure OpenFolderClick(Sender: TObject);
    procedure AutoClick(Sender: TObject);
    procedure CloseTrayClick(Sender: TObject);
  public
    constructor CreateFor(Settings: TSettings; ASession: TSession;
      const ANotebookPath: string);
    procedure SaveTo(Settings: TSettings);
  end;

function TPreferencesForm.AddPage(const ACaption: string): TTabSheet;
begin
  Result := FTabs.AddTabSheet;
  Result.Caption := ACaption;
  Result.ChildSizing.LeftRightSpacing := 10;
  Result.ChildSizing.TopBottomSpacing := 10;
end;

function TPreferencesForm.AddRow(AParent: TWinControl; ATop: Integer): TPanel;
begin
  Result := TPanel.Create(Self);
  Result.Parent := AParent;
  Result.Align := alTop;
  Result.Top := ATop;
  Result.BevelOuter := bvNone;
  Result.AutoSize := True;
  Result.BorderSpacing.Bottom := 8;
  Result.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Result.ChildSizing.ControlsPerLine := 10;
  Result.ChildSizing.HorizontalSpacing := 6;
end;

function TPreferencesForm.AddCheck(AParent: TWinControl; ATop: Integer;
  const ACaption: string; AChecked: Boolean): TCheckBox;
begin
  Result := TCheckBox.Create(Self);
  Result.Parent := AParent;
  Result.Align := alTop;
  Result.Top := ATop;
  Result.Caption := ACaption;
  Result.Checked := AChecked;
  Result.BorderSpacing.Bottom := 6;
end;

function TPreferencesForm.AddLabel(AParent: TWinControl; const ACaption: string): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := AParent;
  Result.Caption := ACaption;
  Result.Layout := tlCenter;
end;

function TPreferencesForm.AddSpin(AParent: TWinControl; AMin, AMax,
  AValue: Integer): TSpinEdit;
begin
  Result := TSpinEdit.Create(Self);
  Result.Parent := AParent;
  Result.MinValue := AMin;
  Result.MaxValue := AMax;
  Result.Value := AValue;
  // ChildSizing ignores Width: a minimum width instead.
  Result.Constraints.MinWidth := 70;
end;

constructor TPreferencesForm.CreateFor(Settings: TSettings; ASession: TSession;
  const ANotebookPath: string);
var
  Buttons: TPanel;
  OkButton, CancelButton: TButton;
begin
  inherited CreateNew(nil);
  FSession := ASession;
  FNotebookPath := ANotebookPath;
  Caption := SPrefsCaption;
  BorderStyle := bsDialog;
  Position := poMainFormCenter;
  Width := 560;
  Height := 400;
  BorderWidth := 8;

  Buttons := TPanel.Create(Self);
  Buttons.Parent := Self;
  Buttons.Align := alBottom;
  Buttons.BevelOuter := bvNone;
  Buttons.AutoSize := True;
  Buttons.BorderSpacing.Top := 8;
  CancelButton := TButton.Create(Self);
  CancelButton.Parent := Buttons;
  CancelButton.Align := alRight;
  CancelButton.AutoSize := True;
  CancelButton.Constraints.MinWidth := 75;
  CancelButton.Caption := SCancelButton;
  CancelButton.Cancel := True;
  CancelButton.ModalResult := mrCancel;
  OkButton := TButton.Create(Self);
  OkButton.Parent := Buttons;
  OkButton.Align := alRight;
  OkButton.AutoSize := True;
  OkButton.Constraints.MinWidth := 75;
  OkButton.BorderSpacing.Right := 6;
  OkButton.Caption := SOkButton;
  OkButton.Default := True;
  OkButton.ModalResult := mrOK;

  FTabs := TPageControl.Create(Self);
  FTabs.Parent := Self;
  FTabs.Align := alClient;

  BuildGeneral(Settings);
  BuildEditor(Settings);
  BuildSecurity(Settings);
  BuildBackup(Settings);
  FTabs.ActivePageIndex := 0;
end;

procedure TPreferencesForm.BuildGeneral(Settings: TSettings);
var
  Page: TTabSheet;
  Row: TPanel;
  Note: TLabel;
  I: Integer;
begin
  Page := AddPage(STabGeneral);
  Row := AddRow(Page, 0);
  AddLabel(Row, SLanguageLabel);
  FLanguageCombo := TComboBox.Create(Self);
  FLanguageCombo.Parent := Row;
  FLanguageCombo.Style := csDropDownList;
  FLanguageCombo.Constraints.MinWidth := 220;
  FLanguageCombo.Items.Add(SLanguageSystem);
  FLanguageCombo.Items.Add(SLanguageEnglish);
  FLanguageCombo.Items.Add(SLanguagePortuguese);
  FLanguageCombo.ItemIndex := 0;
  for I := Low(LanguageCodes) to High(LanguageCodes) do
    if SameText(LanguageCodes[I], Settings.Language) then
      FLanguageCombo.ItemIndex := I;
  Note := TLabel.Create(Self);
  Note.Parent := Page;
  Note.Align := alTop;
  Note.Top := 50;
  Note.Caption := SLanguageNote;
  Note.BorderSpacing.Bottom := 14;
  FSortCheck := AddCheck(Page, 100, SSortCheck, Settings.AlphabeticalTree);
  FConfirmCheck := AddCheck(Page, 150, SConfirmCheck, Settings.ConfirmTreeMoves);
  FRememberCheck := AddCheck(Page, 200, SRememberCheck, Settings.RememberSearchTerms);
end;

procedure TPreferencesForm.BuildEditor(Settings: TSettings);
var
  Page: TTabSheet;
  Row: TPanel;
  Fonts: TStringList;
begin
  Page := AddPage(STabEditor);
  Row := AddRow(Page, 0);
  AddLabel(Row, SFontLabel);
  FFontCombo := TComboBox.Create(Self);
  FFontCombo.Parent := Row;
  FFontCombo.Style := csDropDown;
  FFontCombo.Constraints.MinWidth := 240;
  Fonts := TStringList.Create;
  try
    Fonts.Assign(Screen.Fonts);
    Fonts.Sort;
    FFontCombo.Items.Assign(Fonts);
  finally
    Fonts.Free;
  end;
  FFontCombo.Text := Settings.FontName;
  AddLabel(Row, SSizeLabel);
  FSizeSpin := AddSpin(Row, 6, 72, Settings.FontSize);
  FWrapCheck := AddCheck(Page, 50, SWrapCheck, Settings.WordWrap);
  Row := AddRow(Page, 100);
  AddLabel(Row, STreeFontLabel);
  FTreeFontSpin := AddSpin(Row, 0, 72, Settings.TreeFontSize);
  AddLabel(Row, STreeFontNote);
end;

procedure TPreferencesForm.BuildSecurity(Settings: TSettings);
var
  Page: TTabSheet;
  Row: TPanel;
begin
  Page := AddPage(STabSecurity);
  Row := AddRow(Page, 0);
  AddLabel(Row, SLockAfterLabel);
  FLockSpin := AddSpin(Row, 0, 1440, Settings.LockAfterMinutes);
  AddLabel(Row, SLockMinutesLabel);
  FLockMinimizeCheck := AddCheck(Page, 50, SLockMinimizeCheck, Settings.LockOnMinimize);
  FLockSuspendCheck := AddCheck(Page, 100, SLockSuspendCheck, Settings.LockOnSuspend);
  FMinimizeTrayCheck := AddCheck(Page, 150, SMinimizeTrayCheck, Settings.MinimizeToTray);
  FCloseTrayCheck := AddCheck(Page, 200, SCloseTrayCheck, Settings.CloseToTray);
  FCloseTrayCheck.OnClick := @CloseTrayClick;
  FLockCloseTrayCheck := AddCheck(Page, 250, SLockCloseTrayCheck, Settings.LockOnCloseToTray);
  FLockCloseTrayCheck.BorderSpacing.Left := 20;
  CloseTrayClick(nil);
end;

procedure TPreferencesForm.BuildBackup(Settings: TSettings);
var
  Page: TTabSheet;
  Row: TPanel;
  FolderLabel, FolderHint: TLabel;
  Browse, OpenFolder: TButton;
begin
  Page := AddPage(STabBackup);
  FolderLabel := TLabel.Create(Self);
  FolderLabel.Parent := Page;
  FolderLabel.Align := alTop;
  FolderLabel.Top := 0;
  FolderLabel.Caption := SFolderLabel;
  FolderLabel.BorderSpacing.Bottom := 4;

  Row := TPanel.Create(Self);
  Row.Parent := Page;
  Row.Align := alTop;
  Row.Top := 50;
  Row.BevelOuter := bvNone;
  Row.AutoSize := True;
  Browse := TButton.Create(Self);
  Browse.Parent := Row;
  Browse.Align := alRight;
  Browse.AutoSize := True;
  Browse.Caption := SBrowseButton;
  Browse.OnClick := @BrowseClick;
  Browse.BorderSpacing.Left := 6;
  FFolderEdit := TEdit.Create(Self);
  FFolderEdit.Parent := Row;
  FFolderEdit.Align := alClient;
  FFolderEdit.Text := Settings.BackupFolder;
  if FNotebookPath <> '' then
    FFolderEdit.TextHint := DefaultBackupFolder(FNotebookPath);
  FFolderEdit.OnEditingDone := @FolderEditingDone;

  FolderHint := TLabel.Create(Self);
  FolderHint.Parent := Page;
  FolderHint.Align := alTop;
  FolderHint.Top := 100;
  FolderHint.WordWrap := True;
  FolderHint.Caption := Format(SFolderHint, [BackupFolderName]);
  FolderHint.BorderSpacing.Top := 4;
  FolderHint.BorderSpacing.Bottom := 12;

  Row := AddRow(Page, 150);
  FAutoCheck := TCheckBox.Create(Self);
  FAutoCheck.Parent := Row;
  FAutoCheck.Caption := SAutoCheck;
  FAutoCheck.Checked := Settings.BackupEvery > 0;
  FAutoCheck.OnClick := @AutoClick;
  if Settings.BackupEvery > 0 then
    FEverySpin := AddSpin(Row, 1, 100000, Settings.BackupEvery)
  else
    FEverySpin := AddSpin(Row, 1, 100000, DefaultBackupEvery);
  AddLabel(Row, SVersionsLabel);

  Row := AddRow(Page, 200);
  AddLabel(Row, SKeepLabel);
  FKeepSpin := AddSpin(Row, 0, 10000, Settings.BackupKeep);
  AddLabel(Row, SCopiesLabel);

  FLastLabel := TLabel.Create(Self);
  FLastLabel.Parent := Page;
  FLastLabel.Align := alTop;
  FLastLabel.Top := 250;
  FLastLabel.WordWrap := True;
  FLastLabel.BorderSpacing.Bottom := 8;

  Row := AddRow(Page, 300);
  OpenFolder := TButton.Create(Self);
  OpenFolder.Parent := Row;
  OpenFolder.AutoSize := True;
  OpenFolder.Caption := SOpenFolderButton;
  OpenFolder.OnClick := @OpenFolderClick;
  OpenFolder.Enabled := FNotebookPath <> '';

  AutoClick(nil);
  ShowLastBackup;
end;

function TPreferencesForm.CurrentFolder: string;
begin
  Result := ResolveBackupFolder(FFolderEdit.Text, FNotebookPath);
end;

procedure TPreferencesForm.ShowLastBackup;
var
  Backups: TBackupInfoArray;
  Newest: TBackupInfo;
begin
  if (FSession = nil) or (FNotebookPath = '') then
  begin
    FLastLabel.Caption := SNoNotebook;
    Exit;
  end;
  try
    Backups := ListBackups(CurrentFolder, FNotebookPath, FSession.Vault.NotebookId);
  except
    Backups := nil;
  end;
  if Length(Backups) = 0 then
    FLastLabel.Caption := SNoBackup
  else
  begin
    Newest := Backups[High(Backups)];
    FLastLabel.Caption := Format(SLastBackup, [Newest.Seq, DateTimeToStr(Newest.Stamp)]);
  end;
end;

procedure TPreferencesForm.FolderEditingDone(Sender: TObject);
begin
  ShowLastBackup;
end;

procedure TPreferencesForm.BrowseClick(Sender: TObject);
var
  Dialog: TSelectDirectoryDialog;
begin
  Dialog := TSelectDirectoryDialog.Create(Self);
  try
    Dialog.Title := SChooseFolder;
    if (FNotebookPath <> '') and DirectoryExists(CurrentFolder) then
      Dialog.InitialDir := CurrentFolder
    else if FNotebookPath <> '' then
      Dialog.InitialDir := ExtractFilePath(ExpandFileName(FNotebookPath));
    if Dialog.Execute then
    begin
      FFolderEdit.Text := Dialog.FileName;
      ShowLastBackup;
    end;
  finally
    Dialog.Free;
  end;
end;

procedure TPreferencesForm.OpenFolderClick(Sender: TObject);
begin
  if not DirectoryExists(CurrentFolder) then
  begin
    MessageDlg(Caption, Format(SFolderMissing, [CurrentFolder]), mtInformation, [mbOK], 0);
    Exit;
  end;
  OpenDocument(CurrentFolder);
end;

procedure TPreferencesForm.AutoClick(Sender: TObject);
begin
  FEverySpin.Enabled := FAutoCheck.Checked;
end;

procedure TPreferencesForm.CloseTrayClick(Sender: TObject);
begin
  // Decision BF: this option only matters when closing goes to the tray.
  FLockCloseTrayCheck.Enabled := FCloseTrayCheck.Checked;
end;

procedure TPreferencesForm.SaveTo(Settings: TSettings);
begin
  // General
  if FLanguageCombo.ItemIndex >= 0 then
    Settings.Language := LanguageCodes[FLanguageCombo.ItemIndex];
  Settings.AlphabeticalTree := FSortCheck.Checked;
  Settings.ConfirmTreeMoves := FConfirmCheck.Checked;
  Settings.RememberSearchTerms := FRememberCheck.Checked;
  // Editor
  if Trim(FFontCombo.Text) <> '' then
    Settings.FontName := Trim(FFontCombo.Text);
  Settings.FontSize := FSizeSpin.Value;
  Settings.WordWrap := FWrapCheck.Checked;
  Settings.TreeFontSize := FTreeFontSpin.Value;
  // Security
  Settings.LockAfterMinutes := FLockSpin.Value;
  Settings.LockOnMinimize := FLockMinimizeCheck.Checked;
  Settings.LockOnSuspend := FLockSuspendCheck.Checked;
  Settings.MinimizeToTray := FMinimizeTrayCheck.Checked;
  Settings.CloseToTray := FCloseTrayCheck.Checked;
  Settings.LockOnCloseToTray := FLockCloseTrayCheck.Checked;
  // Backup
  Settings.BackupFolder := Trim(FFolderEdit.Text);
  if FAutoCheck.Checked then
    Settings.BackupEvery := FEverySpin.Value
  else
    Settings.BackupEvery := 0;
  Settings.BackupKeep := FKeepSpin.Value;
end;

function ShowPreferences(Settings: TSettings; Session: TSession;
  const NotebookPath: string): Boolean;
var
  Form: TPreferencesForm;
begin
  Form := TPreferencesForm.CreateFor(Settings, Session, NotebookPath);
  try
    Result := Form.ShowModal = mrOK;
    if Result then
      Form.SaveTo(Settings);
  finally
    Form.Free;
  end;
end;

end.
