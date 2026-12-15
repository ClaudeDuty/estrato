unit uReplacePreviewForm;

{ Preview of Replace in Notebook (RF34, phase 5.6b, decisions CJ-CN): the
  pages the replacement changes, each with a check box and its number of
  matches, and the diff of the selected page. A page with an uncommitted
  draft is listed but cannot be checked (decision CK). Replace in N Pages
  asks first and writes one commit; undoing it is restoring the notebook
  in the Notebook History (decision CN). Built in code (decision AF). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, StdCtrls, ExtCtrls, ComCtrls,
  Dialogs, uSession, uNotebookReplace;

{ Shows the preview of Plan (the check boxes change Plan's Chosen flags).
  Replaced is the number of pages changed; False when nothing was written
  (cancelled, or refused: the message was shown). }
function ShowReplacePreview(Session: TSession; var Plan: TReplacePlan;
  ATextFont: TFont; out Replaced: Integer): Boolean;

implementation

uses
  uNotebook, uRepo, uDiff, uDiffView;

resourcestring
  SPreviewCaption = 'Replace in Notebook';
  SSummary = 'Replace "%s" with "%s": %d matches in %d pages.';
  SSummaryOnePage = 'Replace "%s" with "%s": %d matches in 1 page.';
  SColPage = 'Page';
  SColMatches = 'Matches';
  SColNote = 'Note';
  SHasDraft = 'Has an uncommitted draft';
  SDraftHint = 'Pages with an uncommitted draft are not changed. Commit or discard ' +
    'the draft, then preview again.';
  SReplacePagesButton = 'Replace in %d Pages';
  SReplaceOnePageButton = 'Replace in 1 Page';
  SCheckAllButton = 'Check All';
  SUncheckAllButton = 'Uncheck All';
  SCancelButton = 'Cancel';
  SReplaceButton = 'Replace';
  SDiffOfPage = 'Changes in "%s":';
  SConfirmReplace = 'Replace "%s" with "%s" in %d pages?' + LineEnding + LineEnding +
    'This makes one new version of the notebook. To undo it, restore the notebook ' +
    'to the version before it in the Notebook History.';
  SConfirmReplaceOne = 'Replace "%s" with "%s" in 1 page?' + LineEnding + LineEnding +
    'This makes one new version of the notebook. To undo it, restore the notebook ' +
    'to the version before it in the Notebook History.';
  SPathSeparator = ' / ';

const
  ShownTermLength = 60;

type
  TReplacePreviewForm = class(TForm)
  private
    FSession: TSession;
    FPlan: TReplacePlan;
    FList: TListView;
    FDiffView: TDiffView;
    FReplaceButton: TButton;
    FReplaced: Integer;
    FFilling: Boolean;
    procedure FillList;
    function PagePath(Tree: TNotebookTree; const PageId: string): string;
    procedure ListItemChecked(Sender: TObject; Item: TListItem);
    procedure ListSelectItem(Sender: TObject; Item: TListItem; Selected: Boolean);
    procedure CheckAllClick(Sender: TObject);
    procedure UncheckAllClick(Sender: TObject);
    procedure ReplaceClick(Sender: TObject);
    procedure UpdateButton;
    procedure ShowDiff(Index: Integer);
  public
    constructor CreateFor(ASession: TSession; const APlan: TReplacePlan; ATextFont: TFont);
  end;

{ A term on one line, cut for the window. }
function ShownTerm(const Term: UnicodeString): string;
var
  S: UnicodeString;
  I: Integer;
begin
  S := Term;
  for I := 1 to Length(S) do
    if (S[I] = #13) or (S[I] = #10) or (S[I] = #9) then
      S[I] := ' ';
  if Length(S) > ShownTermLength then
    S := Copy(S, 1, ShownTermLength - 1) + UnicodeString(#$2026);
  Result := UTF8Encode(S);
end;

function ShowReplacePreview(Session: TSession; var Plan: TReplacePlan;
  ATextFont: TFont; out Replaced: Integer): Boolean;
var
  Form: TReplacePreviewForm;
begin
  Replaced := 0;
  Form := TReplacePreviewForm.CreateFor(Session, Plan, ATextFont);
  try
    Result := Form.ShowModal = mrOK;
    Plan := Form.FPlan;
    if Result then
      Replaced := Form.FReplaced;
  finally
    Form.Free;
  end;
end;

{ TReplacePreviewForm }

constructor TReplacePreviewForm.CreateFor(ASession: TSession; const APlan: TReplacePlan;
  ATextFont: TFont);
var
  Buttons: TPanel;
  Summary, DraftHint: TLabel;
  Splitter: TSplitter;
  CancelButton: TButton;
  Pages, I: Integer;
  HasDrafts: Boolean;

  function AddButton(const ACaption: string; AOnClick: TNotifyEvent): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := Buttons;
    Result.AutoSize := True;
    Result.Caption := ACaption;
    Result.OnClick := AOnClick;
  end;

  function AddColumn(const ACaption: string; AWidth: Integer): TListColumn;
  begin
    Result := FList.Columns.Add;
    Result.Caption := ACaption;
    Result.Width := AWidth;
  end;

begin
  inherited CreateNew(nil);
  FSession := ASession;
  FPlan := APlan;
  Caption := SPreviewCaption;
  BorderStyle := bsSizeable;
  BorderIcons := [biSystemMenu, biMaximize];
  Position := poMainFormCenter;
  Width := 760;
  Height := 560;
  BorderWidth := 8;

  Pages := Length(FPlan.Candidates);
  HasDrafts := False;
  for I := 0 to High(FPlan.Candidates) do
    if FPlan.Candidates[I].HasDraft then
      HasDrafts := True;

  Summary := TLabel.Create(Self);
  Summary.Parent := Self;
  Summary.Align := alTop;
  Summary.WordWrap := True;
  Summary.BorderSpacing.Bottom := 6;
  if Pages = 1 then
    Summary.Caption := Format(SSummaryOnePage, [ShownTerm(FPlan.FindTerm),
      ShownTerm(FPlan.WithTerm), PlanMatches(FPlan, False)])
  else
    Summary.Caption := Format(SSummary, [ShownTerm(FPlan.FindTerm),
      ShownTerm(FPlan.WithTerm), PlanMatches(FPlan, False), Pages]);

  Buttons := TPanel.Create(Self);
  Buttons.Parent := Self;
  Buttons.Align := alBottom;
  Buttons.BevelOuter := bvNone;
  Buttons.AutoSize := True;
  Buttons.BorderSpacing.Top := 8;
  Buttons.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Buttons.ChildSizing.ControlsPerLine := 4;
  Buttons.ChildSizing.HorizontalSpacing := 6;
  FReplaceButton := AddButton(Format(SReplacePagesButton, [Pages]), @ReplaceClick);
  FReplaceButton.Default := True;
  AddButton(SCheckAllButton, @CheckAllClick);
  AddButton(SUncheckAllButton, @UncheckAllClick);
  CancelButton := AddButton(SCancelButton, nil);
  CancelButton.Cancel := True;
  CancelButton.ModalResult := mrCancel;

  if HasDrafts then
  begin
    DraftHint := TLabel.Create(Self);
    DraftHint.Parent := Self;
    DraftHint.Align := alTop;
    DraftHint.Top := 50;  // under the summary, above the list
    DraftHint.WordWrap := True;
    DraftHint.BorderSpacing.Bottom := 6;
    DraftHint.Caption := SDraftHint;
  end;

  FList := TListView.Create(Self);
  FList.Parent := Self;
  FList.Align := alTop;
  FList.Top := 200;
  FList.Height := 200;
  FList.ViewStyle := vsReport;
  FList.ReadOnly := True;
  FList.RowSelect := True;
  FList.Checkboxes := True;
  FList.HideSelection := False;
  AddColumn(SColPage, 380);
  AddColumn(SColMatches, 80).Alignment := taRightJustify;
  AddColumn(SColNote, 200);
  FList.OnItemChecked := @ListItemChecked;
  FList.OnSelectItem := @ListSelectItem;

  Splitter := TSplitter.Create(Self);
  Splitter.Parent := Self;
  Splitter.Align := alTop;
  Splitter.Top := 400;

  FDiffView := TDiffView.Create(Self);
  FDiffView.Parent := Self;
  FDiffView.Align := alClient;
  FDiffView.UseFont(ATextFont);

  FillList;
  UpdateButton;
  ActiveControl := FList;
  if FList.Items.Count > 0 then
    FList.Items[0].Selected := True;
end;

function TReplacePreviewForm.PagePath(Tree: TNotebookTree; const PageId: string): string;
var
  Page: TPageEntry;
  Id: string;
  Steps: Integer;
begin
  Result := '';
  Id := PageId;
  Steps := 0;
  while (Id <> '') and (Steps <= Tree.Count) and Tree.Find(Id, Page) do
  begin
    if Result = '' then
      Result := FSession.Repo.GetTitle(Page)
    else
      Result := FSession.Repo.GetTitle(Page) + SPathSeparator + Result;
    Id := Page.ParentId;
    Inc(Steps);
  end;
end;

procedure TReplacePreviewForm.FillList;
var
  Tree: TNotebookTree;
  Item: TListItem;
  I: Integer;
  Path: string;
begin
  FFilling := True;
  Tree := nil;
  FList.Items.BeginUpdate;
  try
    try
      Tree := FSession.Repo.LoadTree;
    except
      Tree := nil;  // titles alone, then
    end;
    for I := 0 to High(FPlan.Candidates) do
    begin
      Path := '';
      if Tree <> nil then
        try
          Path := PagePath(Tree, FPlan.Candidates[I].PageId);
        except
          Path := '';
        end;
      if Path = '' then
        Path := FPlan.Candidates[I].Title;
      Item := FList.Items.Add;
      Item.Caption := Path;
      Item.SubItems.Add(IntToStr(FPlan.Candidates[I].Matches));
      if FPlan.Candidates[I].HasDraft then
        Item.SubItems.Add(SHasDraft)
      else
        Item.SubItems.Add('');
      Item.Data := Pointer(PtrInt(I));
      Item.Checked := FPlan.Candidates[I].Chosen;
    end;
  finally
    FList.Items.EndUpdate;
    Tree.Free;
    FFilling := False;
  end;
end;

procedure TReplacePreviewForm.ListItemChecked(Sender: TObject; Item: TListItem);
var
  Index: Integer;
begin
  if FFilling or (Item = nil) then
    Exit;
  Index := PtrInt(Item.Data);
  // Decision CK: a page with a draft stays unchecked.
  if FPlan.Candidates[Index].HasDraft and Item.Checked then
  begin
    FFilling := True;
    try
      Item.Checked := False;
    finally
      FFilling := False;
    end;
  end;
  FPlan.Candidates[Index].Chosen := Item.Checked;
  UpdateButton;
end;

procedure TReplacePreviewForm.CheckAllClick(Sender: TObject);
var
  I: Integer;
begin
  for I := 0 to FList.Items.Count - 1 do
    FList.Items[I].Checked := not FPlan.Candidates[PtrInt(FList.Items[I].Data)].HasDraft;
  // OnItemChecked may not fire for every change: sync the plan here too.
  for I := 0 to FList.Items.Count - 1 do
    FPlan.Candidates[PtrInt(FList.Items[I].Data)].Chosen := FList.Items[I].Checked;
  UpdateButton;
end;

procedure TReplacePreviewForm.UncheckAllClick(Sender: TObject);
var
  I: Integer;
begin
  for I := 0 to FList.Items.Count - 1 do
    FList.Items[I].Checked := False;
  for I := 0 to High(FPlan.Candidates) do
    FPlan.Candidates[I].Chosen := False;
  UpdateButton;
end;

procedure TReplacePreviewForm.UpdateButton;
var
  Chosen: Integer;
begin
  Chosen := PlanChosenPages(FPlan);
  if Chosen = 1 then
    FReplaceButton.Caption := SReplaceOnePageButton
  else
    FReplaceButton.Caption := Format(SReplacePagesButton, [Chosen]);
  FReplaceButton.Enabled := Chosen > 0;
end;

procedure TReplacePreviewForm.ListSelectItem(Sender: TObject; Item: TListItem;
  Selected: Boolean);
begin
  if Selected and (Item <> nil) then
    ShowDiff(PtrInt(Item.Data));
end;

procedure TReplacePreviewForm.ShowDiff(Index: Integer);
begin
  FDiffView.ClearAll;
  FDiffView.AddHeader(Format(SDiffOfPage, [FPlan.Candidates[Index].Title]));
  FDiffView.AddDiff(DiffText(FPlan.Candidates[Index].OldText,
    FPlan.Candidates[Index].NewText));
  FDiffView.Finish;
end;

procedure TReplacePreviewForm.ReplaceClick(Sender: TObject);
var
  Chosen, I, Index: Integer;
  Question: string;
begin
  // The check boxes are the truth (OnItemChecked may lag behind a click).
  for I := 0 to FList.Items.Count - 1 do
  begin
    Index := PtrInt(FList.Items[I].Data);
    FPlan.Candidates[Index].Chosen := FList.Items[I].Checked and
      not FPlan.Candidates[Index].HasDraft;
  end;
  Chosen := PlanChosenPages(FPlan);
  if Chosen = 0 then
    Exit;
  if Chosen = 1 then
    Question := Format(SConfirmReplaceOne, [ShownTerm(FPlan.FindTerm),
      ShownTerm(FPlan.WithTerm)])
  else
    Question := Format(SConfirmReplace, [ShownTerm(FPlan.FindTerm),
      ShownTerm(FPlan.WithTerm), Chosen]);
  if QuestionDlg(Caption, Question, mtConfirmation,
    [mrOK, SReplaceButton, mrCancel, SCancelButton], 0) <> mrOK then
    Exit;
  if FSession.IsLocked then
    Exit;  // locked while the question was open
  try
    FReplaced := ApplyReplace(FSession.Repo, FSession.Drafts, FPlan);
  except
    on E: Exception do
    begin
      // A stale plan or a page with a draft: preview again from the window.
      MessageDlg(Caption, E.Message, mtError, [mbOK], 0);
      ModalResult := mrCancel;
      Exit;
    end;
  end;
  if FReplaced > 0 then
    ModalResult := mrOK
  else
    ModalResult := mrCancel;
end;

end.
