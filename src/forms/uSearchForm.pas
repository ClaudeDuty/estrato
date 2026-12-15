unit uSearchForm;

{ Search window for the current page (phase 4.2, RF30-RF37, decisions BM
  and BN): tabs Find and Replace, the term history of the notebook (RF35),
  options, the three modes, and Find Next / Find Previous / Count /
  Find All / Replace / Replace All; Find in Notebook (phase 4.3) searches
  several pages with a scope and can be stopped with Esc; Replace in
  Notebook (phase 5.6b, RF34) previews a replacement in several pages and
  writes it as one commit. Not modal: it stays over the main window
  and turns semitransparent when it loses focus (RF36). Errors (an invalid
  regular expression, RF37) show inside the window.

  The window works on the editor it is given; the main window decides what
  editing means (OnRequestEdit, decision BN) and shows Find All in its
  results panel (OnFindAll). Built in code (decision AF). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, StdCtrls, ExtCtrls, ComCtrls,
  LCLType, uSession, uSearch, uNotebookSearch;

type
  { True when the editor is (now) in edit mode. }
  TSearchEditRequest = function: Boolean of object;
  TSearchResultsEvent = procedure(const AText: UnicodeString;
    const Matches: TSearchMatchArray) of object;
  TNotebookResultsEvent = procedure(const Hits: TNotebookHitArray) of object;
  { False when the user cancelled leaving the edit mode. }
  TSearchLeaveEdit = function: Boolean of object;

  TSearchForm = class(TForm)
  private
    FEditor: TMemo;
    FSession: TSession;
    FTabs: TTabControl;
    FFindCombo, FReplaceCombo: TComboBox;
    FReplaceRow: TPanel;
    FMatchCase, FWholeWord, FIgnoreAccents, FWrapAround, FInSelection: TCheckBox;
    FModeGroup: TRadioGroup;
    FDotNewline: TCheckBox;
    FStatus: TLabel;
    FReplaceButton, FReplaceAllButton: TButton;
    FFindNextButton, FFindPreviousButton, FCountButton, FFindAllButton: TButton;
    // Replace in Notebook (phase 5.6b)
    FPreviewButton: TButton;
    FOnLeaveEdit: TSearchLeaveEdit;
    FOnNotebookReplaced: TNotifyEvent;
    // Find in Notebook (phase 4.3)
    FNotebookBox: TPanel;
    FScopeGroup: TRadioGroup;
    FIncludeTrash, FOldVersions, FTitlesOnly: TCheckBox;
    FCurrentPageId: string;
    FSearching, FCancel: Boolean;
    FOnNotebookResults: TNotebookResultsEvent;
    FOnRequestEdit: TSearchEditRequest;
    FOnFindAll: TSearchResultsEvent;
    FRememberTerms: Boolean;
    procedure SetSession(ASession: TSession);
    function CurrentOptions: TSearchOptions;
    function MakeSearcher(out Searcher: TTextSearcher): Boolean;
    procedure RememberTerm(const Term: string; AReplace: Boolean);
    procedure PutOnTop(Combo: TComboBox; const Term: string);
    procedure LoadHistory;
    procedure ShowStatus(const Msg: string; IsError: Boolean = False);
    function EnsureEditing: Boolean;
    function DoFind(Backwards: Boolean): Boolean;
    function ScopeMatches(Searcher: TTextSearcher; const AText: UnicodeString): TSearchMatchArray;
    procedure TabChange(Sender: TObject);
    procedure ModeClick(Sender: TObject);
    procedure NotebookOptionClick(Sender: TObject);
    procedure NotebookFindAll;
    procedure PreviewClick(Sender: TObject);
    procedure FindNextClick(Sender: TObject);
    procedure FindPreviousClick(Sender: TObject);
    procedure CountClick(Sender: TObject);
    procedure FindAllClick(Sender: TObject);
    procedure ReplaceClick(Sender: TObject);
    procedure ReplaceAllClick(Sender: TObject);
    procedure CloseClick(Sender: TObject);
    procedure ComboKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormKeyDownHandler(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormActivateHandler(Sender: TObject);
    procedure FormDeactivateHandler(Sender: TObject);
  public
    constructor CreateFor(AOwner: TForm; AEditor: TMemo);
    { Shows the window on Find or Replace, with the editor's selection as
      the term when it is a short single line. }
    procedure ShowSearch(AReplace: Boolean);
    { F3 / Shift+F3: the last term again. Opens the window when there is
      none, or when it was not found. }
    function FindAgain(Backwards: Boolean): Boolean;
    { nil when the notebook is closed or locked: the terms leave the window. }
    property Session: TSession write SetSession;
    property OnRequestEdit: TSearchEditRequest read FOnRequestEdit write FOnRequestEdit;
    property OnFindAll: TSearchResultsEvent read FOnFindAll write FOnFindAll;
    { Decision BU: off = terms stay only in this window's lists, until the
      notebook is locked or closed; nothing is written to the notebook. }
    property RememberTerms: Boolean read FRememberTerms write FRememberTerms;
    { The page shown, the start of the first two scopes of Find in Notebook. }
    property CurrentPageId: string read FCurrentPageId write FCurrentPageId;
    property OnNotebookResults: TNotebookResultsEvent read FOnNotebookResults
      write FOnNotebookResults;
    { Replace in Notebook: leave the edit mode first (decision CL); after a
      replacement, the main window shows the new texts. }
    property OnLeaveEdit: TSearchLeaveEdit read FOnLeaveEdit write FOnLeaveEdit;
    property OnNotebookReplaced: TNotifyEvent read FOnNotebookReplaced
      write FOnNotebookReplaced;
  end;

implementation

uses
  uSearchHistory, uFormUtils, uNotebookReplace, uReplacePreviewForm;

resourcestring
  SFindCaption = 'Find';
  SReplaceCaption = 'Replace';
  SFindTab = 'Find';
  SReplaceTab = 'Replace';
  SFindLabel = 'Find What:';
  SReplaceLabel = 'Replace With:';
  SMatchCase = 'Match Case';
  SWholeWord = 'Whole Word';
  SIgnoreAccents = 'Ignore Accents';
  SWrapAround = 'Wrap Around';
  SInSelection = 'In Selection';
  SModeGroup = 'Search Mode';
  SModeNormal = 'Normal';
  SModeExtended = 'Extended (\n, \r, \t, \x.., \u....)';
  SModeRegex = 'Regular Expression';
  SDotNewline = '. Matches Newline';
  SFindNextButton = 'Find Next';
  SFindPreviousButton = 'Find Previous';
  SCountButton = 'Count';
  SFindAllButton = 'Find All';
  SReplaceButton = 'Replace';
  SReplaceAllButton = 'Replace All';
  SCloseButton = 'Close';
  SNotFound = 'Not found.';
  SWrappedToStart = 'Reached the end; continued from the start.';
  SWrappedToEnd = 'Reached the start; continued from the end.';
  SMatchCount = 'Matches: %d';
  SReplacedCount = 'Replacements: %d';
  SNotebookCaption = 'Find in Notebook';
  SNotebookTab = 'Find in Notebook';
  SScopeGroup = 'Scope';
  SScopeCurrent = 'Current Page';
  SScopeSubpages = 'Page and Subpages';
  SScopeNotebook = 'Whole Notebook';
  SIncludeTrash = 'Include Trash';
  SOldVersions = 'Include Old Versions';
  STitlesOnly = 'Titles Only';
  SStopButton = 'Stop';
  SSearchingProgress = 'Searching... %d of %d';
  SNotebookCount = 'Matches: %d (pages: %d)';
  SStoppedCount = 'Stopped. Matches so far: %d (pages: %d)';
  SNotebookReplaceCaption = 'Replace in Notebook';
  SNotebookReplaceTab = 'Replace in Notebook';
  SPreviewButton = 'Preview...';
  SNothingToReplace = 'Nothing to replace: no page would change.';
  SNotebookReplaced = 'Replaced %d matches in %d pages.';
  SNotebookReplacedOne = 'Replaced %d matches in 1 page.';

const
  TabReplace = 1;
  TabNotebook = 2;
  TabNotebookReplace = 3;

const
  ButtonWidth = 110;

constructor TSearchForm.CreateFor(AOwner: TForm; AEditor: TMemo);
var
  Content, FieldsPanel, Buttons, FindRow, OptionsBox: TPanel;
  FindLabel, ReplaceLabel: TLabel;

  function AddButton(const ACaption: string; AOnClick: TNotifyEvent): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := Buttons;
    Result.Caption := ACaption;
    Result.OnClick := AOnClick;
    Result.Constraints.MinWidth := ButtonWidth;
    Result.AutoSize := True;
  end;

  function AddCheck(const ACaption: string): TCheckBox;
  begin
    Result := TCheckBox.Create(Self);
    Result.Parent := OptionsBox;
    Result.Caption := ACaption;
  end;

  function AddRow(ATop: Integer; const ACaption: string; out ALabel: TLabel;
    out ACombo: TComboBox): TPanel;
  begin
    Result := TPanel.Create(Self);
    Result.Parent := FieldsPanel;
    Result.Align := alTop;
    Result.Top := ATop;
    Result.BevelOuter := bvNone;
    Result.AutoSize := True;
    Result.BorderSpacing.Bottom := 6;
    ALabel := TLabel.Create(Self);
    ALabel.Parent := Result;
    ALabel.Align := alLeft;
    ALabel.Layout := tlCenter;
    ALabel.Caption := ACaption;
    ALabel.AutoSize := False;
    ALabel.Width := 100;
    ACombo := TComboBox.Create(Self);
    ACombo.Parent := Result;
    ACombo.Align := alClient;
    ACombo.Style := csDropDown;
    ACombo.AutoComplete := False;
    ACombo.OnKeyDown := @ComboKeyDown;
  end;

begin
  inherited CreateNew(AOwner);
  FEditor := AEditor;
  FRememberTerms := True;
  Caption := SFindCaption;
  BorderStyle := bsSizeToolWin;
  PopupMode := pmExplicit;
  PopupParent := AOwner;   // stays over the main window only
  Position := poOwnerFormCenter;
  Width := 600;
  Height := 330;
  Constraints.MinWidth := 480;
  Constraints.MinHeight := 300;
  KeyPreview := True;
  OnKeyDown := @FormKeyDownHandler;
  OnActivate := @FormActivateHandler;
  OnDeactivate := @FormDeactivateHandler;
  AlphaBlend := True;
  AlphaBlendValue := 255;

  FTabs := TTabControl.Create(Self);
  FTabs.Parent := Self;
  FTabs.Align := alClient;
  FTabs.Tabs.Add(SFindTab);
  FTabs.Tabs.Add(SReplaceTab);
  FTabs.Tabs.Add(SNotebookTab);
  FTabs.Tabs.Add(SNotebookReplaceTab);
  FTabs.OnChange := @TabChange;

  Content := TPanel.Create(Self);
  Content.Parent := FTabs;
  Content.Align := alClient;
  Content.BevelOuter := bvNone;
  Content.BorderWidth := 8;

  Buttons := TPanel.Create(Self);
  Buttons.Parent := Content;
  Buttons.Align := alRight;
  Buttons.BevelOuter := bvNone;
  Buttons.AutoSize := True;
  Buttons.BorderSpacing.Left := 10;
  Buttons.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Buttons.ChildSizing.ControlsPerLine := 1;
  Buttons.ChildSizing.VerticalSpacing := 4;
  Buttons.ChildSizing.EnlargeHorizontal := crsHomogenousChildResize;
  FFindNextButton := AddButton(SFindNextButton, @FindNextClick);
  FFindNextButton.Default := True;
  FFindPreviousButton := AddButton(SFindPreviousButton, @FindPreviousClick);
  FCountButton := AddButton(SCountButton, @CountClick);
  FFindAllButton := AddButton(SFindAllButton, @FindAllClick);
  FReplaceButton := AddButton(SReplaceButton, @ReplaceClick);
  FReplaceAllButton := AddButton(SReplaceAllButton, @ReplaceAllClick);
  FPreviewButton := AddButton(SPreviewButton, @PreviewClick);
  AddButton(SCloseButton, @CloseClick);

  FieldsPanel := TPanel.Create(Self);
  FieldsPanel.Parent := Content;
  FieldsPanel.Align := alClient;
  FieldsPanel.BevelOuter := bvNone;

  FindRow := AddRow(0, SFindLabel, FindLabel, FFindCombo);
  FReplaceRow := AddRow(50, SReplaceLabel, ReplaceLabel, FReplaceCombo);

  OptionsBox := TPanel.Create(Self);
  OptionsBox.Parent := FieldsPanel;
  OptionsBox.Align := alTop;
  OptionsBox.Top := 100;
  OptionsBox.BevelOuter := bvNone;
  OptionsBox.AutoSize := True;
  OptionsBox.BorderSpacing.Top := 4;
  OptionsBox.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  OptionsBox.ChildSizing.ControlsPerLine := 2;
  OptionsBox.ChildSizing.HorizontalSpacing := 16;
  OptionsBox.ChildSizing.VerticalSpacing := 2;
  FMatchCase := AddCheck(SMatchCase);
  FWholeWord := AddCheck(SWholeWord);
  FIgnoreAccents := AddCheck(SIgnoreAccents);
  FIgnoreAccents.Checked := True;  // RF30
  FWrapAround := AddCheck(SWrapAround);
  FWrapAround.Checked := True;
  FInSelection := AddCheck(SInSelection);

  // Find in Notebook only.
  FNotebookBox := TPanel.Create(Self);
  FNotebookBox.Parent := FieldsPanel;
  FNotebookBox.Align := alTop;
  FNotebookBox.Top := 150;
  FNotebookBox.BevelOuter := bvNone;
  FNotebookBox.AutoSize := True;
  FNotebookBox.BorderSpacing.Top := 6;
  FScopeGroup := TRadioGroup.Create(Self);
  FScopeGroup.Parent := FNotebookBox;
  FScopeGroup.Align := alTop;
  FScopeGroup.AutoSize := True;
  FScopeGroup.Caption := SScopeGroup;
  FScopeGroup.Columns := 3;
  FScopeGroup.Items.Add(SScopeCurrent);
  FScopeGroup.Items.Add(SScopeSubpages);
  FScopeGroup.Items.Add(SScopeNotebook);
  FScopeGroup.ItemIndex := 2;
  FScopeGroup.OnClick := @NotebookOptionClick;
  FIncludeTrash := TCheckBox.Create(Self);
  FIncludeTrash.Parent := FNotebookBox;
  FIncludeTrash.Align := alTop;
  FIncludeTrash.Top := 100;
  FIncludeTrash.Caption := SIncludeTrash;
  FIncludeTrash.BorderSpacing.Top := 4;
  FOldVersions := TCheckBox.Create(Self);
  FOldVersions.Parent := FNotebookBox;
  FOldVersions.Align := alTop;
  FOldVersions.Top := 200;
  FOldVersions.Caption := SOldVersions;
  FTitlesOnly := TCheckBox.Create(Self);
  FTitlesOnly.Parent := FNotebookBox;
  FTitlesOnly.Align := alTop;
  FTitlesOnly.Top := 300;
  FTitlesOnly.Caption := STitlesOnly;
  FTitlesOnly.OnClick := @NotebookOptionClick;

  FModeGroup := TRadioGroup.Create(Self);
  FModeGroup.Parent := FieldsPanel;
  FModeGroup.Align := alTop;
  FModeGroup.Top := 200;
  FModeGroup.AutoSize := True;
  FModeGroup.BorderSpacing.Top := 8;
  FModeGroup.Caption := SModeGroup;
  FModeGroup.Items.Add(SModeNormal);
  FModeGroup.Items.Add(SModeExtended);
  FModeGroup.Items.Add(SModeRegex);
  FModeGroup.ItemIndex := 0;
  FModeGroup.OnClick := @ModeClick;

  FDotNewline := TCheckBox.Create(Self);
  FDotNewline.Parent := FieldsPanel;
  FDotNewline.Align := alTop;
  FDotNewline.Top := 300;
  FDotNewline.Caption := SDotNewline;
  FDotNewline.BorderSpacing.Top := 4;

  FStatus := TLabel.Create(Self);
  FStatus.Parent := FieldsPanel;
  FStatus.Align := alTop;
  FStatus.Top := 400;
  FStatus.WordWrap := True;
  FStatus.BorderSpacing.Top := 8;
  FStatus.Caption := '';

  ModeClick(nil);
  NotebookOptionClick(nil);
  TabChange(nil);
end;

procedure TSearchForm.SetSession(ASession: TSession);
begin
  FSession := ASession;
  if FSession = nil then
  begin
    FCancel := True;  // a running notebook search stops
    // Search terms reveal the content: they leave the window too.
    FFindCombo.Items.Clear;
    FFindCombo.Text := '';
    FReplaceCombo.Items.Clear;
    FReplaceCombo.Text := '';
    FStatus.Caption := '';
  end
  else
    LoadHistory;
end;

procedure TSearchForm.LoadHistory;
var
  Terms: TStringArray;
  I: Integer;
  Kind: TSearchTermKind;
  Combo: TComboBox;
  Kept: string;
begin
  if (FSession = nil) or FSession.IsLocked then
    Exit;
  for Kind := Low(TSearchTermKind) to High(TSearchTermKind) do
  begin
    if Kind = stkFind then
      Combo := FFindCombo
    else
      Combo := FReplaceCombo;
    try
      Terms := FSession.SearchHistory.Terms(Kind);
    except
      Terms := nil;  // the history is a convenience
    end;
    Kept := Combo.Text;
    Combo.Items.BeginUpdate;
    try
      Combo.Items.Clear;
      for I := 0 to High(Terms) do
        Combo.Items.Add(Terms[I]);
    finally
      Combo.Items.EndUpdate;
    end;
    Combo.Text := Kept;
  end;
end;

procedure TSearchForm.PutOnTop(Combo: TComboBox; const Term: string);
var
  Kept: string;
  Found: Integer;
begin
  Kept := Combo.Text;
  Combo.Items.BeginUpdate;
  try
    Found := Combo.Items.IndexOf(Term);
    if Found >= 0 then
      Combo.Items.Delete(Found);
    Combo.Items.Insert(0, Term);
    while Combo.Items.Count > SearchHistoryLimit do
      Combo.Items.Delete(Combo.Items.Count - 1);
  finally
    Combo.Items.EndUpdate;
  end;
  Combo.Text := Kept;
end;

procedure TSearchForm.RememberTerm(const Term: string; AReplace: Boolean);
begin
  if Term = '' then
    Exit;
  if AReplace then
    PutOnTop(FReplaceCombo, Term)
  else
    PutOnTop(FFindCombo, Term);
  if not FRememberTerms or (FSession = nil) or FSession.IsLocked then
    Exit;
  try
    if AReplace then
      FSession.SearchHistory.Add(stkReplace, Term)
    else
      FSession.SearchHistory.Add(stkFind, Term);
  except
    // The history is a convenience; the search goes on.
  end;
end;

function TSearchForm.CurrentOptions: TSearchOptions;
begin
  Result := DefaultSearchOptions;
  Result.Mode := TSearchMode(FModeGroup.ItemIndex);
  Result.MatchCase := FMatchCase.Checked;
  Result.WholeWord := FWholeWord.Checked;
  Result.IgnoreAccents := FIgnoreAccents.Checked;
  Result.DotMatchesNewline := FDotNewline.Checked;
end;

function TSearchForm.MakeSearcher(out Searcher: TTextSearcher): Boolean;
begin
  Searcher := nil;
  try
    Searcher := TTextSearcher.Create(UTF8Decode(FFindCombo.Text), CurrentOptions);
  except
    on E: ESearchError do
    begin
      // RF37: the error stays in the window.
      ShowStatus(E.Message, True);
      Exit(False);
    end;
  end;
  RememberTerm(FFindCombo.Text, False);
  Result := True;
end;

procedure TSearchForm.ShowStatus(const Msg: string; IsError: Boolean);
begin
  FStatus.Caption := Msg;
  if IsError then
    FStatus.Font.Color := $0000C0
  else
    FStatus.Font.Color := clWindowText;
end;

function TSearchForm.EnsureEditing: Boolean;
begin
  // Decision BN: replacing needs the edit mode; the main window enters it.
  if Assigned(FOnRequestEdit) then
    Result := FOnRequestEdit()
  else
    Result := not FEditor.ReadOnly;
end;

function TSearchForm.DoFind(Backwards: Boolean): Boolean;
var
  Searcher: TTextSearcher;
  Match: TSearchMatch;
  PageText: UnicodeString;
  Wrapped: Boolean;
begin
  Result := False;
  if not MakeSearcher(Searcher) then
    Exit;
  try
    PageText := UTF8Decode(FEditor.Text);
    Searcher.SetText(PageText);
    if Backwards then
      Result := Searcher.FindBefore(FEditor.SelStart + 1, Match)
    else
      Result := Searcher.FindFrom(FEditor.SelStart + FEditor.SelLength + 1, Match);
    Wrapped := False;
    if not Result and FWrapAround.Checked then
    begin
      if Backwards then
        Result := Searcher.FindBefore(Length(PageText) + 2, Match)
      else
        Result := Searcher.FindFrom(1, Match);
      Wrapped := Result;
    end;
  finally
    Searcher.Free;
  end;
  if not Result then
  begin
    ShowStatus(SNotFound);
    Exit;
  end;
  SelectInMemo(FEditor, Match.Start, Match.Length);
  if not Wrapped then
    ShowStatus('')
  else if Backwards then
    ShowStatus(SWrappedToEnd)
  else
    ShowStatus(SWrappedToStart);
end;

{ All matches, or only those inside the selection when In Selection is on. }
function TSearchForm.ScopeMatches(Searcher: TTextSearcher;
  const AText: UnicodeString): TSearchMatchArray;
var
  All: TSearchMatchArray;
  First, Last, I, N: Integer;
begin
  Searcher.SetText(AText);
  All := Searcher.FindAll;
  if not FInSelection.Checked or (FEditor.SelLength = 0) then
    Exit(All);
  First := FEditor.SelStart + 1;
  Last := FEditor.SelStart + FEditor.SelLength;  // last position inside
  Result := nil;
  SetLength(Result, Length(All));
  N := 0;
  for I := 0 to High(All) do
    if (All[I].Start >= First) and (All[I].Start + All[I].Length - 1 <= Last) then
    begin
      Result[N] := All[I];
      Inc(N);
    end;
  SetLength(Result, N);
end;

procedure TSearchForm.FindNextClick(Sender: TObject);
begin
  DoFind(False);
end;

procedure TSearchForm.FindPreviousClick(Sender: TObject);
begin
  DoFind(True);
end;

procedure TSearchForm.CountClick(Sender: TObject);
var
  Searcher: TTextSearcher;
begin
  if not MakeSearcher(Searcher) then
    Exit;
  try
    ShowStatus(Format(SMatchCount,
      [Length(ScopeMatches(Searcher, UTF8Decode(FEditor.Text)))]));
  finally
    Searcher.Free;
  end;
end;

procedure TSearchForm.FindAllClick(Sender: TObject);
var
  Searcher: TTextSearcher;
  PageText: UnicodeString;
  Matches: TSearchMatchArray;
begin
  if FTabs.TabIndex = TabNotebook then
  begin
    NotebookFindAll;
    Exit;
  end;
  if not MakeSearcher(Searcher) then
    Exit;
  try
    PageText := UTF8Decode(FEditor.Text);
    Matches := ScopeMatches(Searcher, PageText);
  finally
    Searcher.Free;
  end;
  if Length(Matches) = 0 then
  begin
    ShowStatus(SNotFound);
    Exit;
  end;
  ShowStatus(Format(SMatchCount, [Length(Matches)]));
  if Assigned(FOnFindAll) then
    FOnFindAll(PageText, Matches);
end;

procedure TSearchForm.ReplaceClick(Sender: TObject);
var
  Searcher: TTextSearcher;
  Match: TSearchMatch;
  NewText: UnicodeString;
  Replaced: Boolean;
begin
  if not EnsureEditing then
    Exit;
  if not MakeSearcher(Searcher) then
    Exit;
  Replaced := False;
  try
    Searcher.SetText(UTF8Decode(FEditor.Text));
    // The selection is replaced only when it is exactly a match.
    if Searcher.FindFrom(FEditor.SelStart + 1, Match) and
      (Match.Start = FEditor.SelStart + 1) and (Match.Length = FEditor.SelLength) then
    begin
      try
        NewText := Searcher.Replacement(Match, UTF8Decode(FReplaceCombo.Text));
      except
        on E: ESearchError do
        begin
          ShowStatus(E.Message, True);
          Exit;
        end;
      end;
      FEditor.SelText := UTF8Encode(NewText);  // undoable with Ctrl+Z
      Replaced := True;
    end;
  finally
    Searcher.Free;
  end;
  if Replaced then
    RememberTerm(FReplaceCombo.Text, True);
  DoFind(False);
end;

procedure TSearchForm.ReplaceAllClick(Sender: TObject);
var
  Searcher: TTextSearcher;
  Source, NewText: UnicodeString;
  ReplacedCount, SelFrom: Integer;
  InSelection: Boolean;
begin
  if not EnsureEditing then
    Exit;
  if not MakeSearcher(Searcher) then
    Exit;
  try
    InSelection := FInSelection.Checked and (FEditor.SelLength > 0);
    SelFrom := FEditor.SelStart;
    if InSelection then
      Source := UTF8Decode(FEditor.SelText)
    else
      Source := UTF8Decode(FEditor.Text);
    Searcher.SetText(Source);
    try
      NewText := Searcher.ReplaceAll(UTF8Decode(FReplaceCombo.Text), ReplacedCount);
    except
      on E: ESearchError do
      begin
        ShowStatus(E.Message, True);
        Exit;
      end;
    end;
  finally
    Searcher.Free;
  end;
  if ReplacedCount > 0 then
  begin
    // Through the selection, so Ctrl+Z can undo it.
    if not InSelection then
      FEditor.SelectAll;
    FEditor.SelText := UTF8Encode(NewText);
    if InSelection then
      SelectInMemo(FEditor, SelFrom + 1, Length(NewText))
    else
      FEditor.SelStart := 0;
    RememberTerm(FReplaceCombo.Text, True);
  end;
  ShowStatus(Format(SReplacedCount, [ReplacedCount]));
end;

procedure TSearchForm.CloseClick(Sender: TObject);
begin
  FCancel := True;
  Hide;
end;

procedure TSearchForm.TabChange(Sender: TObject);
var
  IsReplace, IsNotebook, IsNotebookReplace, InPage: Boolean;
begin
  IsReplace := FTabs.TabIndex = TabReplace;
  IsNotebook := FTabs.TabIndex = TabNotebook;
  IsNotebookReplace := FTabs.TabIndex = TabNotebookReplace;
  InPage := not IsNotebook and not IsNotebookReplace;
  FReplaceRow.Visible := IsReplace or IsNotebookReplace;
  FReplaceButton.Visible := IsReplace;
  FReplaceAllButton.Visible := IsReplace;
  // Find and Replace in Notebook: scope instead of the page-only options
  // and buttons; the Trash, old versions and titles only for Find
  // (decision CJ).
  FNotebookBox.Visible := not InPage;
  FIncludeTrash.Visible := IsNotebook;
  FOldVersions.Visible := IsNotebook;
  FTitlesOnly.Visible := IsNotebook;
  FFindNextButton.Visible := InPage;
  FFindPreviousButton.Visible := InPage;
  FCountButton.Visible := InPage;
  FFindAllButton.Visible := not IsNotebookReplace;
  FPreviewButton.Visible := IsNotebookReplace;
  FPreviewButton.Default := IsNotebookReplace;
  FFindNextButton.Default := not IsNotebookReplace;
  FWrapAround.Visible := InPage;
  FInSelection.Visible := InPage;
  if IsNotebookReplace then
    Caption := SNotebookReplaceCaption
  else if IsNotebook then
    Caption := SNotebookCaption
  else if IsReplace then
    Caption := SReplaceCaption
  else
    Caption := SFindCaption;
end;

procedure TSearchForm.NotebookOptionClick(Sender: TObject);
begin
  // The Trash only with the whole notebook; old versions not with titles.
  FIncludeTrash.Enabled := FScopeGroup.ItemIndex = Ord(nsWholeNotebook);
  FOldVersions.Enabled := not FTitlesOnly.Checked;
end;

{ Phase 4.3: one page or version per step, the window kept responsive;
  Stop or Esc ends it, and so does locking or closing the notebook. }
procedure TSearchForm.NotebookFindAll;
var
  Search: TNotebookSearch;
  NotebookOptions: TNotebookSearchOptions;
  Hit: TNotebookHit;
  Hits: TNotebookHitArray;
  MatchTotal: Integer;
begin
  if FSearching then
  begin
    FCancel := True;
    Exit;
  end;
  if (FSession = nil) or FSession.IsLocked then
    Exit;
  NotebookOptions := Default(TNotebookSearchOptions);
  NotebookOptions.Scope := TNotebookScope(FScopeGroup.ItemIndex);
  NotebookOptions.StartPageId := FCurrentPageId;
  NotebookOptions.IncludeTrash := FIncludeTrash.Checked;
  NotebookOptions.IncludeOldVersions := FOldVersions.Checked;
  NotebookOptions.TitlesOnly := FTitlesOnly.Checked;
  try
    Search := TNotebookSearch.Create(FSession.Repo, UTF8Decode(FFindCombo.Text),
      CurrentOptions, NotebookOptions);
  except
    on E: ESearchError do
    begin
      ShowStatus(E.Message, True);
      Exit;
    end;
  end;
  RememberTerm(FFindCombo.Text, False);
  Hits := nil;
  MatchTotal := 0;
  FSearching := True;
  FCancel := False;
  FFindAllButton.Caption := SStopButton;
  try
    try
      while not FCancel do
      begin
        if (FSession = nil) or FSession.IsLocked then
        begin
          FCancel := True;
          Break;
        end;
        if not Search.Step(Hit) then
          Break;
        if Hit.PageId <> '' then
        begin
          SetLength(Hits, Length(Hits) + 1);
          Hits[High(Hits)] := Hit;
          Inc(MatchTotal, Length(Hit.Matches));
        end;
        if Search.Position mod 10 = 0 then
          ShowStatus(Format(SSearchingProgress, [Search.Position, Search.Count]));
        Application.ProcessMessages;
      end;
    except
      on E: Exception do
      begin
        ShowStatus(E.Message, True);
        Exit;
      end;
    end;
  finally
    Search.Free;
    FSearching := False;
    FFindAllButton.Caption := SFindAllButton;
  end;
  if FSession = nil then
    Exit;  // locked or closed meanwhile: the results go nowhere
  if FCancel then
    ShowStatus(Format(SStoppedCount, [MatchTotal, Length(Hits)]))
  else if Length(Hits) = 0 then
    ShowStatus(SNotFound)
  else
    ShowStatus(Format(SNotebookCount, [MatchTotal, Length(Hits)]));
  if (Length(Hits) > 0) and Assigned(FOnNotebookResults) then
    FOnNotebookResults(Hits);
end;

{ Phase 5.6b (RF34): leave the edit mode, plan the replacement, show the
  preview; the preview writes the commit. }
procedure TSearchForm.PreviewClick(Sender: TObject);
var
  Plan: TReplacePlan;
  Scope: TNotebookScope;
  Replaced, Matches: Integer;
begin
  if FSearching or (FSession = nil) or FSession.IsLocked then
    Exit;
  // Decision CL: an edit in progress ends first, as for any commit.
  if Assigned(FOnLeaveEdit) and not FOnLeaveEdit() then
    Exit;
  if (FSession = nil) or FSession.IsLocked then
    Exit;
  Scope := TNotebookScope(FScopeGroup.ItemIndex);
  try
    Plan := PlanReplace(FSession.Repo, FSession.Drafts, UTF8Decode(FFindCombo.Text),
      UTF8Decode(FReplaceCombo.Text), CurrentOptions, Scope, FCurrentPageId);
  except
    on E: Exception do
    begin
      // RF37: an invalid term (or an unreadable page) shows in the window.
      ShowStatus(E.Message, True);
      Exit;
    end;
  end;
  RememberTerm(FFindCombo.Text, False);
  RememberTerm(FReplaceCombo.Text, True);
  if Length(Plan.Candidates) = 0 then
  begin
    ShowStatus(SNothingToReplace);
    Exit;
  end;
  ShowStatus('');
  if not ShowReplacePreview(FSession, Plan, FEditor.Font, Replaced) then
    Exit;
  Matches := PlanMatches(Plan, True);
  if Replaced = 1 then
    ShowStatus(Format(SNotebookReplacedOne, [Matches]))
  else
    ShowStatus(Format(SNotebookReplaced, [Matches, Replaced]));
  if Assigned(FOnNotebookReplaced) then
    FOnNotebookReplaced(Self);
end;

procedure TSearchForm.ModeClick(Sender: TObject);
begin
  FDotNewline.Enabled := FModeGroup.ItemIndex = Ord(smRegex);
end;

procedure TSearchForm.ComboKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  // Enter: Find Next (Shift+Enter: Find Previous), unless the list is open.
  if (Key = VK_RETURN) and not TComboBox(Sender).DroppedDown then
  begin
    Key := 0;
    if FTabs.TabIndex = TabNotebook then
      NotebookFindAll
    else if FTabs.TabIndex = TabNotebookReplace then
      PreviewClick(nil)
    else
      DoFind(ssShift in Shift);
  end;
end;

procedure TSearchForm.FormKeyDownHandler(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_ESCAPE) and (Shift = []) then
  begin
    Key := 0;
    // RF37: Esc first stops a notebook search, then closes.
    if FSearching then
      FCancel := True
    else
      Hide;
  end
  else if (Key = VK_F3) and (Shift = []) then
  begin
    Key := 0;
    DoFind(False);
  end
  else if (Key = VK_F3) and (Shift = [ssShift]) then
  begin
    Key := 0;
    DoFind(True);
  end;
end;

procedure TSearchForm.FormActivateHandler(Sender: TObject);
begin
  AlphaBlendValue := 255;
end;

procedure TSearchForm.FormDeactivateHandler(Sender: TObject);
begin
  // RF36: see the text behind the window while working in the editor.
  AlphaBlendValue := 190;
end;

procedure TSearchForm.ShowSearch(AReplace: Boolean);
var
  Selected: string;
begin
  FTabs.TabIndex := Ord(AReplace);
  TabChange(nil);
  Selected := FEditor.SelText;
  if (Selected <> '') and (Length(Selected) <= 200) and
    (Pos(#10, Selected) = 0) and (Pos(#13, Selected) = 0) then
    FFindCombo.Text := Selected;
  ShowStatus('');
  Show;
  BringToFront;
  if FFindCombo.CanFocus then
  begin
    FFindCombo.SetFocus;
    FFindCombo.SelectAll;
  end;
end;

function TSearchForm.FindAgain(Backwards: Boolean): Boolean;
begin
  Result := False;
  if FFindCombo.Text = '' then
  begin
    ShowSearch(False);
    Exit;
  end;
  Result := DoFind(Backwards);
  if not Result and not Visible then
    Show;  // so "Not found" is seen
end;

end.
