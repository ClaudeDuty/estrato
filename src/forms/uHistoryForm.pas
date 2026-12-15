unit uHistoryForm;

{ Page history (phase 3, decisions BH and BI): the versions that changed
  the page's text, newest first, and the text of the selected one, read
  only. Restore This Version asks first and makes a new version (nothing
  is rewritten); it is off for the current version and for pages in the
  Trash. Phase 5.4 (decision BY): the tabs Content and Diff; Diff shows what
  the selected version changed, or, after Compare with Current, how it
  differs from the text now. Built in code (decision AF). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, StdCtrls, ExtCtrls, ComCtrls,
  Dialogs, uSession;

{ Shows the history of PageId (ATitle in the caption) with ATextFont.
  Restored is True when an old version was brought back. }
procedure ShowPageHistory(Session: TSession; const PageId, ATitle: string;
  ATextFont: TFont; AWordWrap: Boolean; out Restored: Boolean);
{ The same, opened on the version of ACommit (nil = the newest) with the
  span ASelStart / ASelLength selected (Find in Notebook, RF33). }
procedure ShowPageHistoryAt(Session: TSession; const PageId, ATitle: string;
  ATextFont: TFont; AWordWrap: Boolean; const ACommit: TBytes;
  ASelStart, ASelLength: Integer; out Restored: Boolean);

implementation

uses
  Clipbrd, uNotebook, uRepo, uCommitText, uBytes, uFormUtils, uDiff, uDiffView;

resourcestring
  SHistoryCaption = 'History of "%s"';
  SColNumber = '#';
  SColDate = 'Date';
  SColDescription = 'Description';
  SRestoreVersionButton = 'Restore This Version';
  SCopyTextButton = 'Copy Text';
  SCloseButton = 'Close';
  SNoVersions = 'This page has no versions.';
  SVersionUnavailable = 'The text of this version cannot be read: %s';
  SConfirmRevert = 'Restore "%s" to the version of %s?' + LineEnding + LineEnding +
    'The current text stays in the history.';
  SRestoreButton = 'Restore';
  SCancelButton = 'Cancel';
  SSameText = 'This version has the same text as the current one.';
  SContentTab = 'Content';
  SDiffTab = 'Diff';
  SCompareButton = 'Compare with Current';
  SDiffOfVersion = 'Changes made in version #%d:';
  SDiffToCurrent = 'From version #%d to the current text:';
  SNoDifferences = 'No differences.';
  SDiffUnavailable = 'One of the two texts cannot be read.';

type
  THistoryForm = class(TForm)
  private
    FSession: TSession;
    FPageId, FTitle: string;
    FVersions: TCommitInfoArray;   // newest first; item.Data = index
    FPageVisible: Boolean;         // not in the Trash
    FList: TListView;
    FSplitter: TSplitter;
    FTextMemo: TMemo;
    FRightTabs: TTabControl;
    FDiffView: TDiffView;
    FCompareCurrent: Boolean;  // Diff against the text now
    FRestoreButton, FCopyButton, FCompareButton: TButton;
    FRestored: Boolean;
    FInitialCommit: TBytes;          // version to select when shown
    FSelStart, FSelLength: Integer;  // span to select when shown
    procedure SelectVersion(const ACommit: TBytes);
    procedure FormShowHandler(Sender: TObject);
    procedure SelectLater(Data: PtrInt);
    procedure LoadVersions;
    function SelectedIndex: Integer;
    procedure ListSelectItem(Sender: TObject; Item: TListItem; Selected: Boolean);
    procedure RestoreClick(Sender: TObject);
    procedure CopyClick(Sender: TObject);
    procedure ShowSelected;
    procedure ShowDiff;
    procedure TabChange(Sender: TObject);
    procedure CompareClick(Sender: TObject);
  public
    constructor CreateFor(ASession: TSession; const APageId, ATitle: string;
      ATextFont: TFont; AWordWrap: Boolean);
  end;

constructor THistoryForm.CreateFor(ASession: TSession; const APageId, ATitle: string;
  ATextFont: TFont; AWordWrap: Boolean);
var
  Buttons: TPanel;
  CloseButton: TButton;

  function AddButton(const ACaption: string; AOnClick: TNotifyEvent): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := Buttons;
    Result.AutoSize := True;
    Result.Caption := ACaption;
    Result.OnClick := AOnClick;
  end;

begin
  inherited CreateNew(nil);
  FSession := ASession;
  FPageId := APageId;
  FTitle := ATitle;
  Caption := Format(SHistoryCaption, [ATitle]);
  BorderStyle := bsSizeable;
  BorderIcons := [biSystemMenu, biMaximize];
  Position := poMainFormCenter;
  Width := 820;
  Height := 520;
  BorderWidth := 8;

  Buttons := TPanel.Create(Self);
  Buttons.Parent := Self;
  Buttons.Align := alBottom;
  Buttons.BevelOuter := bvNone;
  Buttons.AutoSize := True;
  Buttons.BorderSpacing.Top := 8;
  Buttons.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Buttons.ChildSizing.ControlsPerLine := 4;
  Buttons.ChildSizing.HorizontalSpacing := 6;
  FRestoreButton := AddButton(SRestoreVersionButton, @RestoreClick);
  FCompareButton := AddButton(SCompareButton, @CompareClick);
  FCopyButton := AddButton(SCopyTextButton, @CopyClick);
  CloseButton := AddButton(SCloseButton, nil);
  CloseButton.Cancel := True;
  CloseButton.ModalResult := mrCancel;

  FList := TListView.Create(Self);
  FList.Parent := Self;
  FList.Align := alLeft;
  FList.Width := 360;
  FList.ViewStyle := vsReport;
  FList.ReadOnly := True;
  FList.RowSelect := True;
  FList.HideSelection := False;
  FList.MultiSelect := False;
  with FList.Columns.Add do
  begin
    Caption := SColNumber;
    Width := 45;
    Alignment := taRightJustify;
  end;
  with FList.Columns.Add do
  begin
    Caption := SColDate;
    Width := 130;
  end;
  with FList.Columns.Add do
  begin
    Caption := SColDescription;
    Width := 170;
  end;
  FList.OnSelectItem := @ListSelectItem;

  FSplitter := TSplitter.Create(Self);
  FSplitter.Parent := Self;
  FSplitter.Align := alLeft;
  FSplitter.Left := FList.Width + 1;

  FRightTabs := TTabControl.Create(Self);
  FRightTabs.Parent := Self;
  FRightTabs.Align := alClient;
  FRightTabs.Tabs.Add(SContentTab);
  FRightTabs.Tabs.Add(SDiffTab);
  FRightTabs.OnChange := @TabChange;

  FDiffView := TDiffView.Create(Self);
  FDiffView.Parent := FRightTabs;
  FDiffView.Align := alClient;
  FDiffView.UseFont(ATextFont);
  FDiffView.Visible := False;

  // The same native control as the editor, read only (decision AN).
  FTextMemo := TWordBreakMemo.Create(Self);
  FTextMemo.Parent := FRightTabs;
  FTextMemo.Align := alClient;
  FTextMemo.ReadOnly := True;
  FTextMemo.HideSelection := False;
  FTextMemo.Font.Assign(ATextFont);
  FTextMemo.WordWrap := AWordWrap;
  if AWordWrap then
    FTextMemo.ScrollBars := ssAutoVertical
  else
    FTextMemo.ScrollBars := ssAutoBoth;

  LoadVersions;
  ActiveControl := FList;
end;

procedure THistoryForm.LoadVersions;
var
  Tree: TNotebookTree;
  I: Integer;
  Item: TListItem;
  Description: string;
begin
  Tree := FSession.Repo.LoadTree;
  try
    FPageVisible := TRepository.IsVisible(Tree, FPageId);
  finally
    Tree.Free;
  end;
  FVersions := FSession.Repo.PageVersions(FPageId);
  FList.Items.BeginUpdate;
  try
    FList.Items.Clear;
    for I := 0 to High(FVersions) do
    begin
      // The user's commit message, or the automatic description (RF65).
      Description := FSession.Repo.GetMessage(FVersions[I]);
      if Description = '' then
        Description := DescribeCommit(FSession.Repo, FVersions[I]);
      Item := FList.Items.Add;
      Item.Caption := IntToStr(FVersions[I].Seq);
      Item.SubItems.Add(FormatCommitTime(FVersions[I]));
      Item.SubItems.Add(Description);
      Item.Data := Pointer(PtrInt(I));
    end;
  finally
    FList.Items.EndUpdate;
  end;
  if FList.Items.Count > 0 then
    FList.Selected := FList.Items[0]
  else
  begin
    FTextMemo.Text := SNoVersions;
    FRestoreButton.Enabled := False;
    FCopyButton.Enabled := False;
    FCompareButton.Enabled := False;
  end;
end;

function THistoryForm.SelectedIndex: Integer;
begin
  if FList.Selected = nil then
    Result := -1
  else
    Result := PtrInt(FList.Selected.Data);
end;

procedure THistoryForm.ListSelectItem(Sender: TObject; Item: TListItem; Selected: Boolean);
begin
  if Selected then
  begin
    FCompareCurrent := False;
    ShowSelected;
  end;
end;

procedure THistoryForm.TabChange(Sender: TObject);
begin
  FTextMemo.Visible := FRightTabs.TabIndex = 0;
  FDiffView.Visible := FRightTabs.TabIndex = 1;
end;

procedure THistoryForm.CompareClick(Sender: TObject);
begin
  FCompareCurrent := True;
  FRightTabs.TabIndex := 1;
  TabChange(nil);
  ShowDiff;
end;

{ What the selected version changed (against the version before it), or,
  after Compare with Current, how it differs from the newest text. }
procedure THistoryForm.ShowDiff;
var
  VersionIndex, Added, Removed: Integer;
  OldText, NewText: string;
  Diff: TDiffLines;
begin
  FDiffView.ClearAll;
  VersionIndex := SelectedIndex;
  if VersionIndex < 0 then
    Exit;
  try
    if FCompareCurrent then
    begin
      FDiffView.AddHeader(Format(SDiffToCurrent, [FVersions[VersionIndex].Seq]));
      OldText := FSession.Repo.PageTextAt(FPageId, FVersions[VersionIndex].Hash);
      NewText := FSession.Repo.PageTextAt(FPageId, FVersions[0].Hash);
    end
    else
    begin
      FDiffView.AddHeader(Format(SDiffOfVersion, [FVersions[VersionIndex].Seq]));
      if VersionIndex < High(FVersions) then
        OldText := FSession.Repo.PageTextAt(FPageId, FVersions[VersionIndex + 1].Hash)
      else
        OldText := '';  // the first version: everything was added
      NewText := FSession.Repo.PageTextAt(FPageId, FVersions[VersionIndex].Hash);
    end;
  except
    on Exception do
    begin
      FDiffView.AddNote(SDiffUnavailable);
      FDiffView.Finish;
      Exit;
    end;
  end;
  Diff := DiffText(OldText, NewText);
  DiffStats(Diff, Added, Removed);
  if Added + Removed = 0 then
    FDiffView.AddNote(SNoDifferences)
  else
    FDiffView.AddDiff(Diff);
  FDiffView.Finish;
end;

procedure THistoryForm.ShowSelected;
var
  VersionIndex: Integer;
begin
  VersionIndex := SelectedIndex;
  FTextMemo.Lines.Clear;
  FCopyButton.Enabled := False;
  // Version 0 is the text the page has now.
  FRestoreButton.Enabled := FPageVisible and (VersionIndex > 0);
  FCompareButton.Enabled := VersionIndex > 0;
  ShowDiff;
  if VersionIndex < 0 then
    Exit;
  try
    FTextMemo.Text := FSession.Repo.PageTextAt(FPageId, FVersions[VersionIndex].Hash);
    FCopyButton.Enabled := True;
  except
    on E: Exception do
    begin
      FTextMemo.Text := Format(SVersionUnavailable, [E.Message]);
      FRestoreButton.Enabled := False;
    end;
  end;
  FTextMemo.SelStart := 0;
end;

procedure THistoryForm.RestoreClick(Sender: TObject);
var
  VersionIndex: Integer;
begin
  VersionIndex := SelectedIndex;
  if (VersionIndex <= 0) or not FPageVisible then
    Exit;
  if QuestionDlg(Caption, Format(SConfirmRevert,
    [FTitle, FormatCommitTime(FVersions[VersionIndex])]), mtConfirmation,
    [mrOK, SRestoreButton, mrCancel, SCancelButton], 0) <> mrOK then
    Exit;
  try
    if not FSession.Repo.RevertPage(FPageId, FVersions[VersionIndex].Hash) then
    begin
      MessageDlg(SSameText, mtInformation, [mbOK], 0);
      Exit;
    end;
  except
    on E: Exception do
    begin
      MessageDlg(E.Message, mtError, [mbOK], 0);
      Exit;
    end;
  end;
  FRestored := True;
  ModalResult := mrOK;
end;

procedure THistoryForm.CopyClick(Sender: TObject);
begin
  // Only on request: the clipboard is outside the notebook's protection.
  Clipboard.AsText := FTextMemo.Text;
end;

{ Only once the window is on screen: before that the list view has no
  handle and its Selected item can be nil. }
procedure THistoryForm.SelectVersion(const ACommit: TBytes);
var
  I: Integer;
  Item: TListItem;
begin
  if Length(ACommit) = 0 then
    Exit;
  for I := 0 to High(FVersions) do
    if BytesEqual(FVersions[I].Hash, ACommit) then
    begin
      Item := FList.Items[I];
      FList.Selected := Item;
      Item.MakeVisible(False);
      Break;
    end;
  ShowSelected;
end;

procedure THistoryForm.FormShowHandler(Sender: TObject);
begin
  if (Length(FInitialCommit) > 0) or (FSelLength > 0) then
    Application.QueueAsyncCall(@SelectLater, 0);
end;

procedure THistoryForm.SelectLater(Data: PtrInt);
begin
  SelectVersion(FInitialCommit);
  FRightTabs.TabIndex := 0;
  TabChange(nil);
  if FSelLength > 0 then
  begin
    SelectInMemo(FTextMemo, FSelStart, FSelLength);
    if FTextMemo.CanFocus then
      FTextMemo.SetFocus;
  end;
end;

procedure ShowPageHistory(Session: TSession; const PageId, ATitle: string;
  ATextFont: TFont; AWordWrap: Boolean; out Restored: Boolean);
begin
  ShowPageHistoryAt(Session, PageId, ATitle, ATextFont, AWordWrap, nil, 0, 0, Restored);
end;

procedure ShowPageHistoryAt(Session: TSession; const PageId, ATitle: string;
  ATextFont: TFont; AWordWrap: Boolean; const ACommit: TBytes;
  ASelStart, ASelLength: Integer; out Restored: Boolean);
var
  Form: THistoryForm;
begin
  Restored := False;
  Form := THistoryForm.CreateFor(Session, PageId, ATitle, ATextFont, AWordWrap);
  try
    Form.FInitialCommit := ACommit;
    Form.FSelStart := ASelStart;
    Form.FSelLength := ASelLength;
    Form.OnShow := @Form.FormShowHandler;
    Form.ShowModal;
    Restored := Form.FRestored;
  finally
    Application.RemoveAsyncCalls(Form);
    Form.Free;
  end;
end;

end.
