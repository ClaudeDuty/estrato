unit uMainForm;

{ Main window: toolbar, page tree, editor and status bar. Controls are
  built in code (decision AF); this unit only shows and forwards, all logic
  lives in TSession (CONTRIBUTING.md, rule 8).

  3.1: open or create a notebook, show the tree and the selected page
       (read-only).
  3.2: page operations in the tree (RF10-RF14): new page and subpage,
       rename in place, delete (asking about subpages), move by dragging or
       "Move to...", reorder, alphabetical view, page dates, F9.
  3.2b: titles typed in a dialog (no renaming in place); dragging and
       Ctrl+Up/Down ask first, unless turned off in the menu (decision
       AY). Captions in Title Case (decision AX).
  3.3: read and edit modes (RF24-RF27): Edit/Commit (Ctrl+E/Ctrl+S),
       optional commit message, Commit/Keep Draft/Discard when leaving,
       automatic drafts every 5 s (AS), the draft notice above the editor
       (AT), pages with a draft in bold (AU), Commit All Drafts, zoom of
       the editor (AV), Ctrl+D (AW), line and column in the status bar.
  3.4: lock (Ctrl+L, toolbar, menu, tray) and unlock inside the window
       (BB); automatic lock after inactivity, on minimizing and on suspend
       (RF03, AL), cancelling open dialogs (BC); an edit in progress is
       kept as a draft without asking (BA); tray icon with Open / Lock /
       Exit, minimizing and closing to the tray (RF08, BD).
  3.5a: Trash dialog and page history (decisions BG-BI).
  4.2: search window for the page (Ctrl+F, Ctrl+H, F3 / Shift+F3) and the
       results panel below the editor (decisions BM, BN, BQ).
  4.2b: Cancel next to Commit; Remember Search Terms and Clear Search
       History in the menu (decision BU).
  4.3: Find in Notebook results grouped by page; old versions and pages in
       the Trash open in the page history (RF33, decision BV).
  5.4: Notebook History in the menu (decisions BX, BY). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, ComCtrls, ExtCtrls,
  Menus, StdCtrls, LCLType, LMessages, uSettings, uSession, uNotebook, uSearch,
  uSearchForm, uNotebookSearch;

type
  { One line of the results panel (decision BQ). }
  TResultItem = record
    PageId: string;
    Title: string;
    Start, Length: Integer;   // uSearch positions in the text; 0 = whole page
    Commit: TBytes;           // an old version (opens the history)
    InTrash: Boolean;         // only in the history too
  end;

  { TMainForm }

  TMainForm = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
  private
    FSettings: TSettings;
    FSession: TSession;
    FFileName: string;
    FStarted: Boolean;
    FTreeLoaded: Boolean;      // first load of this notebook expands everything
    FToolBar: TToolBar;
    FMenuButton, FLockButton, FNewPageButton, FNewSubpageButton: TToolButton;
    FEditCommitButton: TToolButton;  // Edit in read mode, Commit in edit mode
    FHistoryButton, FSearchButton: TToolButton;
    // search (phase 4)
    FSearchForm: TSearchForm;
    FResultsPanel: TPanel;
    FResultsSplitter: TSplitter;
    FResultsTree: TTreeView;
    FResults: array of TResultItem;  // node.Data = index + 1
    FSuppressChar: Boolean;          // the WM_CHAR of a handled shortcut
    FMessageEdit: TEdit;             // commit message, only while editing (AI)
    FAppMenu, FTreeMenu: TPopupMenu;
    FCloseItem, FSortItem, FShowTreeItem, FCommitAllItem: TMenuItem;
    FClearHistoryItem: TMenuItem;
    FCancelEditButton: TToolButton;
    FLockItem, FTrayLockItem, FTrashItem, FNotebookHistoryItem: TMenuItem;
    FTrayMenu: TPopupMenu;
    FTray: TTrayIcon;
    // locked state (RF03)
    FLockPanel: TPanel;
    FLockName, FLockError: TLabel;
    FLockPassword: TEdit;
    FLockedSelect: string;           // page to show again after unlocking
    FLockedExpanded: TStringList;    // expanded pages to restore
    FTreeWasVisible: Boolean;
    FIdleTimer: TTimer;
    FLastInput: QWord;               // GetTickCount64 of the last input
    FRestoreState: TWindowState;     // state to restore from the tray
    FExiting: Boolean;               // a real exit, not closing to the tray
    FMoveUpItem, FMoveDownItem: TMenuItem;
    FTree: TTreeView;
    FSplitter: TSplitter;
    FEditorPanel: TPanel;
    FDraftBar: TPanel;               // decision AT
    FDraftLabel: TLabel;
    FBarCommitButton, FBarContinueButton: TButton;
    FEditor: TMemo;
    FStatus: TStatusBar;
    FStatusFull: array[0..5] of string;  // per panel, for the tooltip
    FStatusText: array[0..5] of string;  // per panel, and the width it needs
    FStatusWidth: array[0..5] of Integer;
    FDraftTimer: TTimer;
    // backup (phase 6.2, RF52)
    FBackupTimer: TTimer;
    FBackupNowItem: TMenuItem;
    FPasswordsItem: TMenuItem;       // phase 7.1
    FVerifyItem: TMenuItem;          // phase 7.2
    FBackupCheckedSeq: Int64;        // version last looked at; -1 = none yet
    FLastBackupSeq: Int64;           // newest backup's version; -1 = not read yet
    FDraftPages: TStringList;        // pages with a draft, bold in the tree (AU)
    // page in the editor and the edit mode
    FShownPageId: string;
    FEditing: Boolean;
    FEditPageId: string;
    FCommittedText: string;          // the page's text as the editor showed it
    FDraftDirty: Boolean;            // changed since the last draft save
    FDraftSavedAt: string;           // local time of the last draft save
    FDraftError: string;
    FPendingSelect: string;
    // node.Data = index into these three parallel lists
    FPageIds, FPageCreated, FPageModified: TStringList;
    FHintNode: TTreeNode;
    procedure BuildUi;
    function AddMenuItem(AMenu: TPopupMenu; const ACaption: string;
      AOnClick: TNotifyEvent): TMenuItem;
    function AddToolButton(const ACaption, AHint: string; AOnClick: TNotifyEvent): TToolButton;
    procedure MenuButtonClick(Sender: TObject);
    procedure RestoreWindow;
    procedure StoreWindow;
    procedure StartUp(Data: PtrInt);
    procedure OpenNotebook(const AFileName: string);
    procedure OpenOtherClick(Sender: TObject);
    procedure NewNotebookClick(Sender: TObject);
    procedure CloseNotebookClick(Sender: TObject);
    procedure ExitClick(Sender: TObject);
    procedure SetSession(ASession: TSession; const AFileName: string);
    procedure CloseSession;
    // tree
    procedure LoadTree;
    procedure ReloadTree(const SelectId: string);
    procedure AddChildren(Tree: TNotebookTree; const ParentId: string; ParentNode: TTreeNode);
    function NodeById(const PageId: string): TTreeNode;
    function NodeId(Node: TTreeNode): string;
    function SelectedPageId: string;
    procedure TreeChange(Sender: TObject; Node: TTreeNode);
    procedure TreeKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure TreeDragOver(Sender, Source: TObject; X, Y: Integer;
      State: TDragState; var Accept: Boolean);
    procedure TreeDragDrop(Sender, Source: TObject; X, Y: Integer);
    procedure TreeMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure TreeMenuPopup(Sender: TObject);
    // page operations (RF10-RF13)
    procedure CreatePage(AsSubpage: Boolean);
    procedure NewPageClick(Sender: TObject);
    procedure NewSubpageClick(Sender: TObject);
    procedure RenameClick(Sender: TObject);
    procedure DeleteClick(Sender: TObject);
    procedure MoveToClick(Sender: TObject);
    procedure MoveUpClick(Sender: TObject);
    procedure MoveDownClick(Sender: TObject);
    procedure MovePageTo(const PageId, NewParentId: string);
    function ConfirmMove(const AQuestion: string): Boolean;
    procedure SortClick(Sender: TObject);
    procedure ToggleTreeClick(Sender: TObject);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure ShowError(E: Exception);
    // page and status
    procedure ShowPage(const PageId: string);
    procedure ApplyEditorSettings;
    procedure SetPanelText(APanel: Integer; const AText: string; const AFull: string = '');
    {$IFNDEF WINDOWS}
    procedure FitStatusBar(Sender: TObject);
    {$ENDIF}
    procedure UpdateStatus;
    procedure UpdatePageStatus;
    procedure ShowOpeningNotices;
    // edit mode (RF24-RF26)
    procedure BuildDraftBar;
    procedure EditCommitClick(Sender: TObject);
    procedure EditClick(Sender: TObject);
    procedure CommitClick(Sender: TObject);
    procedure EnterEditMode(const ADraftText: string; AFromDraft: Boolean);
    function LeaveEditMode: Boolean;
    procedure EndEditUi;
    procedure SaveDraftNow;
    procedure DraftTimerTick(Sender: TObject);
    procedure ShowDraftBar(const ANotice: string; AWithActions: Boolean);
    procedure DraftCommitClick(Sender: TObject);
    procedure DraftContinueClick(Sender: TObject);
    procedure DraftDiscardClick(Sender: TObject);
    procedure CommitAllClick(Sender: TObject);
    procedure RefreshDrafts;
    procedure RefreshPageInfo(const PageId: string);
    procedure TreeChanging(Sender: TObject; Node: TTreeNode; var AllowChange: Boolean);
    procedure SelectLater(Data: PtrInt);
    procedure TreeCustomDrawItem(Sender: TCustomTreeView; Node: TTreeNode;
      State: TCustomDrawState; var DefaultDraw: Boolean);
    procedure EditorChange(Sender: TObject);
    procedure EditorKeyUp(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure EditorKeyPress(Sender: TObject; var Key: Char);
    procedure EditorMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure EditorMouseWheel(Sender: TObject; Shift: TShiftState;
      WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);
    procedure MessageKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure ApplyZoom(ANewZoom: Integer);
    procedure InsertDateTime;
    procedure UpdateEditControls;
    procedure UpdateModeStatus;
    procedure UpdateCaretStatus;
    // lock and tray (RF03, RF08)
    function Ready: Boolean;
    function NotebookLocked: Boolean;
    procedure BuildLockPanel;
    procedure BuildTray;
    procedure LockClick(Sender: TObject);
    procedure LockNotebook(AAuto: Boolean);
    procedure AutoLock;
    procedure CancelOpenDialogs;
    procedure SetLockedView(ALocked: Boolean);
    procedure UnlockClick(Sender: TObject);
    procedure LockPasswordKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure AppUserInput(Sender: TObject; Msg: Cardinal);
    procedure IdleTimerTick(Sender: TObject);
    procedure FormWindowStateChange(Sender: TObject);
    procedure HideLater(Data: PtrInt);
    procedure RestoreFromTray;
    procedure TrayOpenClick(Sender: TObject);
    procedure TrayMenuPopup(Sender: TObject);
    procedure UpdateTray;
    // Trash and history (phase 3.5a)
    procedure TrashClick(Sender: TObject);
    procedure HistoryClick(Sender: TObject);
    procedure NotebookHistoryClick(Sender: TObject);
    // search (phase 4.2)
    procedure BuildResultsPanel;
    procedure SearchClick(Sender: TObject);
    procedure ShowSearch(AReplace: Boolean);
    procedure ShowSearchAgain(Backwards: Boolean);
    procedure ResetSuppressChar(Data: PtrInt);
    // phase 4.2b
    procedure CancelEditClick(Sender: TObject);
    procedure RememberTermsChanged;
    procedure ClearHistoryClick(Sender: TObject);
    procedure ReloadSearchTerms;
    function SearchRequestEdit: Boolean;
    function SearchLeaveEdit: Boolean;
    procedure SearchNotebookReplaced(Sender: TObject);
    procedure SearchFindAll(const AText: UnicodeString; const Matches: TSearchMatchArray);
    procedure ClearResults;
    procedure ResultsDblClick(Sender: TObject);
    procedure ResultsKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure ResultsCloseClick(Sender: TObject);
    procedure OpenResult(AIndex: Integer);
    procedure SearchNotebookResults(const Hits: TNotebookHitArray);
    function AddResult(const APageId, ATitle: string; AStart, ALength: Integer;
      const ACommit: TBytes; AInTrash: Boolean): Integer;
    // backup (phase 6.2)
    function CurrentBackupFolder: string;
    function RunBackup(AAuto: Boolean): Boolean;
    procedure ResetBackupState;
    procedure BackupNowClick(Sender: TObject);
    procedure BackupTimerTick(Sender: TObject);
    // passwords (phase 7.1)
    procedure PasswordsClick(Sender: TObject);
    // integrity check (phase 7.2)
    procedure VerifyClick(Sender: TObject);
    // preferences (phase 7.3)
    procedure PreferencesClick(Sender: TObject);
  protected
    procedure WndProc(var TheMessage: TLMessage); override;
  end;

var
  MainForm: TMainForm;
  { Registered message another instance broadcasts to bring this one up
    (decision AG). Set by the program file. }
  ShowInstanceMessage: Cardinal = 0;

implementation

{$R *.lfm}

uses
  DateUtils, Math, uVault, uRepo, uActivityLog, uUnlockForm, uNewNotebookForm,
  uMoveToForm, uPageTitleForm, uFormUtils, uDrafts, uCrypto, uTrashForm,
  uHistoryForm, uNotebookHistoryForm, uBackup, uPreferencesForm, uPasswordsForm,
  uVerify, uVerifyForm;

resourcestring
  SAppTitle = 'Estrato';
  STitleWithFile = '%s - Estrato';
  SMenu = 'Menu';
  SMenuHint = 'Notebook menu';
  SNewNotebookItem = 'New Notebook...';
  SOpenNotebookItem = 'Open Notebook...';
  SCloseNotebookItem = 'Close Notebook';
  SSortItem = 'Sort Pages Alphabetically';
  SShowTreeItem = 'Show Page Tree'#9'F9';
  SExitItem = 'Exit';
  SNewPage = 'New Page';
  SNewPageHint = 'New page next to the selected one (Ctrl+N)';
  SNewSubpage = 'New Subpage';
  SNewSubpageHint = 'New page inside the selected one (Ctrl+Shift+N)';
  SNewPageItem = 'New Page...'#9'Ctrl+N';
  SNewSubpageItem = 'New Subpage...'#9'Ctrl+Shift+N';
  SRenameItem = 'Rename...'#9'F2';
  SDeleteItem = 'Move to Trash'#9'Del';
  SMoveToItem = 'Move to...';
  SMoveUpItem = 'Move Up'#9'Ctrl+Up';
  SMoveDownItem = 'Move Down'#9'Ctrl+Down';
  SNewPageCaption = 'New Page';
  SNewSubpageCaption = 'New Subpage in "%s"';
  SRenameCaption = 'Rename Page';
  SDeleteWithSubpages = '"%s" has subpages. What should happen to them?';
  SDeleteTakeThem = 'Move Them to the Trash Too';
  SDeleteKeepThem = 'Keep Them Here';
  SCancel = 'Cancel';
  SMoveButton = 'Move';
  SConfirmMoveInto = 'Move "%s" into "%s"?';
  SConfirmMoveToTop = 'Move "%s" to the top level?';
  SConfirmMoveAbove = 'Move "%s" above "%s"?';
  SConfirmMoveBelow = 'Move "%s" below "%s"?';
  SConfirmMoveNote = 'You can turn this question off in Menu > Preferences.';
  SMovedToTrash = 'Moved "%s" to the Trash';
  SEditButton = 'Edit';
  SEditHint = 'Edit this page (Ctrl+E)';
  SCommitButton = 'Commit';
  SCommitHint = 'Save this version and go back to reading (Ctrl+S)';
  SCommitMessageHint = 'Commit message (optional)';
  SCommitAllItem = 'Commit All Drafts';
  SCommittedDrafts = 'Committed %d drafts';
  SLeaveEdit = '"%s" has changes that are not committed.';
  SLeaveCommit = 'Commit';
  SLeaveKeepDraft = 'Keep Draft';
  SLeaveDiscard = 'Discard';
  SDraftNotice = 'Uncommitted draft from %s.';
  SDraftStaleNotice = 'Uncommitted draft from %s. The page changed after this draft was started.';
  SDraftDamaged = 'The draft of this page is damaged and cannot be read.';
  SDraftCommit = 'Commit';
  SDraftContinue = 'Continue Editing';
  SDraftDiscard = 'Discard';
  SConfirmDiscardDraft = 'Discard the draft of "%s"? Its text will be lost.';
  SStatusEditing = 'Editing';
  SStatusDraftSaved = 'Editing - draft saved %s';
  SStatusDraftFailed = 'Editing - draft not saved: %s';
  SStatusCaret = 'Ln %d, Col %d';
  SLockButton = 'Lock';
  SLockHint = 'Lock the notebook (Ctrl+L)';
  SLockItem = 'Lock'#9'Ctrl+L';
  SStatusLocked = 'Locked';
  SLockedTitle = 'This notebook is locked.';
  SLockedPrompt = 'Password:';
  SUnlockButton = 'Unlock';
  SCloseNotebookButton = 'Close Notebook';
  STrayOpen = 'Open';
  STrayLock = 'Lock';
  STrayExit = 'Exit';
  STrayHintLocked = 'Estrato (locked)';
  STrashItem = 'Trash...';
  SNotebookHistoryItem = 'Notebook History...';
  SPasswordsItem = 'Passwords...';
  SVerifyItem = 'Verify Integrity...';
  SBackupNowItem = 'Back Up Now';
  SPreferencesItem = 'Preferences...';
  SLanguageRestart = 'The new language applies the next time you start Estrato.';
  SBackupDone = 'Backup saved: %s';
  SBackupDoneRotated = 'Backup saved: %s (older backups removed: %d)';
  SAutoBackupFailed = 'Automatic backup failed: %s';
  SHistoryButton = 'History';
  SHistoryHint = 'Versions of this page (Ctrl+Shift+H)';
  SHistoryItem = 'Page History...'#9'Ctrl+Shift+H';
  SSearchButton = 'Search';
  SSearchHint = 'Find and replace in this page (Ctrl+F, Ctrl+H)';
  SResultsTitle = 'Search Results';
  SResultsClose = 'Close';
  SResultsPage = '%s (%d)';
  SResultLine = 'Line %d: %s';
  SResultVersion = '%s - version #%d, %s';
  SResultInTrash = '%s (in the Trash)';
  SCancelEditButton = 'Cancel';
  SCancelEditHint = 'Discard the changes and go back to reading';
  SConfirmCancelEdit = 'Discard the changes to "%s"? The text goes back to the last ' +
    'committed version. This cannot be undone.';
  SDiscardChangesButton = 'Discard Changes';
  SKeepEditingButton = 'Keep Editing';
  SClearHistoryItem = 'Clear Search History...';
  SConfirmClearHistory = 'Delete all the search terms saved in this notebook? ' +
    'This cannot be undone.';
  SClearButton = 'Delete';
  SForgetTerms = 'Search terms will no longer be saved. Also delete the ones ' +
    'already saved in this notebook?';
  SForgetDelete = 'Delete Them';
  SForgetKeep = 'Keep Them';
  SHistoryCleared = 'Search history cleared';
  SFailedAttemptsSinceLock = 'There were %d wrong password attempts since the ' +
    'notebook was last unlocked, the last one at %s.' + LineEnding + LineEnding +
    'If that was not you, someone may be trying to open your notebook.';
  SOpenFilter = 'Estrato Notebook (*.estrato)|*.estrato|All Files (*.*)|*.*';
  SStatusReadOnly = 'Read-only';
  SStatusNoNotebook = 'No notebook open';
  SStatusPageDates = 'Modified %s';
  SPageHint = 'Created: %s' + LineEnding + 'Modified: %s';
  SStatusVersion = 'Version #%d, %s';
  SStatusNoVersion = 'No versions yet';
  SStatusZoom = '%d%%';
  SStatusPrevious = 'Last opened: %s on %s';
  SStatusPreviousHere = 'Last opened: %s';
  SStatusFirstOpen = 'First opening';
  SWelcome = 'Welcome to Estrato.' + LineEnding + LineEnding +
    'Create a new notebook, or open one you already have?';
  SWelcomeNew = 'New Notebook';
  SWelcomeOpen = 'Open Notebook';
  SWelcomeLater = 'Later';
  SFailedAttempts = 'There were %d wrong password attempts since this notebook ' +
    'was last opened, the last one at %s.' + LineEnding + LineEnding +
    'If that was not you, someone may be trying to open your notebook.';
  SMigrated = 'This notebook was upgraded to the current format. A copy of the ' +
    'previous file was kept, still encrypted:' + LineEnding + '%s';

const
  // status bar panels
  PanelMode = 0;
  PanelCaret = 1;
  PanelPage = 2;
  PanelVersion = 3;
  PanelZoom = 4;
  PanelPrevious = 5;
  PanelPadding = 8;        // pixels at 96 dpi, added to the width of the text
  PanelModeMaxWidth = 300; // same; long messages are whole in the tooltip
  {$IFNDEF WINDOWS}
  StatusBarMargin = 24;    // same; borders and the size grip
  {$ENDIF}
  DraftInterval = 5000;  // ms (decision AS)
  IdleCheckInterval = 10000;  // ms
  BackupCheckInterval = 2000; // ms: looks for new versions (decision CQ)
  {$IFDEF WINDOWS}
  WM_POWERBROADCAST = $0218;
  PBT_APMSUSPEND = $0004;
  WM_QUERYENDSESSION = $0011;
  {$ENDIF}
  ZoomStep = 10;         // percent

function UtcToLocalText(const Utc: string): string;
var
  Value: TDateTime;
begin
  if TryParseUtcIso(Utc, Value) then
    Result := DateTimeToStr(UniversalTimeToLocal(Value))
  else
    Result := Utc;
end;

{ Local date and time without seconds, for the draft notice and the status bar. }
function UtcToLocalShort(const Utc: string): string;
var
  Value: TDateTime;
begin
  if TryParseUtcIso(Utc, Value) then
    Result := FormatDateTime('ddddd t', UniversalTimeToLocal(Value))
  else
    Result := Utc;
end;

{ TMainForm }

procedure TMainForm.FormCreate(Sender: TObject);
begin
  FSettings := TSettings.Create(TSettings.DefaultFileName);
  FSettings.Load;
  FPageIds := TStringList.Create;
  FPageCreated := TStringList.Create;
  FPageModified := TStringList.Create;
  FDraftPages := TStringList.Create;
  FDraftPages.Sorted := True;
  FLockedExpanded := TStringList.Create;
  FRestoreState := wsNormal;
  BuildUi;
  RestoreWindow;
  ApplyEditorSettings;
  UpdateStatus;
end;

procedure TMainForm.FormDestroy(Sender: TObject);
begin
  Application.RemoveAsyncCalls(Self);
  Application.RemoveOnUserInputHandler(@AppUserInput);
  FTray.Visible := False;
  CloseSession;
  FLockedExpanded.Free;
  FDraftPages.Free;
  FPageModified.Free;
  FPageCreated.Free;
  FPageIds.Free;
  FSettings.Free;
end;

procedure TMainForm.FormShow(Sender: TObject);
begin
  if FStarted then
    Exit;
  FStarted := True;
  // After the window is on screen.
  Application.QueueAsyncCall(@StartUp, 0);
end;

procedure TMainForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  StoreWindow;
  try
    FSettings.Save;
  except
    // Settings are a convenience; never block closing for them.
  end;
  CloseSession;
end;

function TMainForm.AddMenuItem(AMenu: TPopupMenu; const ACaption: string;
  AOnClick: TNotifyEvent): TMenuItem;
begin
  Result := TMenuItem.Create(AMenu);
  Result.Caption := ACaption;
  Result.OnClick := AOnClick;
  AMenu.Items.Add(Result);
end;

function TMainForm.AddToolButton(const ACaption, AHint: string;
  AOnClick: TNotifyEvent): TToolButton;
begin
  Result := TToolButton.Create(FToolBar);
  Result.Parent := FToolBar;
  Result.Caption := ACaption;
  Result.Hint := AHint;
  Result.ShowHint := True;
  Result.OnClick := AOnClick;
  // Toolbars add buttons on the left; put each new one after the others.
  Result.Left := FToolBar.Width;
end;

procedure TMainForm.BuildUi;
begin
  Caption := SAppTitle;
  Constraints.MinWidth := 500;
  Constraints.MinHeight := 350;
  KeyPreview := True;
  OnKeyDown := @FormKeyDown;
  OnCloseQuery := @FormCloseQuery;
  OnWindowStateChange := @FormWindowStateChange;

  FAppMenu := TPopupMenu.Create(Self);
  AddMenuItem(FAppMenu, SNewNotebookItem, @NewNotebookClick);
  AddMenuItem(FAppMenu, SOpenNotebookItem, @OpenOtherClick);
  FCloseItem := AddMenuItem(FAppMenu, SCloseNotebookItem, @CloseNotebookClick);
  FLockItem := AddMenuItem(FAppMenu, SLockItem, @LockClick);
  AddMenuItem(FAppMenu, '-', nil);
  FCommitAllItem := AddMenuItem(FAppMenu, SCommitAllItem, @CommitAllClick);
  FTrashItem := AddMenuItem(FAppMenu, STrashItem, @TrashClick);
  FNotebookHistoryItem := AddMenuItem(FAppMenu, SNotebookHistoryItem, @NotebookHistoryClick);
  FBackupNowItem := AddMenuItem(FAppMenu, SBackupNowItem, @BackupNowClick);
  FPasswordsItem := AddMenuItem(FAppMenu, SPasswordsItem, @PasswordsClick);
  FVerifyItem := AddMenuItem(FAppMenu, SVerifyItem, @VerifyClick);
  AddMenuItem(FAppMenu, SPreferencesItem, @PreferencesClick);
  AddMenuItem(FAppMenu, '-', nil);
  FSortItem := AddMenuItem(FAppMenu, SSortItem, @SortClick);
  FClearHistoryItem := AddMenuItem(FAppMenu, SClearHistoryItem, @ClearHistoryClick);
  FShowTreeItem := AddMenuItem(FAppMenu, SShowTreeItem, @ToggleTreeClick);
  AddMenuItem(FAppMenu, '-', nil);
  AddMenuItem(FAppMenu, SExitItem, @ExitClick);

  FTreeMenu := TPopupMenu.Create(Self);
  FTreeMenu.OnPopup := @TreeMenuPopup;
  AddMenuItem(FTreeMenu, SNewPageItem, @NewPageClick);
  AddMenuItem(FTreeMenu, SNewSubpageItem, @NewSubpageClick);
  AddMenuItem(FTreeMenu, '-', nil);
  AddMenuItem(FTreeMenu, SRenameItem, @RenameClick);
  AddMenuItem(FTreeMenu, SMoveToItem, @MoveToClick);
  AddMenuItem(FTreeMenu, SHistoryItem, @HistoryClick);
  FMoveUpItem := AddMenuItem(FTreeMenu, SMoveUpItem, @MoveUpClick);
  FMoveDownItem := AddMenuItem(FTreeMenu, SMoveDownItem, @MoveDownClick);
  AddMenuItem(FTreeMenu, '-', nil);
  AddMenuItem(FTreeMenu, SDeleteItem, @DeleteClick);

  FToolBar := TToolBar.Create(Self);
  FToolBar.Parent := Self;
  FToolBar.Align := alTop;
  FToolBar.ShowCaptions := True;
  FToolBar.AutoSize := True;
  FToolBar.EdgeBorders := [];
  FMenuButton := AddToolButton(SMenu, SMenuHint, @MenuButtonClick);
  // Decision BE: Lock right after Menu, away from the message field that
  // comes and goes at the end.
  FLockButton := AddToolButton(SLockButton, SLockHint, @LockClick);
  with AddToolButton('', '', nil) do
    Style := tbsDivider;
  FNewPageButton := AddToolButton(SNewPage, SNewPageHint, @NewPageClick);
  FNewSubpageButton := AddToolButton(SNewSubpage, SNewSubpageHint, @NewSubpageClick);
  with AddToolButton('', '', nil) do
    Style := tbsDivider;
  // Edit and Commit share one button that changes with the mode.
  // Decision BI: History before Edit/Commit, away from the message field.
  FSearchButton := AddToolButton(SSearchButton, SSearchHint, @SearchClick);
  FHistoryButton := AddToolButton(SHistoryButton, SHistoryHint, @HistoryClick);
  FEditCommitButton := AddToolButton(SEditButton, SEditHint, @EditCommitClick);
  // Next to Commit, only while editing (decision BU).
  FCancelEditButton := AddToolButton(SCancelEditButton, SCancelEditHint, @CancelEditClick);
  FCancelEditButton.Visible := False;
  FMessageEdit := TEdit.Create(FToolBar);
  FMessageEdit.Parent := FToolBar;
  FMessageEdit.Width := 260;
  FMessageEdit.TextHint := SCommitMessageHint;
  FMessageEdit.OnKeyDown := @MessageKeyDown;
  FMessageEdit.Left := FToolBar.Width;
  FMessageEdit.Visible := False;

  FStatus := TStatusBar.Create(Self);
  FStatus.Parent := Self;
  FStatus.Align := alBottom;
  FStatus.SimplePanel := False;
  FStatus.ShowHint := True;
  // Mode, line and column, page (RF14), version, zoom, previous opening
  // (RF74). SetPanelText fits each one to its text.
  while FStatus.Panels.Count < Length(FStatusFull) do
    FStatus.Panels.Add.Width := 0;
  {$IFNDEF WINDOWS}
  FStatus.OnResize := @FitStatusBar;
  {$ENDIF}

  FTree := TTreeView.Create(Self);
  FTree.Parent := Self;
  FTree.Align := alLeft;
  FTree.Width := FSettings.TreeWidth;
  FTree.ReadOnly := True;  // titles change only through the dialog (decision AY)
  FTree.HideSelection := False;
  FTree.RightClickSelect := True;
  FTree.PopupMenu := FTreeMenu;
  FTree.DragMode := dmAutomatic;
  FTree.ShowHint := True;
  FTree.OnChange := @TreeChange;
  FTree.OnChanging := @TreeChanging;
  FTree.OnCustomDrawItem := @TreeCustomDrawItem;
  FTree.OnKeyDown := @TreeKeyDown;
  FTree.OnDragOver := @TreeDragOver;
  FTree.OnDragDrop := @TreeDragDrop;
  FTree.OnMouseMove := @TreeMouseMove;

  FSplitter := TSplitter.Create(Self);
  FSplitter.Parent := Self;
  FSplitter.Align := alLeft;
  FSplitter.Left := FTree.Width + 1;

  FEditorPanel := TPanel.Create(Self);
  FEditorPanel.Parent := Self;
  FEditorPanel.Align := alClient;
  FEditorPanel.BevelOuter := bvNone;
  BuildDraftBar;

  // Decision AN: the native Windows edit control, like Notepad, with
  // Estrato's word boundaries for double click and Ctrl+arrows.
  FEditor := TWordBreakMemo.Create(Self);
  FEditor.Parent := FEditorPanel;
  FEditor.Align := alClient;
  FEditor.ReadOnly := True;  // RF24: pages always open read-only
  FEditor.WantTabs := True;
  FEditor.HideSelection := False;  // a match stays visible while searching
  FEditor.WantReturns := True;
  FEditor.Color := clWindow;
  FEditor.BorderStyle := bsNone;
  FEditor.Lines.Clear;
  FEditor.OnChange := @EditorChange;
  FEditor.OnKeyUp := @EditorKeyUp;
  FEditor.OnKeyPress := @EditorKeyPress;
  FEditor.OnMouseUp := @EditorMouseUp;
  FEditor.OnMouseWheel := @EditorMouseWheel;
  BuildResultsPanel;

  FDraftTimer := TTimer.Create(Self);
  FDraftTimer.Enabled := False;
  FDraftTimer.Interval := DraftInterval;
  FDraftTimer.OnTimer := @DraftTimerTick;

  // Decision CQ: the automatic backup is checked shortly after each commit.
  ResetBackupState;
  FBackupTimer := TTimer.Create(Self);
  FBackupTimer.Interval := BackupCheckInterval;
  FBackupTimer.OnTimer := @BackupTimerTick;
  FBackupTimer.Enabled := True;

  BuildLockPanel;
  BuildTray;
  FIdleTimer := TTimer.Create(Self);
  FIdleTimer.Interval := IdleCheckInterval;
  FIdleTimer.OnTimer := @IdleTimerTick;
  FIdleTimer.Enabled := True;
  FLastInput := GetTickCount64;
  Application.AddOnUserInputHandler(@AppUserInput);
end;

procedure TMainForm.BuildDraftBar;

  function AddBarButton(const ACaption: string; ALeft: Integer;
    AOnClick: TNotifyEvent): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := FDraftBar;
    Result.Align := alRight;
    Result.Left := ALeft;  // keeps the three buttons in this order
    Result.AutoSize := True;
    Result.Caption := ACaption;
    Result.BorderSpacing.Left := 6;
    Result.OnClick := AOnClick;
  end;

begin
  FDraftBar := TPanel.Create(Self);
  FDraftBar.Parent := FEditorPanel;
  FDraftBar.Align := alTop;
  FDraftBar.BevelOuter := bvNone;
  FDraftBar.AutoSize := True;
  FDraftBar.BorderWidth := 4;
  FDraftBar.ParentBackground := False;
  FDraftBar.Color := clInfoBk;
  FDraftBar.Visible := False;
  FBarCommitButton := AddBarButton(SDraftCommit, 1000, @DraftCommitClick);
  FBarContinueButton := AddBarButton(SDraftContinue, 1100, @DraftContinueClick);
  AddBarButton(SDraftDiscard, 1200, @DraftDiscardClick);
  FDraftLabel := TLabel.Create(Self);
  FDraftLabel.Parent := FDraftBar;
  FDraftLabel.Align := alClient;
  FDraftLabel.Layout := tlCenter;
  FDraftLabel.Font.Color := clInfoText;
  FDraftLabel.BorderSpacing.Left := 4;
end;

procedure TMainForm.MenuButtonClick(Sender: TObject);
var
  P: TPoint;
begin
  FCloseItem.Enabled := FSession <> nil;
  FCommitAllItem.Enabled := Ready and (FDraftPages.Count > 0);
  FLockItem.Enabled := Ready;
  FBackupNowItem.Enabled := Ready;
  FPasswordsItem.Enabled := Ready;
  FVerifyItem.Enabled := Ready;
  FTrashItem.Enabled := Ready;
  FNotebookHistoryItem.Enabled := Ready;
  FShowTreeItem.Enabled := not NotebookLocked;
  FSortItem.Checked := FSettings.AlphabeticalTree;
  FClearHistoryItem.Enabled := Ready;
  FShowTreeItem.Checked := FTree.Visible;
  P := FMenuButton.ClientToScreen(Point(0, FMenuButton.Height));
  FAppMenu.PopUp(P.X, P.Y);
end;

procedure TMainForm.RestoreWindow;
begin
  if (FSettings.WindowLeft >= 0) and (FSettings.WindowTop >= 0) then
  begin
    Position := poDesigned;
    SetBounds(FSettings.WindowLeft, FSettings.WindowTop,
      FSettings.WindowWidth, FSettings.WindowHeight);
  end
  else
  begin
    Width := FSettings.WindowWidth;
    Height := FSettings.WindowHeight;
  end;
  if FSettings.WindowMaximized then
    WindowState := wsMaximized;
  FTree.Visible := FSettings.TreeVisible;
  FSplitter.Visible := FSettings.TreeVisible;
end;

procedure TMainForm.StoreWindow;
begin
  FSettings.WindowMaximized := (WindowState = wsMaximized) or
    ((WindowState = wsMinimized) and (FRestoreState = wsMaximized));
  if WindowState = wsNormal then
  begin
    FSettings.WindowLeft := Left;
    FSettings.WindowTop := Top;
    FSettings.WindowWidth := Width;
    FSettings.WindowHeight := Height;
  end;
  FSettings.TreeWidth := FTree.Width;
  if FLockPanel.Visible then
    FSettings.TreeVisible := FTreeWasVisible
  else
    FSettings.TreeVisible := FTree.Visible;
end;

procedure TMainForm.ApplyEditorSettings;
begin
  // Decision AV: the tree has its own font size (0 = the system default).
  FTree.Font.Size := FSettings.TreeFontSize;
  FEditor.Font.Name := FSettings.FontName;
  FEditor.Font.Size := Round(FSettings.FontSize * FSettings.Zoom / 100);
  // RF20: automatic line wrap on or off.
  FEditor.WordWrap := FSettings.WordWrap;
  if FSettings.WordWrap then
    FEditor.ScrollBars := ssAutoVertical
  else
    FEditor.ScrollBars := ssAutoBoth;
end;

procedure TMainForm.StartUp(Data: PtrInt);
var
  Choice: Integer;
begin
  if (FSettings.LastNotebook <> '') and FileExists(FSettings.LastNotebook) then
  begin
    OpenNotebook(FSettings.LastNotebook);
    Exit;
  end;
  Choice := QuestionDlg(SAppTitle, SWelcome, mtInformation,
    [mrYes, SWelcomeNew, mrNo, SWelcomeOpen, mrCancel, SWelcomeLater], 0);
  case Choice of
    mrYes: NewNotebookClick(nil);
    mrNo: OpenOtherClick(nil);
  end;
end;

procedure TMainForm.OpenNotebook(const AFileName: string);
var
  Session: TSession;
begin
  case ShowUnlockDialog(AFileName, Session) of
    ucOpened: SetSession(Session, AFileName);
    ucNewNotebook: NewNotebookClick(nil);
    ucOtherNotebook: OpenOtherClick(nil);
    ucCancel: ;
  end;
end;

procedure TMainForm.OpenOtherClick(Sender: TObject);
var
  Dialog: TOpenDialog;
begin
  if not LeaveEditMode then
    Exit;
  Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Filter := SOpenFilter;
    Dialog.InitialDir := AppFolder;
    Dialog.Options := Dialog.Options + [ofFileMustExist];
    if Dialog.Execute then
      OpenNotebook(Dialog.FileName);
  finally
    Dialog.Free;
  end;
end;

procedure TMainForm.NewNotebookClick(Sender: TObject);
var
  Session: TSession;
  NewFile: string;
begin
  if not LeaveEditMode then
    Exit;
  if ShowNewNotebookDialog(Session, NewFile) then
    SetSession(Session, NewFile);
end;

procedure TMainForm.CloseNotebookClick(Sender: TObject);
begin
  if LeaveEditMode then
    CloseSession;
end;

procedure TMainForm.ExitClick(Sender: TObject);
begin
  // A real exit, also when closing goes to the tray.
  if FEditing then
    RestoreFromTray;  // the question about the edit must be seen
  FExiting := True;
  try
    Close;
  finally
    FExiting := False;
  end;
end;

procedure TMainForm.SetSession(ASession: TSession; const AFileName: string);
begin
  CloseSession;
  FSession := ASession;
  FFileName := AFileName;
  FSettings.LastNotebook := AFileName;  // RF02: only the path, never the password
  Caption := Format(STitleWithFile, [ChangeFileExt(ExtractFileName(AFileName), '')]);
  RefreshDrafts;
  LoadTree;
  UpdateStatus;
  UpdateTray;
  if Assigned(FSearchForm) then
    FSearchForm.Session := FSession;
  ShowOpeningNotices;
end;

procedure TMainForm.CloseSession;
begin
  if FEditing and (FSession <> nil) then
  begin
    // Closing without the question (window destroyed, another notebook
    // opened): the text is kept as a draft, never lost.
    try
      if FEditor.Text <> FCommittedText then
        FSession.KeepDraft(FEditPageId, FEditor.Text)
      else
        FSession.DiscardEdit(FEditPageId);
    except
      // The last automatic draft is still there.
    end;
  end;
  if FEditing then
    EndEditUi;
  if Assigned(FDraftBar) then
    FDraftBar.Visible := False;
  if Assigned(FDraftPages) then
    FDraftPages.Clear;
  if Assigned(FLockedExpanded) then
    FLockedExpanded.Clear;
  FLockedSelect := '';
  if Assigned(FLockPanel) and FLockPanel.Visible then
    SetLockedView(False);
  if Assigned(FSearchForm) then
  begin
    FSearchForm.Hide;
    FSearchForm.Session := nil;
  end;
  if Assigned(FResultsTree) then
    ClearResults;
  FShownPageId := '';
  FEditor.Lines.Clear;
  if Assigned(FTree) then
    FTree.Items.Clear;
  if Assigned(FPageIds) then
  begin
    FPageIds.Clear;
    FPageCreated.Clear;
    FPageModified.Clear;
  end;
  FHintNode := nil;
  FTreeLoaded := False;
  FreeAndNil(FSession);
  FFileName := '';
  ResetBackupState;
  Caption := SAppTitle;
  if Assigned(FStatus) then
    UpdateStatus;
  if Assigned(FTray) then
    UpdateTray;
end;

procedure TMainForm.ShowError(E: Exception);
begin
  MessageDlg(E.Message, mtError, [mbOK], 0);
end;

{ ---------- tree ---------- }

procedure TMainForm.AddChildren(Tree: TNotebookTree; const ParentId: string;
  ParentNode: TTreeNode);
var
  Kids: TPageIndexArray;
  Titles: array of string;
  I, J, TmpIndex: Integer;
  TmpTitle: string;
  Node: TTreeNode;
begin
  Kids := Tree.Children(ParentId, False);
  Titles := nil;
  SetLength(Titles, Length(Kids));
  for I := 0 to High(Kids) do
    Titles[I] := FSession.Repo.GetTitle(Tree[Kids[I]]);

  // Decision Q: alphabetical order is only a way of showing the tree.
  if FSettings.AlphabeticalTree then
    for I := 1 to High(Kids) do
    begin
      J := I;
      while (J > 0) and (AnsiCompareText(Titles[J], Titles[J - 1]) < 0) do
      begin
        TmpTitle := Titles[J];
        Titles[J] := Titles[J - 1];
        Titles[J - 1] := TmpTitle;
        TmpIndex := Kids[J];
        Kids[J] := Kids[J - 1];
        Kids[J - 1] := TmpIndex;
        Dec(J);
      end;
    end;

  for I := 0 to High(Kids) do
  begin
    FPageIds.Add(Tree[Kids[I]].Id);
    FPageCreated.Add(Tree[Kids[I]].CreatedAt);
    FPageModified.Add(Tree[Kids[I]].ModifiedAt);
    Node := FTree.Items.AddChildObject(ParentNode, Titles[I],
      Pointer(PtrInt(FPageIds.Count - 1)));
    AddChildren(Tree, Tree[Kids[I]].Id, Node);
  end;
end;

function TMainForm.NodeId(Node: TTreeNode): string;
begin
  if Node = nil then
    Result := ''
  else
    Result := FPageIds[PtrInt(Node.Data)];
end;

function TMainForm.NodeById(const PageId: string): TTreeNode;
var
  I: Integer;
begin
  for I := 0 to FTree.Items.Count - 1 do
    if NodeId(FTree.Items[I]) = PageId then
      Exit(FTree.Items[I]);
  Result := nil;
end;

function TMainForm.SelectedPageId: string;
begin
  Result := NodeId(FTree.Selected);
end;

procedure TMainForm.LoadTree;
begin
  ReloadTree('');
end;

{ Rebuilds the tree from HEAD, keeping expanded pages expanded, and selects
  SelectId (or the first page). }
procedure TMainForm.ReloadTree(const SelectId: string);
var
  Tree: TNotebookTree;
  Expanded: TStringList;
  I: Integer;
  Node: TTreeNode;
begin
  Expanded := TStringList.Create;
  try
    for I := 0 to FTree.Items.Count - 1 do
      if FTree.Items[I].Expanded then
        Expanded.Add(NodeId(FTree.Items[I]));
    if (FTree.Items.Count = 0) and (FLockedExpanded.Count > 0) then
    begin
      // Back from the lock: the tree was emptied, its state kept here.
      Expanded.Assign(FLockedExpanded);
      FLockedExpanded.Clear;
    end;

    FHintNode := nil;
    FTree.Items.BeginUpdate;
    try
      FTree.Items.Clear;
      FPageIds.Clear;
      FPageCreated.Clear;
      FPageModified.Clear;
      if not Ready then
        Exit;
      Tree := FSession.Repo.LoadTree;
      try
        AddChildren(Tree, '', nil);
      finally
        Tree.Free;
      end;
      if not FTreeLoaded then
        FTree.FullExpand
      else
        for I := 0 to FTree.Items.Count - 1 do
          if Expanded.IndexOf(NodeId(FTree.Items[I])) >= 0 then
            FTree.Items[I].Expanded := True;
      FTreeLoaded := True;
    finally
      FTree.Items.EndUpdate;
    end;
  finally
    Expanded.Free;
  end;

  Node := NodeById(SelectId);
  if (Node = nil) and (FTree.Items.Count > 0) then
    Node := FTree.Items[0];
  if Node <> nil then
  begin
    Node.MakeVisible;
    FTree.Selected := Node;
  end
  else
    ShowPage('');
end;

procedure TMainForm.TreeChange(Sender: TObject; Node: TTreeNode);
begin
  // While editing, the selection stays on the page being edited (see
  // TreeChanging); a rebuilt tree must not reload its text.
  if FEditing then
  begin
    UpdatePageStatus;
    Exit;
  end;
  ShowPage(SelectedPageId);
end;

procedure TMainForm.TreeChanging(Sender: TObject; Node: TTreeNode;
  var AllowChange: Boolean);
begin
  if not FEditing or (Node = nil) or (NodeId(Node) = FEditPageId) then
    Exit;
  // Another page while editing: ask first, after the click has finished.
  AllowChange := False;
  FPendingSelect := NodeId(Node);
  Application.QueueAsyncCall(@SelectLater, 0);
end;

procedure TMainForm.SelectLater(Data: PtrInt);
var
  Node: TTreeNode;
begin
  if not LeaveEditMode then
    Exit;
  Node := NodeById(FPendingSelect);
  if Node <> nil then
    FTree.Selected := Node;
end;

procedure TMainForm.TreeCustomDrawItem(Sender: TCustomTreeView; Node: TTreeNode;
  State: TCustomDrawState; var DefaultDraw: Boolean);
begin
  // Decision AU: pages with an uncommitted draft in bold.
  if FDraftPages.IndexOf(NodeId(Node)) >= 0 then
    Sender.Canvas.Font.Style := [fsBold]
  else
    Sender.Canvas.Font.Style := [];
  DefaultDraw := True;
end;

procedure TMainForm.TreeKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_DELETE) and (Shift = []) then
    DeleteClick(nil)
  else if (Key = VK_F2) and (Shift = []) then
    RenameClick(nil)
  else if (Key = VK_UP) and (Shift = [ssCtrl]) then
    MoveUpClick(nil)
  else if (Key = VK_DOWN) and (Shift = [ssCtrl]) then
    MoveDownClick(nil)
  else
    Exit;
  Key := 0;
end;

procedure TMainForm.TreeDragOver(Sender, Source: TObject; X, Y: Integer;
  State: TDragState; var Accept: Boolean);
var
  Target, Dragged: TTreeNode;
begin
  Accept := False;
  // While editing the selection is held on the edited page, so a drag
  // would carry that page, not the one under the mouse.
  if FEditing or (Source <> FTree) or (FTree.Selected = nil) then
    Exit;
  Dragged := FTree.Selected;
  Target := FTree.GetNodeAt(X, Y);
  // Not onto itself or into one of its own subpages.
  Accept := (Target = nil) or ((Target <> Dragged) and not Target.HasAsParent(Dragged));
end;

procedure TMainForm.TreeDragDrop(Sender, Source: TObject; X, Y: Integer);
var
  Target, Dragged: TTreeNode;
  Question: string;
begin
  // Decision AQ: dropped on a page = becomes its subpage; on empty space =
  // top level.
  Dragged := FTree.Selected;
  if Dragged = nil then
    Exit;
  Target := FTree.GetNodeAt(X, Y);
  if NodeId(Dragged.Parent) = NodeId(Target) then
    Exit;  // already there
  if not LeaveEditMode then
    Exit;
  // Decision AY: ask first, so a slip of the mouse is not committed.
  if Target = nil then
    Question := Format(SConfirmMoveToTop, [Dragged.Text])
  else
    Question := Format(SConfirmMoveInto, [Dragged.Text, Target.Text]);
  if ConfirmMove(Question) then
    MovePageTo(NodeId(Dragged), NodeId(Target));
end;

procedure TMainForm.TreeMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  Node: TTreeNode;
  Index: Integer;
begin
  // RF14 (decision AR): page dates as a tooltip.
  Node := FTree.GetNodeAt(X, Y);
  if Node = FHintNode then
    Exit;
  FHintNode := Node;
  Application.CancelHint;
  if Node = nil then
    FTree.Hint := ''
  else
  begin
    Index := PtrInt(Node.Data);
    FTree.Hint := Format(SPageHint, [UtcToLocalText(FPageCreated[Index]),
      UtcToLocalText(FPageModified[Index])]);
  end;
end;

procedure TMainForm.TreeMenuPopup(Sender: TObject);
var
  HasPage, Manual: Boolean;
  I: Integer;
begin
  HasPage := FTree.Selected <> nil;
  Manual := not FSettings.AlphabeticalTree;
  for I := 0 to FTreeMenu.Items.Count - 1 do
    FTreeMenu.Items[I].Enabled := Ready;
  if not Ready then
    Exit;
  FMoveUpItem.Enabled := HasPage and Manual and (FTree.Selected.Index > 0);
  FMoveDownItem.Enabled := HasPage and Manual and
    (FTree.Selected.GetNextSibling <> nil);
end;

{ ---------- page operations ---------- }

procedure TMainForm.CreatePage(AsSubpage: Boolean);
var
  ParentId, NewId, DialogCaption, NewTitle: string;
  InsertAt: Integer;
  Node: TTreeNode;
begin
  if not Ready or not LeaveEditMode then
    Exit;
  Node := FTree.Selected;
  if AsSubpage then
  begin
    if Node = nil then
      Exit;
    DialogCaption := Format(SNewSubpageCaption, [Node.Text]);
    ParentId := NodeId(Node);
    InsertAt := -1;  // at the end
  end
  else
  begin
    DialogCaption := SNewPageCaption;
    // A sibling right after the selected page (or at the end of the top level).
    if Node = nil then
    begin
      ParentId := '';
      InsertAt := -1;
    end
    else
    begin
      ParentId := NodeId(Node.Parent);
      if FSettings.AlphabeticalTree then
        InsertAt := -1
      else
        InsertAt := Node.Index + 1;
    end;
  end;
  // Decision AY: the title is typed first; Cancel commits nothing.
  if not ShowPageTitleDialog(DialogCaption, '', NewTitle) then
    Exit;
  try
    NewId := FSession.Repo.CreatePage(ParentId, NewTitle, '', InsertAt);
  except
    on E: Exception do
    begin
      ShowError(E);
      Exit;
    end;
  end;
  ReloadTree(NewId);
  UpdateStatus;
  if FTree.Visible then
    FTree.SetFocus;
end;

procedure TMainForm.NewPageClick(Sender: TObject);
begin
  CreatePage(False);
end;

procedure TMainForm.NewSubpageClick(Sender: TObject);
begin
  CreatePage(FTree.Selected <> nil);
end;

procedure TMainForm.RenameClick(Sender: TObject);
var
  PageId, NewTitle: string;
begin
  // RF11 through the title dialog (decision AY). An unchanged title makes
  // no commit.
  if not Ready or (FTree.Selected = nil) or not LeaveEditMode then
    Exit;
  PageId := SelectedPageId;
  if not ShowPageTitleDialog(SRenameCaption, FTree.Selected.Text, NewTitle) then
    Exit;
  try
    if not FSession.Repo.RenamePage(PageId, NewTitle) then
      Exit;
  except
    on E: Exception do
    begin
      ShowError(E);
      Exit;
    end;
  end;
  ReloadTree(PageId);
  UpdateStatus;
end;

procedure TMainForm.DeleteClick(Sender: TObject);
var
  Node, Landing: TTreeNode;
  PageId, Title, SelectAfter: string;
  WithChildren: Boolean;
begin
  if not Ready or (FTree.Selected = nil) or not LeaveEditMode then
    Exit;
  Node := FTree.Selected;
  PageId := NodeId(Node);
  Title := Node.Text;
  WithChildren := True;
  // RF13: ask only when there are subpages (decision AP).
  if Node.HasChildren then
    case QuestionDlg(SAppTitle, Format(SDeleteWithSubpages, [Title]), mtConfirmation,
      [mrYes, SDeleteTakeThem, mrNo, SDeleteKeepThem, mrCancel, SCancel], 0) of
      mrYes: WithChildren := True;
      mrNo: WithChildren := False;
    else
      Exit;
    end;

  // Where to land afterwards: next sibling, previous one, or the parent.
  Landing := Node.GetNextSibling;
  if Landing = nil then
    Landing := Node.GetPrevSibling;
  if Landing = nil then
    Landing := Node.Parent;
  if not WithChildren and Node.HasChildren then
    Landing := Node.GetFirstChild;
  SelectAfter := NodeId(Landing);

  try
    FSession.Repo.DeletePage(PageId, WithChildren);
  except
    on E: Exception do
    begin
      ShowError(E);
      Exit;
    end;
  end;
  ReloadTree(SelectAfter);
  UpdateStatus;
  SetPanelText(PanelMode, Format(SMovedToTrash, [Title]));
end;

procedure TMainForm.MovePageTo(const PageId, NewParentId: string);
var
  Node: TTreeNode;
begin
  if not Ready or (PageId = '') then
    Exit;
  Node := NodeById(PageId);
  if (Node <> nil) and (NodeId(Node.Parent) = NewParentId) then
    Exit;  // already there
  try
    FSession.Repo.MovePage(PageId, NewParentId);
  except
    on E: Exception do
    begin
      ShowError(E);
      Exit;
    end;
  end;
  Node := NodeById(NewParentId);
  if Node <> nil then
    Node.Expanded := True;  // keep the destination open after the reload
  ReloadTree(PageId);
  UpdateStatus;
end;

function TMainForm.ConfirmMove(const AQuestion: string): Boolean;
begin
  if not FSettings.ConfirmTreeMoves then
    Exit(True);
  Result := QuestionDlg(SAppTitle, AQuestion + LineEnding + LineEnding + SConfirmMoveNote,
    mtConfirmation, [mrOK, SMoveButton, mrCancel, SCancel], 0) = mrOK;
end;

procedure TMainForm.MoveToClick(Sender: TObject);
var
  NewParentId: string;
begin
  if not Ready or (FTree.Selected = nil) or not LeaveEditMode then
    Exit;
  if ShowMoveToDialog(FSession, SelectedPageId, NewParentId) then
    MovePageTo(SelectedPageId, NewParentId);
end;

procedure TMainForm.MoveUpClick(Sender: TObject);
var
  Node: TTreeNode;
  PageId: string;
begin
  Node := FTree.Selected;
  if not Ready or (Node = nil) or FSettings.AlphabeticalTree or (Node.Index = 0) or
    not LeaveEditMode then
    Exit;
  if not ConfirmMove(Format(SConfirmMoveAbove, [Node.Text, Node.GetPrevSibling.Text])) then
    Exit;
  PageId := NodeId(Node);
  try
    FSession.Repo.ReorderPage(PageId, Node.Index - 1);
  except
    on E: Exception do
    begin
      ShowError(E);
      Exit;
    end;
  end;
  ReloadTree(PageId);
  UpdateStatus;
end;

procedure TMainForm.MoveDownClick(Sender: TObject);
var
  Node: TTreeNode;
  PageId: string;
begin
  Node := FTree.Selected;
  if not Ready or (Node = nil) or FSettings.AlphabeticalTree or
    (Node.GetNextSibling = nil) or not LeaveEditMode then
    Exit;
  if not ConfirmMove(Format(SConfirmMoveBelow, [Node.Text, Node.GetNextSibling.Text])) then
    Exit;
  PageId := NodeId(Node);
  try
    FSession.Repo.ReorderPage(PageId, Node.Index + 1);
  except
    on E: Exception do
    begin
      ShowError(E);
      Exit;
    end;
  end;
  ReloadTree(PageId);
  UpdateStatus;
end;

procedure TMainForm.SortClick(Sender: TObject);
begin
  FSettings.AlphabeticalTree := not FSettings.AlphabeticalTree;
  ReloadTree(SelectedPageId);
end;

procedure TMainForm.ToggleTreeClick(Sender: TObject);
begin
  if NotebookLocked then
    Exit;
  FTree.Visible := not FTree.Visible;
  FSplitter.Visible := FTree.Visible;
  if FTree.Visible then
    FSplitter.Left := FTree.Left + FTree.Width + 1;
end;

procedure TMainForm.FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  // Locked: the keys belong to the password field.
  if NotebookLocked then
    Exit;
  if (Key = VK_L) and (Shift = [ssCtrl]) then
    LockClick(nil)
  else if (Key = VK_N) and (Shift = [ssCtrl]) then
    NewPageClick(nil)
  else if (Key = VK_N) and (Shift = [ssCtrl, ssShift]) then
    NewSubpageClick(nil)
  else if (Key = VK_F9) and (Shift = []) then
    ToggleTreeClick(nil)
  else if (Key = VK_F) and (Shift = [ssCtrl]) then
    ShowSearch(False)
  else if (Key = VK_H) and (Shift = [ssCtrl]) then
  begin
    FSuppressChar := FEditor.Focused;
    // Whatever happens to that #8, the flag must not outlive this key.
    Application.QueueAsyncCall(@ResetSuppressChar, 0);
    ShowSearch(True);
  end
  else if (Key = VK_F3) and (Shift = []) and Ready and (FShownPageId <> '') then
    ShowSearchAgain(False)
  else if (Key = VK_F3) and (Shift = [ssShift]) and Ready and (FShownPageId <> '') then
    ShowSearchAgain(True)
  else if (Key = VK_H) and (Shift = [ssCtrl, ssShift]) then
    HistoryClick(nil)
  else if (Key = VK_E) and (Shift = [ssCtrl]) then
    EditClick(nil)
  else if (Key = VK_S) and (Shift = [ssCtrl]) then
    CommitClick(nil)
  else if (Key = VK_ESCAPE) and (Shift = []) and FEditing then
    LeaveEditMode
  else if (Key = VK_D) and (Shift = [ssCtrl]) and FEditing then
    InsertDateTime
  // RF27: zoom of the editor.
  else if (Shift = [ssCtrl]) and ((Key = VK_OEM_PLUS) or (Key = VK_ADD)) then
    ApplyZoom(FSettings.Zoom + ZoomStep)
  else if (Shift = [ssCtrl]) and ((Key = VK_OEM_MINUS) or (Key = VK_SUBTRACT)) then
    ApplyZoom(FSettings.Zoom - ZoomStep)
  else if (Shift = [ssCtrl]) and ((Key = VK_0) or (Key = VK_NUMPAD0)) then
    ApplyZoom(DefaultZoom)
  else
    Exit;
  Key := 0;
end;

{ ---------- page view and status ---------- }

procedure TMainForm.ShowPage(const PageId: string);
var
  Tree: TNotebookTree;
  Page: TPageEntry;
  D: TDraft;
  HasDraft, Damaged: Boolean;
begin
  FShownPageId := PageId;
  if Assigned(FSearchForm) then
    FSearchForm.CurrentPageId := PageId;
  FDraftBar.Visible := False;
  FEditor.Lines.Clear;
  if Ready and (PageId <> '') then
  begin
    Tree := FSession.Repo.LoadTree;
    try
      if Tree.Find(PageId, Page) then
        FEditor.Text := FSession.Repo.GetText(Page);
    finally
      Tree.Free;
    end;
    // RF26: a draft left from an earlier edit (decision AT).
    HasDraft := False;
    Damaged := False;
    try
      HasDraft := FSession.Drafts.Load(PageId, D);
    except
      on EDraftCorrupt do
        Damaged := True;
    end;
    if HasDraft and (D.Text = FEditor.Text) then
    begin
      // Nothing left to commit: drop it quietly.
      FSession.Drafts.Discard(PageId);
      RefreshDrafts;
      HasDraft := False;
    end;
    if HasDraft then
    begin
      if FSession.Drafts.IsStale(D) then
        ShowDraftBar(Format(SDraftStaleNotice, [UtcToLocalShort(D.SavedAt)]), True)
      else
        ShowDraftBar(Format(SDraftNotice, [UtcToLocalShort(D.SavedAt)]), True);
    end
    else if Damaged then
      ShowDraftBar(SDraftDamaged, False);
  end;
  FEditor.ReadOnly := True;
  FEditor.SelStart := 0;
  UpdatePageStatus;
  UpdateEditControls;
  UpdateCaretStatus;
end;

{ Shows AText in a panel and fits the panel to it. The tooltip of the bar has
  AFull instead (AText when empty), so nothing is lost when the window is
  too narrow. }
procedure TMainForm.SetPanelText(APanel: Integer; const AText: string; const AFull: string);
var
  Measure: TBitmap;
  NewWidth: Integer;
  Full: string;

  procedure AddLine(const ALine: string);
  begin
    if ALine = '' then
      Exit;
    if Full <> '' then
      Full := Full + LineEnding;
    Full := Full + ALine;
  end;

begin
  if AFull <> '' then
    FStatusFull[APanel] := AFull
  else
    FStatusFull[APanel] := AText;
  Full := '';
  AddLine(FStatusFull[PanelPage]);
  AddLine(FStatusFull[PanelVersion]);
  AddLine(FStatusFull[PanelPrevious]);
  AddLine(FStatusFull[PanelMode]);
  FStatus.Hint := Full;

  if (FStatusText[APanel] = AText) and (FStatusWidth[APanel] > 0) then
    Exit;
  Measure := TBitmap.Create;
  try
    Measure.Canvas.Font.Assign(FStatus.Font);
    NewWidth := Measure.Canvas.TextWidth(AText);
    // Room for usual positions, so the other panels stay still while typing.
    if APanel = PanelCaret then
      NewWidth := Max(NewWidth, Measure.Canvas.TextWidth(Format(SStatusCaret, [999, 99])));
  finally
    Measure.Free;
  end;
  Inc(NewWidth, Scale96ToForm(PanelPadding));
  if APanel = PanelMode then
    NewWidth := Min(NewWidth, Scale96ToForm(PanelModeMaxWidth));
  FStatusText[APanel] := AText;
  FStatusWidth[APanel] := NewWidth;
  {$IFDEF WINDOWS}
  FStatus.Panels[APanel].Text := AText;
  FStatus.Panels[APanel].Width := NewWidth;
  {$ELSE}
  FitStatusBar(nil);
  {$ENDIF}
end;

{$IFNDEF WINDOWS}
{ Windows cuts the last panels of a narrow bar; Qt squeezes all of them and
  the texts overlap. So the panels that do not fit stay empty, the least
  important ones first. The tooltip always has everything. }
procedure TMainForm.FitStatusBar(Sender: TObject);
const
  Priority: array[0..5] of Integer = (PanelMode, PanelCaret, PanelZoom,
    PanelPrevious, PanelVersion, PanelPage);
var
  I, Panel, Room: Integer;
  Fits: Boolean;
begin
  Room := FStatus.ClientWidth - Scale96ToForm(StatusBarMargin);
  for I := Low(Priority) to High(Priority) do
  begin
    Panel := Priority[I];
    Dec(Room, FStatusWidth[Panel] + Scale96ToForm(PanelPadding));
    Fits := Room >= 0;
    if Fits then
    begin
      if FStatus.Panels[Panel].Text <> FStatusText[Panel] then
        FStatus.Panels[Panel].Text := FStatusText[Panel];
      if FStatus.Panels[Panel].Width <> FStatusWidth[Panel] then
        FStatus.Panels[Panel].Width := FStatusWidth[Panel];
    end
    else
    begin
      FStatus.Panels[Panel].Text := '';
      FStatus.Panels[Panel].Width := 0;
      Inc(Room, FStatusWidth[Panel] + Scale96ToForm(PanelPadding));
    end;
  end;
end;
{$ENDIF}

procedure TMainForm.UpdatePageStatus;
var
  Index: Integer;
begin
  if not Ready or (FTree.Selected = nil) then
  begin
    SetPanelText(PanelPage, '');
    Exit;
  end;
  Index := PtrInt(FTree.Selected.Data);
  SetPanelText(PanelPage,
    Format(SStatusPageDates, [UtcToLocalShort(FPageModified[Index])]),
    Format(SStatusPageDates, [UtcToLocalText(FPageModified[Index])]));
end;

procedure TMainForm.UpdateStatus;
var
  Info: TCommitInfo;
  Prev: TActivityRecord;
  PreviousText: string;
begin
  UpdateModeStatus;
  UpdateCaretStatus;
  UpdateEditControls;
  if not Ready then
  begin
    SetPanelText(PanelPage, '');
    SetPanelText(PanelVersion, '');
    SetPanelText(PanelPrevious, '');
  end
  else
  begin
    if FSession.Repo.HasCommits then
    begin
      Info := FSession.Repo.ReadCommit(FSession.Repo.HeadHash);
      SetPanelText(PanelVersion,
        Format(SStatusVersion, [Info.Seq, UtcToLocalShort(Info.Time)]),
        Format(SStatusVersion, [Info.Seq, UtcToLocalText(Info.Time)]));
    end
    else
      SetPanelText(PanelVersion, SStatusNoVersion);
    if FSession.PreviousOpen(Prev) then
    begin
      // RF74: the computer is named only when it is another one; the tooltip
      // always names it.
      if SameText(Prev.Host, ComputerName) then
        PreviousText := Format(SStatusPreviousHere, [UtcToLocalShort(Prev.Time)])
      else
        PreviousText := Format(SStatusPrevious, [UtcToLocalShort(Prev.Time), Prev.Host]);
      SetPanelText(PanelPrevious, PreviousText,
        Format(SStatusPrevious, [UtcToLocalText(Prev.Time), Prev.Host]));
    end
    else
      SetPanelText(PanelPrevious, SStatusFirstOpen);
    UpdatePageStatus;
  end;
  SetPanelText(PanelZoom, Format(SStatusZoom, [FSettings.Zoom]));
end;

procedure TMainForm.ShowOpeningNotices;
begin
  if FSession = nil then
    Exit;
  // RF73: wrong passwords since the last opening.
  if FSession.Vault.FailedAttemptsBeforeUnlock > 0 then
    MessageDlg(Format(SFailedAttempts, [FSession.Vault.FailedAttemptsBeforeUnlock,
      UtcToLocalText(FSession.Vault.LastFailedAtBeforeUnlock)]), mtWarning, [mbOK], 0);
  if FSession.Vault.MigrationBackup <> '' then
    MessageDlg(Format(SMigrated, [FSession.Vault.MigrationBackup]), mtInformation, [mbOK], 0);
end;

{ ---------- edit mode (RF24-RF27) ---------- }

procedure TMainForm.EditCommitClick(Sender: TObject);
begin
  if FEditing then
    CommitClick(nil)
  else
    EditClick(nil);
end;

procedure TMainForm.EditClick(Sender: TObject);
var
  D: TDraft;
  HasDraft: Boolean;
begin
  if FEditing or not Ready or (FShownPageId = '') then
    Exit;
  // A page with a draft goes on from the draft, never over it.
  try
    HasDraft := FSession.Drafts.Load(FShownPageId, D);
  except
    on EDraftCorrupt do
      HasDraft := False;  // the first automatic save replaces it
  end;
  if HasDraft then
    EnterEditMode(D.Text, True)
  else
    EnterEditMode('', False);
end;

procedure TMainForm.EnterEditMode(const ADraftText: string; AFromDraft: Boolean);
begin
  if FEditing or not Ready or (FShownPageId = '') then
    Exit;
  try
    FSession.BeginEdit(FShownPageId);
  except
    on E: Exception do
    begin
      ShowError(E);
      Exit;
    end;
  end;
  // In read mode the editor shows the committed text.
  FCommittedText := FEditor.Text;
  FEditPageId := FShownPageId;
  if AFromDraft then
    FEditor.Text := ADraftText;
  FEditing := True;
  FDraftDirty := False;
  FDraftSavedAt := '';
  FDraftError := '';
  FDraftBar.Visible := False;
  FEditor.ReadOnly := False;
  FMessageEdit.Text := '';
  FDraftTimer.Enabled := True;
  UpdateEditControls;
  UpdateStatus;
  if FEditor.CanFocus then
    FEditor.SetFocus;
end;

procedure TMainForm.CommitClick(Sender: TObject);
var
  PageId: string;
begin
  if not FEditing then
    Exit;
  PageId := FEditPageId;
  try
    if FEditor.Text = FCommittedText then
      FSession.DiscardEdit(PageId)  // nothing changed: no version
    else
      FSession.CommitEdit(PageId, FEditor.Text, Trim(FMessageEdit.Text));
  except
    on E: Exception do
    begin
      ShowError(E);
      Exit;
    end;
  end;
  EndEditUi;
  RefreshPageInfo(PageId);
  RefreshDrafts;
  UpdateStatus;
end;

{ Asks how to leave the edit mode when there are changes (Commit / Keep
  Draft / Discard / Cancel). True when the edit mode is over (or was not
  on); False when the user cancelled or saving failed. }
function TMainForm.LeaveEditMode: Boolean;
var
  PageId, PageTitle, NewText: string;
  Node: TTreeNode;
begin
  Result := True;
  if not FEditing then
    Exit;
  PageId := FEditPageId;
  NewText := FEditor.Text;
  try
    if NewText = FCommittedText then
    begin
      FSession.DiscardEdit(PageId);
      EndEditUi;
    end
    else
    begin
      Node := NodeById(PageId);
      if Node <> nil then
        PageTitle := Node.Text
      else
        PageTitle := '';
      case QuestionDlg(SAppTitle, Format(SLeaveEdit, [PageTitle]), mtConfirmation,
        [mrYes, SLeaveCommit, mrNo, SLeaveKeepDraft, mrAbort, SLeaveDiscard,
         mrCancel, SCancel], 0) of
        mrYes:
          begin
            FSession.CommitEdit(PageId, NewText, Trim(FMessageEdit.Text));
            EndEditUi;
            RefreshPageInfo(PageId);
          end;
        mrNo:
          begin
            FSession.KeepDraft(PageId, NewText);
            EndEditUi;
            ShowPage(PageId);  // the committed text, with the draft notice
          end;
        mrAbort:
          begin
            FSession.DiscardEdit(PageId);
            EndEditUi;
            ShowPage(PageId);
          end;
      else
        Exit(False);
      end;
    end;
  except
    on E: Exception do
    begin
      ShowError(E);
      Exit(False);
    end;
  end;
  RefreshDrafts;
  UpdateStatus;
end;

procedure TMainForm.EndEditUi;
begin
  FEditing := False;
  FEditPageId := '';
  FDraftTimer.Enabled := False;
  FDraftDirty := False;
  FEditor.ReadOnly := True;
  FMessageEdit.Text := '';
  UpdateEditControls;
  UpdateModeStatus;
end;

procedure TMainForm.DraftTimerTick(Sender: TObject);
begin
  if FEditing and FDraftDirty then
    SaveDraftNow;
end;

{ Decision AS: the text goes to the encrypted draft only when it changed. }
procedure TMainForm.SaveDraftNow;
begin
  if not FEditing then
    Exit;
  try
    if FEditor.Text = FCommittedText then
    begin
      FSession.Drafts.Discard(FEditPageId);  // back to the committed text
      FDraftSavedAt := '';
    end
    else
    begin
      FSession.Drafts.Save(FEditPageId, FEditor.Text);
      FDraftSavedAt := FormatDateTime('t', Now);
    end;
    FDraftDirty := False;
    FDraftError := '';
  except
    on E: Exception do
      FDraftError := E.Message;  // tried again at the next tick
  end;
  RefreshDrafts;
  UpdateModeStatus;
end;

procedure TMainForm.ShowDraftBar(const ANotice: string; AWithActions: Boolean);
begin
  FDraftLabel.Caption := ANotice;
  FBarCommitButton.Visible := AWithActions;
  FBarContinueButton.Visible := AWithActions;
  FDraftBar.Visible := True;
end;

procedure TMainForm.DraftCommitClick(Sender: TObject);
var
  D: TDraft;
  PageId: string;
begin
  PageId := FShownPageId;
  if not Ready or (PageId = '') then
    Exit;
  try
    if FSession.Drafts.Load(PageId, D) then
    begin
      FSession.BeginEdit(PageId);
      FSession.CommitEdit(PageId, D.Text);
    end;
  except
    on E: Exception do
    begin
      ShowError(E);
      Exit;
    end;
  end;
  RefreshPageInfo(PageId);
  RefreshDrafts;
  ShowPage(PageId);
  UpdateStatus;
end;

procedure TMainForm.DraftContinueClick(Sender: TObject);
var
  D: TDraft;
begin
  if not Ready or (FShownPageId = '') then
    Exit;
  try
    if FSession.Drafts.Load(FShownPageId, D) then
      EnterEditMode(D.Text, True);
  except
    on E: Exception do
      ShowError(E);
  end;
end;

procedure TMainForm.DraftDiscardClick(Sender: TObject);
var
  PageId, PageTitle: string;
  Node: TTreeNode;
begin
  PageId := FShownPageId;
  if not Ready or (PageId = '') then
    Exit;
  Node := NodeById(PageId);
  if Node <> nil then
    PageTitle := Node.Text
  else
    PageTitle := '';
  if QuestionDlg(SAppTitle, Format(SConfirmDiscardDraft, [PageTitle]), mtConfirmation,
    [mrOK, SDraftDiscard, mrCancel, SCancel], 0) <> mrOK then
    Exit;
  try
    FSession.BeginEdit(PageId);
    FSession.DiscardEdit(PageId);
  except
    on E: Exception do
    begin
      ShowError(E);
      Exit;
    end;
  end;
  RefreshDrafts;
  ShowPage(PageId);
end;

procedure TMainForm.CommitAllClick(Sender: TObject);
var
  CommittedCount: Integer;
begin
  if not Ready or not LeaveEditMode then
    Exit;
  try
    CommittedCount := FSession.Drafts.CommitAll;
  except
    on E: Exception do
    begin
      ShowError(E);
      Exit;
    end;
  end;
  RefreshDrafts;
  ReloadTree(SelectedPageId);
  ShowPage(SelectedPageId);
  UpdateStatus;
  SetPanelText(PanelMode, Format(SCommittedDrafts, [CommittedCount]));
end;

procedure TMainForm.RefreshDrafts;
var
  Ids: TStringArray;
  I: Integer;
begin
  FDraftPages.Clear;
  if Ready then
  begin
    Ids := FSession.Drafts.PageIds;
    for I := 0 to High(Ids) do
      FDraftPages.Add(Ids[I]);
  end;
  FTree.Invalidate;
end;

{ After a commit: the page's modification date shown in the status bar
  and the tooltip. }
procedure TMainForm.RefreshPageInfo(const PageId: string);
var
  Tree: TNotebookTree;
  Page: TPageEntry;
  Node: TTreeNode;
begin
  Node := NodeById(PageId);
  if not Ready or (Node = nil) then
    Exit;
  Tree := FSession.Repo.LoadTree;
  try
    if Tree.Find(PageId, Page) then
      FPageModified[PtrInt(Node.Data)] := Page.ModifiedAt;
  finally
    Tree.Free;
  end;
  UpdatePageStatus;
end;

procedure TMainForm.EditorChange(Sender: TObject);
begin
  if FEditing then
    FDraftDirty := True;
  UpdateCaretStatus;
end;

procedure TMainForm.EditorKeyUp(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  UpdateCaretStatus;
end;

procedure TMainForm.EditorKeyPress(Sender: TObject; var Key: Char);
begin
  // Control characters of our shortcuts (Ctrl+D, Ctrl+E, Ctrl+S, Ctrl+-)
  // must not reach the edit control.
  if Key in [#4, #5, #6, #19, #31] then
    Key := #0;
  // Ctrl+H sends a backspace (#8): only the shortcut's own one is dropped.
  if FSuppressChar then
  begin
    FSuppressChar := False;
    Key := #0;
  end;
end;

procedure TMainForm.EditorMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  UpdateCaretStatus;
end;

procedure TMainForm.EditorMouseWheel(Sender: TObject; Shift: TShiftState;
  WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);
begin
  // RF27: Ctrl + mouse wheel.
  if not (ssCtrl in Shift) then
    Exit;
  if WheelDelta > 0 then
    ApplyZoom(FSettings.Zoom + ZoomStep)
  else if WheelDelta < 0 then
    ApplyZoom(FSettings.Zoom - ZoomStep);
  Handled := True;
end;

procedure TMainForm.MessageKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  // Enter in the message field commits.
  if (Key = VK_RETURN) and (Shift = []) then
  begin
    Key := 0;
    CommitClick(nil);
  end;
end;

procedure TMainForm.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  // RF08: closing can go to the tray (off by default, decision AL).
  if FSettings.CloseToTray and not FExiting and FTray.Visible then
  begin
    CanClose := False;
    // Decision BF: its own setting, apart from LockOnMinimize.
    if FSettings.LockOnCloseToTray then
      AutoLock;
    Hide;
    Exit;
  end;
  CanClose := LeaveEditMode;
end;

procedure TMainForm.ApplyZoom(ANewZoom: Integer);
begin
  FSettings.Zoom := ClampZoom(ANewZoom);
  ApplyEditorSettings;
  UpdateStatus;
end;

procedure TMainForm.InsertDateTime;
begin
  // Decision AW: only while editing.
  if FEditing then
    FEditor.SelText := FormatDateTime('ddddd t', Now);
end;

procedure TMainForm.UpdateEditControls;
begin
  if FEditing then
  begin
    FEditCommitButton.Caption := SCommitButton;
    FEditCommitButton.Hint := SCommitHint;
    FEditCommitButton.Enabled := True;
  end
  else
  begin
    FEditCommitButton.Caption := SEditButton;
    FEditCommitButton.Hint := SEditHint;
    FEditCommitButton.Enabled := Ready and (FShownPageId <> '');
  end;
  if FEditing and not FCancelEditButton.Visible then
  begin
    // The toolbar orders its controls by position, and hidden ones keep a
    // stale one: put Cancel and the message right after Commit first.
    FToolBar.DisableAlign;
    try
      FCancelEditButton.Top := FEditCommitButton.Top;
      FCancelEditButton.Left := FEditCommitButton.Left + FEditCommitButton.Width;
      FMessageEdit.Top := FEditCommitButton.Top;
      FMessageEdit.Left := FCancelEditButton.Left + 1;
      FCancelEditButton.Visible := True;
      FMessageEdit.Visible := True;
    finally
      FToolBar.EnableAlign;
    end;
  end
  else if not FEditing then
  begin
    FCancelEditButton.Visible := False;
    FMessageEdit.Visible := False;
  end;
  FNewPageButton.Enabled := Ready;
  FNewSubpageButton.Enabled := Ready;
  FLockButton.Enabled := Ready;
  FHistoryButton.Enabled := Ready and (FShownPageId <> '');
  FSearchButton.Enabled := Ready and (FShownPageId <> '');
end;

procedure TMainForm.UpdateModeStatus;
begin
  if FSession = nil then
    SetPanelText(PanelMode, SStatusNoNotebook)
  else if FSession.IsLocked then
    SetPanelText(PanelMode, SStatusLocked)
  else if not FEditing then
    SetPanelText(PanelMode, SStatusReadOnly)
  else if FDraftError <> '' then
    SetPanelText(PanelMode, Format(SStatusDraftFailed, [FDraftError]))
  else if FDraftSavedAt <> '' then
    SetPanelText(PanelMode, Format(SStatusDraftSaved, [FDraftSavedAt]))
  else
    SetPanelText(PanelMode, SStatusEditing);
end;

procedure TMainForm.UpdateCaretStatus;
var
  CaretXY: TPoint;
begin
  if not Ready or (FShownPageId = '') then
  begin
    SetPanelText(PanelCaret, '');
    Exit;
  end;
  CaretXY := FEditor.CaretPos;
  SetPanelText(PanelCaret, Format(SStatusCaret, [CaretXY.Y + 1, CaretXY.X + 1]));
end;

{ ---------- Trash and history (phase 3.5a) ---------- }

procedure TMainForm.TrashClick(Sender: TObject);
var
  RestoredId: string;
begin
  // Restoring makes a commit: leave the edit mode first (decision AZ).
  if not Ready or not LeaveEditMode then
    Exit;
  if not ShowTrashDialog(FSession, FEditor.Font, FSettings.WordWrap, RestoredId) then
    Exit;
  // Decision BG: the restored page is selected.
  ReloadTree(RestoredId);
  UpdateStatus;
end;

procedure TMainForm.NotebookHistoryClick(Sender: TObject);
var
  Restored: Boolean;
  PageId: string;
begin
  // Restoring the notebook makes a commit: leave the edit mode first.
  if not Ready or not LeaveEditMode then
    Exit;
  ShowNotebookHistory(FSession, FEditor.Font, FSettings.WordWrap, Restored);
  if not Ready or not Restored then
    Exit;
  // Titles, places and texts may all have changed.
  PageId := FShownPageId;
  RefreshDrafts;
  ReloadTree(PageId);
  ShowPage(SelectedPageId);
  UpdateStatus;
end;

{ ---------- Backup (phase 6.2, RF52, decisions CQ-CT) ---------- }

function TMainForm.CurrentBackupFolder: string;
begin
  Result := ResolveBackupFolder(FSettings.BackupFolder, FFileName);
end;

procedure TMainForm.ResetBackupState;
begin
  FBackupCheckedSeq := -1;
  FLastBackupSeq := -1;
end;

{ A failed automatic backup only shows in the status bar; it is tried
  again after the next commit (decision CQ). }
function TMainForm.RunBackup(AAuto: Boolean): Boolean;
var
  Made: TBackupResult;
  OldCursor: TCursor;
  Failure: string;
begin
  Result := False;
  if not Ready then
    Exit;
  Failure := '';
  OldCursor := Screen.Cursor;
  Screen.Cursor := crHourGlass;
  try
    try
      Made := FSession.Backup(CurrentBackupFolder, FSettings.BackupKeep);
    except
      on E: Exception do
        Failure := E.Message;
    end;
  finally
    Screen.Cursor := OldCursor;
  end;
  if Failure <> '' then
  begin
    if AAuto then
      SetPanelText(PanelMode, Format(SAutoBackupFailed, [Failure]))
    else
      MessageDlg(Failure, mtError, [mbOK], 0);
    Exit;
  end;
  FLastBackupSeq := Made.Seq;
  if Made.Removed > 0 then
    SetPanelText(PanelMode, Format(SBackupDoneRotated,
      [ExtractFileName(Made.FileName), Made.Removed]))
  else
    SetPanelText(PanelMode, Format(SBackupDone, [ExtractFileName(Made.FileName)]));
  Result := True;
end;

procedure TMainForm.BackupNowClick(Sender: TObject);
begin
  // The file is copied as it is: an edit in progress does not need to end.
  RunBackup(False);
end;

{ ---------- Preferences (phase 7.3) ---------- }

procedure TMainForm.PreferencesClick(Sender: TObject);
var
  OldSort, OldRemember: Boolean;
  OldLanguage: string;
  Accepted: Boolean;
begin
  OldSort := FSettings.AlphabeticalTree;
  OldRemember := FSettings.RememberSearchTerms;
  OldLanguage := FSettings.Language;
  // The Backup tab shows this notebook's backups only when it is unlocked.
  if Ready then
    Accepted := ShowPreferences(FSettings, FSession, FFileName)
  else
    Accepted := ShowPreferences(FSettings, nil, '');
  if not Accepted then
    Exit;
  try
    FSettings.Save;
  except
    // Settings are a convenience; they are saved again on exit.
  end;
  ApplyEditorSettings;
  if Ready and (FSettings.AlphabeticalTree <> OldSort) then
    ReloadTree(SelectedPageId);
  if FSettings.RememberSearchTerms <> OldRemember then
    RememberTermsChanged;
  // The backup folder or rule may have changed: look again.
  ResetBackupState;
  UpdateTray;
  UpdateStatus;
  if FSettings.Language <> OldLanguage then
    MessageDlg(SLanguageRestart, mtInformation, [mbOK], 0);
end;

{ Decision CQ: a backup when the notebook is Every versions past its newest
  backup. Looked at shortly after a commit (the version changed), never
  while a dialog is open. }
procedure TMainForm.BackupTimerTick(Sender: TObject);
var
  Head: Int64;
begin
  if not Ready or (FSettings.BackupEvery <= 0) or (Application.ModalLevel > 0) then
    Exit;
  try
    Head := FSession.Vault.Store.LastCommitSeq;
  except
    Exit;
  end;
  if Head = FBackupCheckedSeq then
    Exit;
  FBackupCheckedSeq := Head;
  if FLastBackupSeq < 0 then
    try
      FLastBackupSeq := FSession.LastBackupSeq(CurrentBackupFolder);
    except
      FLastBackupSeq := 0;
    end;
  if AutoBackupDue(Head, FLastBackupSeq, FSettings.BackupEvery) then
    RunBackup(True);
end;

{ ---------- Passwords (phase 7.1, decision CU) ---------- }

procedure TMainForm.PasswordsClick(Sender: TObject);
var
  Rekeyed: Boolean;
  PageId: string;
begin
  // A rekey re-encrypts everything (drafts included): an edit ends first.
  if not Ready or not LeaveEditMode then
    Exit;
  ShowPasswordsDialog(FSession, Rekeyed);
  if not Ready or not Rekeyed then
    Exit;
  // Version hashes changed: results pointing at old versions go.
  ClearResults;
  PageId := FShownPageId;
  RefreshDrafts;
  ReloadTree(PageId);
  ShowPage(SelectedPageId);
  UpdateStatus;
end;

{ ---------- Integrity check (phase 7.2, RF53) ---------- }

procedure TMainForm.VerifyClick(Sender: TObject);
var
  Report: TVerifyReport;
  OldCursor: TCursor;
begin
  // Read only (it only adds a log record): an edit can go on.
  if not Ready then
    Exit;
  OldCursor := Screen.Cursor;
  Screen.Cursor := crHourGlass;
  try
    Application.ProcessMessages;
    try
      Report := FSession.Verify;
    except
      on E: Exception do
      begin
        Screen.Cursor := OldCursor;
        ShowError(E);
        Exit;
      end;
    end;
  finally
    Screen.Cursor := OldCursor;
  end;
  ShowVerifyReport(FSession, Report);
end;

procedure TMainForm.HistoryClick(Sender: TObject);
var
  PageId, PageTitle: string;
  Restored: Boolean;
begin
  if not Ready or (FTree.Selected = nil) then
    Exit;
  // Decision BI: the history can restore a version, so an edit of this
  // page ends first.
  if not LeaveEditMode then
    Exit;
  PageId := SelectedPageId;
  PageTitle := FTree.Selected.Text;
  ShowPageHistory(FSession, PageId, PageTitle, FEditor.Font, FSettings.WordWrap, Restored);
  if not Ready then
    Exit;  // locked while the history was open
  if Restored then
  begin
    RefreshPageInfo(PageId);
    RefreshDrafts;
    ShowPage(PageId);
    UpdateStatus;
  end;
end;

{ ---------- search (phase 4.2) ---------- }

procedure TMainForm.BuildResultsPanel;
var
  Header: TPanel;
  Title: TLabel;
  CloseButton: TButton;
begin
  FResultsPanel := TPanel.Create(Self);
  FResultsPanel.Parent := FEditorPanel;
  FResultsPanel.Align := alBottom;
  FResultsPanel.Height := 160;
  FResultsPanel.BevelOuter := bvNone;
  FResultsPanel.Visible := False;

  Header := TPanel.Create(Self);
  Header.Parent := FResultsPanel;
  Header.Align := alTop;
  Header.BevelOuter := bvNone;
  Header.AutoSize := True;
  Header.BorderWidth := 2;
  CloseButton := TButton.Create(Self);
  CloseButton.Parent := Header;
  CloseButton.Align := alRight;
  CloseButton.AutoSize := True;
  CloseButton.Caption := SResultsClose;
  CloseButton.OnClick := @ResultsCloseClick;
  Title := TLabel.Create(Self);
  Title.Parent := Header;
  Title.Align := alClient;
  Title.Layout := tlCenter;
  Title.Caption := SResultsTitle;
  Title.BorderSpacing.Left := 4;

  FResultsTree := TTreeView.Create(Self);
  FResultsTree.Parent := FResultsPanel;
  FResultsTree.Align := alClient;
  FResultsTree.ReadOnly := True;
  FResultsTree.HideSelection := False;
  FResultsTree.OnDblClick := @ResultsDblClick;
  FResultsTree.OnKeyDown := @ResultsKeyDown;

  FResultsSplitter := TSplitter.Create(Self);
  FResultsSplitter.Parent := FEditorPanel;
  FResultsSplitter.Align := alBottom;
  FResultsSplitter.Visible := False;
end;

procedure TMainForm.ResetSuppressChar(Data: PtrInt);
begin
  FSuppressChar := False;
end;

procedure TMainForm.SearchClick(Sender: TObject);
begin
  ShowSearch(False);
end;

procedure TMainForm.ShowSearch(AReplace: Boolean);
begin
  if not Ready or (FShownPageId = '') then
    Exit;
  if FSearchForm = nil then
  begin
    FSearchForm := TSearchForm.CreateFor(Self, FEditor);
    FSearchForm.OnRequestEdit := @SearchRequestEdit;
    FSearchForm.OnFindAll := @SearchFindAll;
    FSearchForm.OnNotebookResults := @SearchNotebookResults;
    FSearchForm.OnLeaveEdit := @SearchLeaveEdit;
    FSearchForm.OnNotebookReplaced := @SearchNotebookReplaced;
    FSearchForm.RememberTerms := FSettings.RememberSearchTerms;
    FSearchForm.Session := FSession;
  end;
  FSearchForm.CurrentPageId := FShownPageId;
  FSearchForm.ShowSearch(AReplace);
end;

procedure TMainForm.ShowSearchAgain(Backwards: Boolean);
begin
  if FSearchForm = nil then
    ShowSearch(False)
  else
    FSearchForm.FindAgain(Backwards);
end;

{ Decision BN: replacing enters the edit mode of the page shown; nothing
  is committed until the user commits. }
function TMainForm.SearchRequestEdit: Boolean;
begin
  if not FEditing then
    EditClick(nil);
  Result := FEditing and (FEditPageId = FShownPageId);
end;

{ Decision CL: Replace in Notebook makes a commit, so an edit ends first
  (Commit / Keep Draft / Discard / Cancel, as in decision AZ). }
function TMainForm.SearchLeaveEdit: Boolean;
begin
  Result := Ready and LeaveEditMode;
end;

{ After Replace in Notebook: texts of several pages changed. Results of an
  earlier search point at the old texts, so they go. }
procedure TMainForm.SearchNotebookReplaced(Sender: TObject);
var
  PageId: string;
begin
  if not Ready then
    Exit;
  ClearResults;
  PageId := FShownPageId;
  RefreshDrafts;
  ReloadTree(PageId);
  ShowPage(SelectedPageId);
  UpdateStatus;
end;

procedure TMainForm.ClearResults;
begin
  FResultsTree.Items.Clear;
  FResults := nil;
  FResultsPanel.Visible := False;
  FResultsSplitter.Visible := False;
end;

{ Find All in the page: one page node with a line per match (RF33). }
procedure TMainForm.SearchFindAll(const AText: UnicodeString;
  const Matches: TSearchMatchArray);
var
  PageNode: TTreeNode;
  I, LineNo: Integer;
  Snippet: UnicodeString;
  PageTitle: string;
begin
  ClearResults;
  if (FTree.Selected = nil) or (Length(Matches) = 0) then
    Exit;
  PageTitle := FTree.Selected.Text;
  SetLength(FResults, Length(Matches));
  FResultsTree.Items.BeginUpdate;
  try
    PageNode := FResultsTree.Items.Add(nil, Format(SResultsPage, [PageTitle, Length(Matches)]));
    // (its children carry the matches; the node itself opens nothing)
    for I := 0 to High(Matches) do
    begin
      FResults[I] := Default(TResultItem);
      FResults[I].PageId := FShownPageId;
      FResults[I].Title := PageTitle;
      FResults[I].Start := Matches[I].Start;
      FResults[I].Length := Matches[I].Length;
      Snippet := LineSnippet(AText, Matches[I].Start, LineNo);
      FResultsTree.Items.AddChildObject(PageNode,
        Format(SResultLine, [LineNo, UTF8Encode(Snippet)]), Pointer(PtrInt(I + 1)));
    end;
    PageNode.Expanded := True;
  finally
    FResultsTree.Items.EndUpdate;
  end;
  FResultsSplitter.Visible := True;
  FResultsPanel.Visible := True;
  FResultsSplitter.Top := FResultsPanel.Top - FResultsSplitter.Height;
end;

function TMainForm.AddResult(const APageId, ATitle: string; AStart, ALength: Integer;
  const ACommit: TBytes; AInTrash: Boolean): Integer;
begin
  Result := Length(FResults);
  SetLength(FResults, Result + 1);
  FResults[Result] := Default(TResultItem);
  FResults[Result].PageId := APageId;
  FResults[Result].Title := ATitle;
  FResults[Result].Start := AStart;
  FResults[Result].Length := ALength;
  FResults[Result].Commit := ACommit;
  FResults[Result].InTrash := AInTrash;
end;

{ Find in Notebook (RF33): a node per page or version, a line per match.
  A title match is the page node alone. }
procedure TMainForm.SearchNotebookResults(const Hits: TNotebookHitArray);
var
  I, J, Item: Integer;
  NodeText: string;
  PageNode: TTreeNode;
begin
  ClearResults;
  if Length(Hits) = 0 then
    Exit;
  FResultsTree.Items.BeginUpdate;
  try
    for I := 0 to High(Hits) do
    begin
      NodeText := Hits[I].Title;
      if Length(Hits[I].Commit) > 0 then
        NodeText := Format(SResultVersion, [NodeText, Hits[I].VersionSeq,
          UtcToLocalText(Hits[I].VersionTime)]);
      if Hits[I].InTrash then
        NodeText := Format(SResultInTrash, [NodeText]);
      // The page node itself opens the page (or its history).
      Item := AddResult(Hits[I].PageId, Hits[I].Title, 0, 0, Hits[I].Commit, Hits[I].InTrash);
      PageNode := FResultsTree.Items.AddObject(nil,
        Format(SResultsPage, [NodeText, Length(Hits[I].Matches)]), Pointer(PtrInt(Item + 1)));
      if Hits[I].InTitle then
        Continue;
      for J := 0 to High(Hits[I].Matches) do
      begin
        Item := AddResult(Hits[I].PageId, Hits[I].Title, Hits[I].Matches[J].Start,
          Hits[I].Matches[J].Length, Hits[I].Commit, Hits[I].InTrash);
        FResultsTree.Items.AddChildObject(PageNode, Format(SResultLine,
          [Hits[I].Matches[J].Line, Hits[I].Matches[J].Snippet]), Pointer(PtrInt(Item + 1)));
      end;
      PageNode.Expanded := True;
    end;
  finally
    FResultsTree.Items.EndUpdate;
  end;
  FResultsSplitter.Visible := True;
  FResultsPanel.Visible := True;
  FResultsSplitter.Top := FResultsPanel.Top - FResultsSplitter.Height;
end;

procedure TMainForm.OpenResult(AIndex: Integer);
var
  Node: TTreeNode;
  Restored: Boolean;
  R: TResultItem;
begin
  if not Ready or (AIndex < 0) or (AIndex > High(FResults)) then
    Exit;
  R := FResults[AIndex];
  // Decision BV: an old version, or a page in the Trash, opens in its
  // history (read only), on that version with the match selected.
  if (Length(R.Commit) > 0) or R.InTrash then
  begin
    if not LeaveEditMode then
      Exit;
    ShowPageHistoryAt(FSession, R.PageId, R.Title, FEditor.Font, FSettings.WordWrap,
      R.Commit, R.Start, R.Length, Restored);
    if Ready and Restored then
    begin
      RefreshPageInfo(R.PageId);
      RefreshDrafts;
      if R.PageId = FShownPageId then
        ShowPage(R.PageId);
      UpdateStatus;
    end;
    Exit;
  end;
  if FResults[AIndex].PageId <> FShownPageId then
  begin
    Node := NodeById(FResults[AIndex].PageId);
    if Node = nil then
      Exit;
    FTree.Selected := Node;
    if FShownPageId <> FResults[AIndex].PageId then
      Exit;  // still editing another page: the question decides
  end;
  if FResults[AIndex].Start > 0 then
    SelectInMemo(FEditor, FResults[AIndex].Start, FResults[AIndex].Length);
  if FEditor.CanFocus then
    FEditor.SetFocus;
end;

procedure TMainForm.ResultsDblClick(Sender: TObject);
begin
  if (FResultsTree.Selected <> nil) and (FResultsTree.Selected.Data <> nil) then
    OpenResult(PtrInt(FResultsTree.Selected.Data) - 1);
end;

procedure TMainForm.ResultsKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_RETURN) and (Shift = []) then
  begin
    Key := 0;
    ResultsDblClick(nil);
  end;
end;

procedure TMainForm.ResultsCloseClick(Sender: TObject);
begin
  ClearResults;
end;

{ ---------- phase 4.2b ---------- }

{ Decision BU: leave the edit mode throwing the changes away, after asking
  when there are any. The draft of this edit goes too. }
procedure TMainForm.CancelEditClick(Sender: TObject);
var
  PageId, PageTitle: string;
  Node: TTreeNode;
begin
  if not FEditing then
    Exit;
  PageId := FEditPageId;
  if FEditor.Text <> FCommittedText then
  begin
    Node := NodeById(PageId);
    if Node <> nil then
      PageTitle := Node.Text
    else
      PageTitle := '';
    if QuestionDlg(SAppTitle, Format(SConfirmCancelEdit, [PageTitle]), mtConfirmation,
      [mrOK, SDiscardChangesButton, mrCancel, SKeepEditingButton], 0) <> mrOK then
      Exit;
  end;
  try
    FSession.DiscardEdit(PageId);
  except
    on E: Exception do
    begin
      ShowError(E);
      Exit;
    end;
  end;
  EndEditUi;
  RefreshDrafts;
  ShowPage(PageId);
  UpdateStatus;
end;

{ The search window's lists again from the notebook (or empty). }
procedure TMainForm.ReloadSearchTerms;
begin
  if FSearchForm = nil then
    Exit;
  FSearchForm.RememberTerms := FSettings.RememberSearchTerms;
  FSearchForm.Session := nil;
  if Ready then
    FSearchForm.Session := FSession;
end;

{ After Preferences changed Remember Search Terms (decision BU). }
procedure TMainForm.RememberTermsChanged;
begin
  if FSearchForm <> nil then
    FSearchForm.RememberTerms := FSettings.RememberSearchTerms;
  // Turning it off offers to delete what is already saved.
  if not FSettings.RememberSearchTerms and Ready and
    (QuestionDlg(SAppTitle, SForgetTerms, mtConfirmation,
      [mrYes, SForgetDelete, mrNo, SForgetKeep], 0) = mrYes) then
  begin
    try
      FSession.ClearSearchHistory;
    except
      on E: Exception do
      begin
        ShowError(E);
        Exit;
      end;
    end;
    ReloadSearchTerms;
    SetPanelText(PanelMode, SHistoryCleared);
  end;
end;

procedure TMainForm.ClearHistoryClick(Sender: TObject);
begin
  if not Ready then
    Exit;
  if QuestionDlg(SAppTitle, SConfirmClearHistory, mtConfirmation,
    [mrOK, SClearButton, mrCancel, SCancel], 0) <> mrOK then
    Exit;
  try
    FSession.ClearSearchHistory;
  except
    on E: Exception do
    begin
      ShowError(E);
      Exit;
    end;
  end;
  ReloadSearchTerms;
  SetPanelText(PanelMode, SHistoryCleared);
end;

procedure TMainForm.WndProc(var TheMessage: TLMessage);
begin
  // Another instance asked us to come to the front (decision AG).
  if (ShowInstanceMessage <> 0) and (TheMessage.Msg = ShowInstanceMessage) then
  begin
    RestoreFromTray;
    TheMessage.Result := 1;
    Exit;
  end;
  {$IFDEF WINDOWS}
  // RF03: lock before the computer sleeps.
  if (TheMessage.Msg = WM_POWERBROADCAST) and (TheMessage.WParam = PBT_APMSUSPEND) and
    FSettings.LockOnSuspend then
    AutoLock;
  // Windows is shutting down: no tray, no question (the edit is kept as a
  // draft by CloseSession).
  if TheMessage.Msg = WM_QUERYENDSESSION then
    FExiting := True;
  {$ENDIF}
  inherited WndProc(TheMessage);
end;

{ ---------- lock and tray (RF03, RF08) ---------- }

function TMainForm.Ready: Boolean;
begin
  Result := (FSession <> nil) and not FSession.IsLocked;
end;

function TMainForm.NotebookLocked: Boolean;
begin
  Result := (FSession <> nil) and FSession.IsLocked;
end;

procedure TMainForm.BuildLockPanel;
var
  Box, Buttons: TPanel;
  Title, Prompt: TLabel;
  UnlockButton, CloseButton: TButton;
begin
  FLockPanel := TPanel.Create(Self);
  FLockPanel.Parent := Self;
  FLockPanel.Align := alClient;
  FLockPanel.BevelOuter := bvNone;
  FLockPanel.Visible := False;

  Box := TPanel.Create(Self);
  Box.Parent := FLockPanel;
  Box.BevelOuter := bvNone;
  Box.AutoSize := True;
  Box.Constraints.MinWidth := 300;
  Box.AnchorHorizontalCenterTo(FLockPanel);
  Box.AnchorVerticalCenterTo(FLockPanel);

  Title := TLabel.Create(Self);
  Title.Parent := Box;
  Title.Align := alTop;
  Title.Top := 0;
  Title.Caption := SLockedTitle;
  Title.Font.Style := [fsBold];

  FLockName := TLabel.Create(Self);
  FLockName.Parent := Box;
  FLockName.Align := alTop;
  FLockName.Top := 10;
  FLockName.BorderSpacing.Top := 2;

  Prompt := TLabel.Create(Self);
  Prompt.Parent := Box;
  Prompt.Align := alTop;
  Prompt.Top := 20;
  Prompt.Caption := SLockedPrompt;
  Prompt.BorderSpacing.Top := 12;

  FLockPassword := TEdit.Create(Self);
  FLockPassword.Parent := Box;
  FLockPassword.Align := alTop;
  FLockPassword.Top := 30;
  FLockPassword.EchoMode := emPassword;
  FLockPassword.PasswordChar := '*';
  FLockPassword.BorderSpacing.Top := 2;
  FLockPassword.OnKeyDown := @LockPasswordKeyDown;

  FLockError := TLabel.Create(Self);
  FLockError.Parent := Box;
  FLockError.Align := alTop;
  FLockError.Top := 40;
  FLockError.Font.Color := $0000C0;
  FLockError.WordWrap := True;
  FLockError.BorderSpacing.Top := 4;

  Buttons := TPanel.Create(Self);
  Buttons.Parent := Box;
  Buttons.Align := alTop;
  Buttons.Top := 50;
  Buttons.BevelOuter := bvNone;
  Buttons.AutoSize := True;
  Buttons.BorderSpacing.Top := 8;
  Buttons.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Buttons.ChildSizing.ControlsPerLine := 2;
  Buttons.ChildSizing.HorizontalSpacing := 6;
  UnlockButton := TButton.Create(Self);
  UnlockButton.Parent := Buttons;
  UnlockButton.AutoSize := True;
  UnlockButton.Caption := SUnlockButton;
  UnlockButton.OnClick := @UnlockClick;
  CloseButton := TButton.Create(Self);
  CloseButton.Parent := Buttons;
  CloseButton.AutoSize := True;
  CloseButton.Caption := SCloseNotebookButton;
  CloseButton.OnClick := @CloseNotebookClick;
end;

procedure TMainForm.BuildTray;
begin
  FTrayMenu := TPopupMenu.Create(Self);
  FTrayMenu.OnPopup := @TrayMenuPopup;
  AddMenuItem(FTrayMenu, STrayOpen, @TrayOpenClick).Default := True;
  FTrayLockItem := AddMenuItem(FTrayMenu, STrayLock, @LockClick);
  AddMenuItem(FTrayMenu, '-', nil);
  AddMenuItem(FTrayMenu, STrayExit, @ExitClick);

  FTray := TTrayIcon.Create(Self);
  FTray.Icon.Assign(Application.Icon);
  FTray.PopUpMenu := FTrayMenu;
  FTray.OnDblClick := @TrayOpenClick;
  FTray.Hint := SAppTitle;
  FTray.Visible := True;
end;

procedure TMainForm.LockClick(Sender: TObject);
begin
  LockNotebook(False);
end;

{ Decision BA: an edit in progress becomes a draft without asking. The page
  text, the titles and the commit message leave the window before the keys
  are wiped. }
procedure TMainForm.LockNotebook(AAuto: Boolean);
var
  I: Integer;
begin
  if not Ready then
    Exit;
  if FEditing then
  begin
    try
      if FEditor.Text <> FCommittedText then
        FSession.KeepDraft(FEditPageId, FEditor.Text)
      else
        FSession.DiscardEdit(FEditPageId);
    except
      // The last automatic draft is still there; locking goes on.
    end;
    EndEditUi;
  end;

  FLockedSelect := SelectedPageId;
  FLockedExpanded.Clear;
  for I := 0 to FTree.Items.Count - 1 do
    if FTree.Items[I].Expanded then
      FLockedExpanded.Add(NodeId(FTree.Items[I]));

  FDraftBar.Visible := False;
  FDraftLabel.Caption := '';
  if Assigned(FSearchForm) then
  begin
    FSearchForm.Hide;
    FSearchForm.Session := nil;
  end;
  ClearResults;
  FEditor.Lines.Clear;
  FCommittedText := '';
  FMessageEdit.Text := '';
  FShownPageId := '';
  FHintNode := nil;
  FTree.Hint := '';
  FTree.Items.Clear;
  FPageIds.Clear;
  FPageCreated.Clear;
  FPageModified.Clear;

  try
    FSession.Lock(AAuto);
  except
    // Recording the lock failed: the keys must go anyway.
    FSession.Vault.Lock;
  end;
  SetLockedView(True);
  UpdateStatus;
  UpdateTray;
end;

{ RF03 and decision BC: automatic locks first cancel the app's own open
  dialogs, which return as if Cancel had been clicked. }
procedure TMainForm.AutoLock;
begin
  if not Ready then
    Exit;
  CancelOpenDialogs;
  LockNotebook(True);
end;

procedure TMainForm.CancelOpenDialogs;
var
  I: Integer;
  F: TCustomForm;
begin
  for I := Screen.CustomFormCount - 1 downto 0 do
  begin
    F := Screen.CustomForms[I];
    if (F <> Self) and (fsModal in F.FormState) then
      F.ModalResult := mrCancel;
  end;
end;

procedure TMainForm.SetLockedView(ALocked: Boolean);
begin
  if ALocked then
  begin
    FTreeWasVisible := FTree.Visible;
    FTree.Visible := False;
    FSplitter.Visible := False;
    FEditorPanel.Visible := False;
    FLockName.Caption := ExtractFileName(FFileName);
    FLockError.Caption := '';
    FLockPassword.Text := '';
    FLockPanel.Visible := True;
    if FLockPassword.CanFocus then
      FLockPassword.SetFocus;
  end
  else
  begin
    FLockPanel.Visible := False;
    FLockPassword.Text := '';
    FLockError.Caption := '';
    FEditorPanel.Visible := True;
    FTree.Visible := FTreeWasVisible;
    FSplitter.Visible := FTreeWasVisible;
    if FTreeWasVisible then
      FSplitter.Left := FTree.Left + FTree.Width + 1;
  end;
end;

procedure TMainForm.UnlockClick(Sender: TObject);
var
  Password: TBytes;
  OldCursor: TCursor;
begin
  if not NotebookLocked then
    Exit;
  Password := TakePassword(FLockPassword);
  OldCursor := Screen.Cursor;
  Screen.Cursor := crHourGlass;
  try
    try
      Application.ProcessMessages;
      FSession.Unlock(Password);
    except
      on E: Exception do
      begin
        // Wrong password (counted, RF73), damaged file, ...
        FLockError.Caption := E.Message;
        if FLockPassword.CanFocus then
          FLockPassword.SetFocus;
        Exit;
      end;
    end;
  finally
    Screen.Cursor := OldCursor;
    Wipe(Password);
  end;

  FLastInput := GetTickCount64;
  SetLockedView(False);
  if Assigned(FSearchForm) then
    FSearchForm.Session := FSession;
  RefreshDrafts;
  ReloadTree(FLockedSelect);
  FLockedSelect := '';
  UpdateStatus;
  UpdateTray;
  if FTree.Visible and FTree.CanFocus then
    FTree.SetFocus;
  // RF73: wrong passwords typed while the notebook was locked.
  if FSession.Vault.FailedAttemptsBeforeUnlock > 0 then
    MessageDlg(Format(SFailedAttemptsSinceLock, [FSession.Vault.FailedAttemptsBeforeUnlock,
      UtcToLocalText(FSession.Vault.LastFailedAtBeforeUnlock)]), mtWarning, [mbOK], 0);
end;

procedure TMainForm.LockPasswordKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_RETURN) and (Shift = []) then
  begin
    Key := 0;
    UnlockClick(nil);
  end;
end;

procedure TMainForm.AppUserInput(Sender: TObject; Msg: Cardinal);
begin
  FLastInput := GetTickCount64;
end;

procedure TMainForm.IdleTimerTick(Sender: TObject);
begin
  // RF03: after LockAfterMinutes without keyboard or mouse in the app.
  if Ready and (FSettings.LockAfterMinutes > 0) and
    (GetTickCount64 - FLastInput >= QWord(FSettings.LockAfterMinutes) * 60000) then
    AutoLock;
end;

procedure TMainForm.FormWindowStateChange(Sender: TObject);
begin
  if WindowState <> wsMinimized then
  begin
    FRestoreState := WindowState;
    Exit;
  end;
  if FSettings.LockOnMinimize then
    AutoLock;
  // RF08 (decision BD): out of the taskbar, into the tray.
  if FSettings.MinimizeToTray and FTray.Visible then
    Application.QueueAsyncCall(@HideLater, 0);
end;

procedure TMainForm.HideLater(Data: PtrInt);
begin
  if WindowState = wsMinimized then
    Hide;
end;

procedure TMainForm.RestoreFromTray;
begin
  Show;
  if WindowState = wsMinimized then
    WindowState := FRestoreState;
  BringToFront;
  Application.BringToFront;
  if NotebookLocked and FLockPassword.CanFocus then
    FLockPassword.SetFocus;
end;

procedure TMainForm.TrayOpenClick(Sender: TObject);
begin
  // RF08: when locked, the window opens on the password.
  RestoreFromTray;
end;

procedure TMainForm.TrayMenuPopup(Sender: TObject);
begin
  FTrayLockItem.Enabled := Ready;
end;

procedure TMainForm.UpdateTray;
begin
  if NotebookLocked then
    FTray.Hint := STrayHintLocked
  else
    FTray.Hint := SAppTitle;
end;

end.
