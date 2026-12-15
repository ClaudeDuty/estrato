unit uNotebookHistoryForm;

{ Notebook history (phase 5.4; decisions BX,
  BY): every commit, newest first, with a colored dot per kind, filtered by
  kind and by text. On the right:
  - Diff: the text each page had before and after the commit (or, after
    Compare with Current, every page as it was then against now);
  - Content: the commit's page as it was;
  - Tree: the whole notebook at that commit (the "time machine"); a page
    chosen there shows its text at that moment.
  Restore Notebook to This Version brings the whole notebook back as a new
  commit (pages created later go to the Trash); a single page's versions
  are restored from its own history. Built in code (decision AF). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, StdCtrls, ExtCtrls, ComCtrls,
  Dialogs, uSession;

{ Restored is True when the notebook was brought back to a version. }
procedure ShowNotebookHistory(Session: TSession; ATextFont: TFont; AWordWrap: Boolean;
  out Restored: Boolean);

implementation

uses
  Clipbrd, uNotebook, uRepo, uObjects, uCommitText, uBytes, uDiff, uDiffView, uSearch,
  uFormUtils;

resourcestring
  SCaption = 'Notebook History';
  SKindLabel = 'Kind:';
  STextLabel = 'Text:';
  SAllKinds = 'All Kinds';
  SKindCreate = 'Create';
  SKindEdit = 'Edit';
  SKindRename = 'Rename';
  SKindMove = 'Move';
  SKindReorder = 'Reorder';
  SKindDelete = 'Move to Trash';
  SKindRestore = 'Restore from Trash';
  SKindRevert = 'Restore Version';
  SKindReplace = 'Replace';
  SKindRestoreNotebook = 'Restore Notebook';
  SColNumber = '#';
  SColDate = 'Date';
  SColDescription = 'Description';
  SDiffTab = 'Diff';
  SContentTab = 'Content';
  STreeTab = 'Tree';
  SRestoreNotebookButton = 'Restore Notebook to This Version';
  SCompareButton = 'Compare with Current';
  SCopyTextButton = 'Copy Text';
  SCloseButton = 'Close';
  SNoTextChange = 'This change did not alter any text.';
  STextUnavailable = 'This text cannot be read.';
  SDiffToCurrent = 'From version #%d to the current notebook:';
  SNoDifferences = 'No differences.';
  SInTrash = '%s (in the Trash)';
  SConfirmRestore = 'Restore the whole notebook to version #%d (%s)?' + LineEnding +
    LineEnding + 'Pages with another text: %d' + LineEnding +
    'Pages coming back from the Trash: %d' + LineEnding +
    'Pages going to the Trash: %d' + LineEnding +
    'Pages renamed or moved: %d' + LineEnding + LineEnding +
    'Nothing is deleted: the notebook as it is now stays in the history.';
  SRestoreButton = 'Restore Notebook';
  SCancelButton = 'Cancel';
  SAlreadyThere = 'The notebook is already as it was in this version.';
  SUnknownTitle = '(title missing)';

const
  // Dot colors per kind (BGR), decision BX.
  KindColors: array[TCommitKind] of TColor = (
    TColor($00A000),   // create: green
    TColor($DC6400),   // edit: blue
    TColor($909090),   // rename: gray
    TColor($909090),   // move
    TColor($909090),   // reorder
    TColor($0000DC),   // delete: red
    TColor($008CF0),   // restore: orange
    TColor($008CF0),   // revert
    TColor($C83C8C),   // replace: purple
    TColor($008CF0));  // restore notebook: orange

type
  TNotebookHistoryForm = class(TForm)
  private
    FSession: TSession;
    FAll: TCommitInfoArray;         // newest first
    FDescriptions: TStringArray;    // parallel to FAll
    FKindCombo: TComboBox;
    FTextFilter: TEdit;
    FList: TListView;               // item.Data = index into FAll
    FDots: TImageList;
    FRightTabs: TTabControl;
    FDiffView: TDiffView;
    FContentMemo: TMemo;
    FTreePanel: TPanel;
    FTimeTree: TTreeView;
    FTreeIds: TStringList;          // node.Data = index into this list
    FTreeMemo: TMemo;
    FTreeCommit: TBytes;
    FRestoreButton, FCompareButton, FCopyButton: TButton;
    FCompareCurrent: Boolean;
    FRestored: Boolean;
    procedure BuildDots;
    procedure LoadCommits;
    procedure FillList;
    function SelectedIndex: Integer;
    function TitleIn(Tree: TNotebookTree; const PageId: string): string;
    function TextIn(Tree: TNotebookTree; const PageId: string; out AText: string): Boolean;
    procedure ShowCommit;
    procedure ShowCommitDiff(const Info: TCommitInfo; ParentTree, Tree: TNotebookTree);
    procedure ShowTree(Tree: TNotebookTree);
    procedure FilterChange(Sender: TObject);
    procedure ListSelectItem(Sender: TObject; Item: TListItem; Selected: Boolean);
    procedure TabChange(Sender: TObject);
    procedure TimeTreeChange(Sender: TObject; Node: TTreeNode);
    procedure RestoreClick(Sender: TObject);
    procedure CompareClick(Sender: TObject);
    procedure CopyClick(Sender: TObject);
  public
    constructor CreateFor(ASession: TSession; ATextFont: TFont; AWordWrap: Boolean);
    destructor Destroy; override;
  end;

function KindCaption(Kind: TCommitKind): string;
begin
  case Kind of
    ckCreate: Result := SKindCreate;
    ckEdit: Result := SKindEdit;
    ckRename: Result := SKindRename;
    ckMove: Result := SKindMove;
    ckReorder: Result := SKindReorder;
    ckDelete: Result := SKindDelete;
    ckRestore: Result := SKindRestore;
    ckRevert: Result := SKindRevert;
    ckReplace: Result := SKindReplace;
  else
    Result := SKindRestoreNotebook;
  end;
end;

constructor TNotebookHistoryForm.CreateFor(ASession: TSession; ATextFont: TFont;
  AWordWrap: Boolean);
var
  FilterRow, ButtonRow: TPanel;
  KindLabel, TextLabel: TLabel;
  Splitter, TreeSplitter: TSplitter;
  CloseButton: TButton;
  K: TCommitKind;

  function AddButton(const ACaption: string; AOnClick: TNotifyEvent): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := ButtonRow;
    Result.AutoSize := True;
    Result.Caption := ACaption;
    Result.OnClick := AOnClick;
  end;

  function AddMemo(AParent: TWinControl): TMemo;
  begin
    Result := TWordBreakMemo.Create(Self);
    Result.Parent := AParent;
    Result.Align := alClient;
    Result.ReadOnly := True;
    Result.Font.Assign(ATextFont);
    Result.WordWrap := AWordWrap;
    if AWordWrap then
      Result.ScrollBars := ssAutoVertical
    else
      Result.ScrollBars := ssAutoBoth;
  end;

begin
  inherited CreateNew(nil);
  FSession := ASession;
  FTreeIds := TStringList.Create;
  Caption := SCaption;
  BorderStyle := bsSizeable;
  BorderIcons := [biSystemMenu, biMaximize];
  Position := poMainFormCenter;
  Width := 960;
  Height := 600;
  BorderWidth := 8;

  // Filters.
  FilterRow := TPanel.Create(Self);
  FilterRow.Parent := Self;
  FilterRow.Align := alTop;
  FilterRow.BevelOuter := bvNone;
  FilterRow.AutoSize := True;
  FilterRow.BorderSpacing.Bottom := 6;
  FilterRow.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  FilterRow.ChildSizing.ControlsPerLine := 4;
  FilterRow.ChildSizing.HorizontalSpacing := 6;
  KindLabel := TLabel.Create(Self);
  KindLabel.Parent := FilterRow;
  KindLabel.Caption := SKindLabel;
  KindLabel.Layout := tlCenter;
  FKindCombo := TComboBox.Create(Self);
  FKindCombo.Parent := FilterRow;
  FKindCombo.Style := csDropDownList;
  // ChildSizing uses the preferred size, not Width: a minimum width instead.
  FKindCombo.Constraints.MinWidth := 200;
  FKindCombo.Items.Add(SAllKinds);
  for K := Low(TCommitKind) to High(TCommitKind) do
    FKindCombo.Items.Add(KindCaption(K));
  FKindCombo.ItemIndex := 0;
  FKindCombo.OnChange := @FilterChange;
  TextLabel := TLabel.Create(Self);
  TextLabel.Parent := FilterRow;
  TextLabel.Caption := STextLabel;
  TextLabel.Layout := tlCenter;
  TextLabel.BorderSpacing.Left := 12;
  FTextFilter := TEdit.Create(Self);
  FTextFilter.Parent := FilterRow;
  FTextFilter.Constraints.MinWidth := 240;
  FTextFilter.OnChange := @FilterChange;

  // Buttons.
  ButtonRow := TPanel.Create(Self);
  ButtonRow.Parent := Self;
  ButtonRow.Align := alBottom;
  ButtonRow.BevelOuter := bvNone;
  ButtonRow.AutoSize := True;
  ButtonRow.BorderSpacing.Top := 8;
  ButtonRow.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  ButtonRow.ChildSizing.ControlsPerLine := 4;
  ButtonRow.ChildSizing.HorizontalSpacing := 6;
  FRestoreButton := AddButton(SRestoreNotebookButton, @RestoreClick);
  FCompareButton := AddButton(SCompareButton, @CompareClick);
  FCopyButton := AddButton(SCopyTextButton, @CopyClick);
  CloseButton := AddButton(SCloseButton, nil);
  CloseButton.Cancel := True;
  CloseButton.ModalResult := mrCancel;

  // The list of commits.
  BuildDots;
  FList := TListView.Create(Self);
  FList.Parent := Self;
  FList.Align := alLeft;
  FList.Width := 470;
  FList.ViewStyle := vsReport;
  FList.ReadOnly := True;
  FList.RowSelect := True;
  FList.HideSelection := False;
  FList.MultiSelect := False;
  FList.SmallImages := FDots;
  with FList.Columns.Add do
  begin
    Caption := SColNumber;
    Width := 70;
  end;
  with FList.Columns.Add do
  begin
    Caption := SColDate;
    Width := 130;
  end;
  with FList.Columns.Add do
  begin
    Caption := SColDescription;
    Width := 250;
  end;
  FList.OnSelectItem := @ListSelectItem;

  Splitter := TSplitter.Create(Self);
  Splitter.Parent := Self;
  Splitter.Align := alLeft;
  Splitter.Left := FList.Width + 1;

  // Diff / Content / Tree.
  FRightTabs := TTabControl.Create(Self);
  FRightTabs.Parent := Self;
  FRightTabs.Align := alClient;
  FRightTabs.Tabs.Add(SDiffTab);
  FRightTabs.Tabs.Add(SContentTab);
  FRightTabs.Tabs.Add(STreeTab);
  FRightTabs.OnChange := @TabChange;

  FDiffView := TDiffView.Create(Self);
  FDiffView.Parent := FRightTabs;
  FDiffView.Align := alClient;
  FDiffView.UseFont(ATextFont);

  FContentMemo := AddMemo(FRightTabs);
  FContentMemo.Visible := False;

  FTreePanel := TPanel.Create(Self);
  FTreePanel.Parent := FRightTabs;
  FTreePanel.Align := alClient;
  FTreePanel.BevelOuter := bvNone;
  FTreePanel.Visible := False;
  FTimeTree := TTreeView.Create(Self);
  FTimeTree.Parent := FTreePanel;
  FTimeTree.Align := alTop;
  FTimeTree.Height := 200;
  FTimeTree.ReadOnly := True;
  FTimeTree.HideSelection := False;
  FTimeTree.OnChange := @TimeTreeChange;
  TreeSplitter := TSplitter.Create(Self);
  TreeSplitter.Parent := FTreePanel;
  TreeSplitter.Align := alTop;
  TreeSplitter.Top := FTimeTree.Height + 1;
  FTreeMemo := AddMemo(FTreePanel);

  LoadCommits;
  FillList;
  ActiveControl := FList;
end;

destructor TNotebookHistoryForm.Destroy;
begin
  FTreeIds.Free;
  inherited Destroy;
end;

procedure TNotebookHistoryForm.BuildDots;
const
  DotSize = 12;
var
  K: TCommitKind;
  Bmp: TBitmap;
begin
  FDots := TImageList.Create(Self);
  FDots.Width := DotSize;
  FDots.Height := DotSize;
  for K := Low(TCommitKind) to High(TCommitKind) do
  begin
    Bmp := TBitmap.Create;
    try
      Bmp.SetSize(DotSize, DotSize);
      Bmp.Canvas.Brush.Color := clFuchsia;
      Bmp.Canvas.FillRect(0, 0, DotSize, DotSize);
      Bmp.Canvas.Brush.Color := KindColors[K];
      Bmp.Canvas.Pen.Color := KindColors[K];
      Bmp.Canvas.Ellipse(1, 1, DotSize - 1, DotSize - 1);
      FDots.AddMasked(Bmp, clFuchsia);
    finally
      Bmp.Free;
    end;
  end;
end;

procedure TNotebookHistoryForm.LoadCommits;
var
  I: Integer;
  Description: string;
begin
  FAll := FSession.Repo.Log(DefaultLogFilter);
  FDescriptions := nil;
  SetLength(FDescriptions, Length(FAll));
  for I := 0 to High(FAll) do
  begin
    // The user's message, or the automatic description (RF65).
    Description := FSession.Repo.GetMessage(FAll[I]);
    if Description = '' then
      Description := DescribeCommit(FSession.Repo, FAll[I]);
    FDescriptions[I] := Description;
  end;
end;

procedure TNotebookHistoryForm.FillList;
var
  I: Integer;
  Item: TListItem;
  Wanted: UnicodeString;
begin
  Wanted := UTF8Decode(Trim(FTextFilter.Text));
  FList.Items.BeginUpdate;
  try
    FList.Items.Clear;
    for I := 0 to High(FAll) do
    begin
      if (FKindCombo.ItemIndex > 0) and
        (Ord(FAll[I].Kind) <> FKindCombo.ItemIndex - 1) then
        Continue;
      if (Wanted <> '') and not ContainsLoosely(UTF8Decode(FDescriptions[I]), Wanted) then
        Continue;
      Item := FList.Items.Add;
      Item.Caption := IntToStr(FAll[I].Seq);
      Item.ImageIndex := Ord(FAll[I].Kind);
      Item.SubItems.Add(FormatCommitTime(FAll[I]));
      Item.SubItems.Add(FDescriptions[I]);
      Item.Data := Pointer(PtrInt(I));
    end;
  finally
    FList.Items.EndUpdate;
  end;
  if FList.Items.Count > 0 then
    FList.Selected := FList.Items[0]
  else
  begin
    FDiffView.ClearAll;
    FContentMemo.Clear;
    FTimeTree.Items.Clear;
    FTreeMemo.Clear;
    FRestoreButton.Enabled := False;
    FCompareButton.Enabled := False;
    FCopyButton.Enabled := False;
  end;
end;

function TNotebookHistoryForm.SelectedIndex: Integer;
begin
  if FList.Selected = nil then
    Result := -1
  else
    Result := PtrInt(FList.Selected.Data);
end;

function TNotebookHistoryForm.TitleIn(Tree: TNotebookTree; const PageId: string): string;
var
  Page: TPageEntry;
begin
  Result := SUnknownTitle;
  if not Tree.Find(PageId, Page) then
    Exit;
  try
    Result := FSession.Repo.GetTitle(Page);
  except
    on EObjectMissing do
      Result := SUnknownTitle;
  end;
end;

function TNotebookHistoryForm.TextIn(Tree: TNotebookTree; const PageId: string;
  out AText: string): Boolean;
var
  Page: TPageEntry;
begin
  AText := '';
  Result := False;
  if not Tree.Find(PageId, Page) then
    Exit;
  try
    AText := FSession.Repo.GetText(Page);
    Result := True;
  except
    on EObjectMissing do
      Result := False;
  end;
end;

procedure TNotebookHistoryForm.FilterChange(Sender: TObject);
begin
  FillList;
end;

procedure TNotebookHistoryForm.ListSelectItem(Sender: TObject; Item: TListItem;
  Selected: Boolean);
begin
  if Selected then
  begin
    FCompareCurrent := False;
    ShowCommit;
  end;
end;

procedure TNotebookHistoryForm.TabChange(Sender: TObject);
begin
  FDiffView.Visible := FRightTabs.TabIndex = 0;
  FContentMemo.Visible := FRightTabs.TabIndex = 1;
  FTreePanel.Visible := FRightTabs.TabIndex = 2;
end;

{ Every page whose text differs between the commit and its parent. }
procedure TNotebookHistoryForm.ShowCommitDiff(const Info: TCommitInfo;
  ParentTree, Tree: TNotebookTree);
var
  I, Shown: Integer;
  Page, Before: TPageEntry;
  OldText, NewText: string;
  OldOk, NewOk: Boolean;
begin
  Shown := 0;
  for I := 0 to Tree.Count - 1 do
  begin
    Page := Tree[I];
    if ParentTree.Find(Page.Id, Before) and BytesEqual(Before.ContentId, Page.ContentId) then
      Continue;
    Inc(Shown);
    FDiffView.AddHeader(TitleIn(Tree, Page.Id));
    if ParentTree.Find(Page.Id, Before) then
      OldOk := TextIn(ParentTree, Page.Id, OldText)
    else
    begin
      OldText := '';  // a new page: everything was added
      OldOk := True;
    end;
    NewOk := TextIn(Tree, Page.Id, NewText);
    if OldOk and NewOk then
      FDiffView.AddDiff(DiffText(OldText, NewText))
    else
      FDiffView.AddNote(STextUnavailable);
  end;
  if Shown = 0 then
    FDiffView.AddNote(SNoTextChange);
end;

procedure TNotebookHistoryForm.ShowTree(Tree: TNotebookTree);

  procedure AddLevel(const ParentId: string; ParentNode: TTreeNode);
  var
    Kids: TPageIndexArray;
    I: Integer;
    Node: TTreeNode;
    NodeText: string;
  begin
    Kids := Tree.Children(ParentId, True);
    for I := 0 to High(Kids) do
    begin
      NodeText := TitleIn(Tree, Tree[Kids[I]].Id);
      if not TRepository.IsVisible(Tree, Tree[Kids[I]].Id) then
        NodeText := Format(SInTrash, [NodeText]);
      FTreeIds.Add(Tree[Kids[I]].Id);
      Node := FTimeTree.Items.AddChildObject(ParentNode, NodeText,
        Pointer(PtrInt(FTreeIds.Count - 1)));
      AddLevel(Tree[Kids[I]].Id, Node);
    end;
  end;

begin
  FTimeTree.Items.BeginUpdate;
  try
    FTimeTree.Items.Clear;
    FTreeIds.Clear;
    AddLevel('', nil);
    FTimeTree.FullExpand;
  finally
    FTimeTree.Items.EndUpdate;
  end;
  FTreeMemo.Clear;
end;

procedure TNotebookHistoryForm.ShowCommit;
var
  Index, I, Added, Removed, Shown: Integer;
  Info: TCommitInfo;
  ParentTree, Tree, Head: TNotebookTree;
  PageText, HeadText: string;
  Page, CurrentPage: TPageEntry;
  Diff: TDiffLines;
  OldOk, NewOk: Boolean;
begin
  FDiffView.ClearAll;
  FContentMemo.Clear;
  Index := SelectedIndex;
  FRestoreButton.Enabled := False;
  FCompareButton.Enabled := False;
  FCopyButton.Enabled := False;
  if Index < 0 then
    Exit;
  Info := FAll[Index];
  FTreeCommit := Info.Hash;
  Tree := FSession.Repo.LoadTreeAt(Info.Hash);
  Head := FSession.Repo.LoadTree;
  if Length(Info.ParentHash) > 0 then
    ParentTree := FSession.Repo.LoadTreeAt(Info.ParentHash)
  else
    ParentTree := TNotebookTree.Create;
  try
    // Content: the commit's page as it was.
    if (Info.PageId <> '') and TextIn(Tree, Info.PageId, PageText) then
    begin
      FContentMemo.Text := PageText;
      FCopyButton.Enabled := True;
    end
    else if Info.PageId <> '' then
      FContentMemo.Text := STextUnavailable;

    if FCompareCurrent then
    begin
      // Every page whose text differs between then and now.
      FDiffView.AddHeader(Format(SDiffToCurrent, [Info.Seq]));
      Shown := 0;
      for I := 0 to Head.Count - 1 do
      begin
        CurrentPage := Head[I];
        if Tree.Find(CurrentPage.Id, Page) and BytesEqual(Page.ContentId, CurrentPage.ContentId) then
          Continue;
        Inc(Shown);
        FDiffView.AddHeader(TitleIn(Head, CurrentPage.Id));
        if Tree.Find(CurrentPage.Id, Page) then
          OldOk := TextIn(Tree, CurrentPage.Id, PageText)
        else
        begin
          PageText := '';  // created since
          OldOk := True;
        end;
        NewOk := TextIn(Head, CurrentPage.Id, HeadText);
        if OldOk and NewOk then
        begin
          Diff := DiffText(PageText, HeadText);
          DiffStats(Diff, Added, Removed);
          FDiffView.AddDiff(Diff);
        end
        else
          FDiffView.AddNote(STextUnavailable);
      end;
      if Shown = 0 then
        FDiffView.AddNote(SNoDifferences);
    end
    else
      ShowCommitDiff(Info, ParentTree, Tree);
    FDiffView.Finish;

    // Tree: the notebook at that moment.
    ShowTree(Tree);

    // Any older commit can be brought back; the newest is the present.
    FRestoreButton.Enabled := Index > 0;
    FCompareButton.Enabled := Index > 0;
  finally
    ParentTree.Free;
    Head.Free;
    Tree.Free;
  end;
end;

procedure TNotebookHistoryForm.TimeTreeChange(Sender: TObject; Node: TTreeNode);
var
  Tree: TNotebookTree;
  PageText: string;
begin
  FTreeMemo.Clear;
  if (Node = nil) or (Length(FTreeCommit) = 0) then
    Exit;
  Tree := FSession.Repo.LoadTreeAt(FTreeCommit);
  try
    if TextIn(Tree, FTreeIds[PtrInt(Node.Data)], PageText) then
      FTreeMemo.Text := PageText
    else
      FTreeMemo.Text := STextUnavailable;
  finally
    Tree.Free;
  end;
end;

procedure TNotebookHistoryForm.CompareClick(Sender: TObject);
begin
  FCompareCurrent := True;
  FRightTabs.TabIndex := 0;
  TabChange(nil);
  ShowCommit;
end;

procedure TNotebookHistoryForm.RestoreClick(Sender: TObject);
var
  Index: Integer;
  Info: TCommitInfo;
  Plan: TRestorePlan;
begin
  Index := SelectedIndex;
  if Index <= 0 then
    Exit;
  Info := FAll[Index];
  try
    Plan := FSession.Repo.PlanRestoreNotebook(Info.Hash);
  except
    on E: Exception do
    begin
      MessageDlg(E.Message, mtError, [mbOK], 0);  // e.g. missing content
      Exit;
    end;
  end;
  if Plan.TextChanges + Plan.BackFromTrash + Plan.ToTrash + Plan.OtherChanges = 0 then
  begin
    MessageDlg(SAlreadyThere, mtInformation, [mbOK], 0);
    Exit;
  end;
  if QuestionDlg(Caption, Format(SConfirmRestore, [Info.Seq, FormatCommitTime(Info),
    Plan.TextChanges, Plan.BackFromTrash, Plan.ToTrash, Plan.OtherChanges]),
    mtConfirmation, [mrOK, SRestoreButton, mrCancel, SCancelButton], 0) <> mrOK then
    Exit;
  try
    if not FSession.Repo.RestoreNotebook(Info.Hash) then
    begin
      MessageDlg(SAlreadyThere, mtInformation, [mbOK], 0);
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

procedure TNotebookHistoryForm.CopyClick(Sender: TObject);
begin
  // Only on request: the clipboard is outside the notebook's protection.
  Clipboard.AsText := FContentMemo.Text;
end;

procedure ShowNotebookHistory(Session: TSession; ATextFont: TFont; AWordWrap: Boolean;
  out Restored: Boolean);
var
  Form: TNotebookHistoryForm;
begin
  Restored := False;
  Form := TNotebookHistoryForm.CreateFor(Session, ATextFont, AWordWrap);
  try
    Form.ShowModal;
    Restored := Form.FRestored;
  finally
    Form.Free;
  end;
end;

end.
