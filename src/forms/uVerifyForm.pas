unit uVerifyForm;

{ Integrity check report (RF53, phase 7.2, decisions X and CU): what was
  checked and, when there are problems, one sentence per problem. The
  report holds only kinds, version numbers and ids (decision X); the
  sentences are made here, in the current language. Built in code
  (decision AF). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, StdCtrls, ExtCtrls, ComCtrls,
  uSession, uVerify;

procedure ShowVerifyReport(Session: TSession; const Report: TVerifyReport);

implementation

uses
  uNotebook, uRepo;

resourcestring
  SVerifyCaption = 'Verify Integrity';
  SChecked = 'Checked: %d versions, %d objects, %d drafts, %d passwords.';
  SAllGood = 'No problems found. The notebook is intact.';
  SProblems = 'Problems found: %d.';
  SProblemsAdvice = 'Nothing was changed. Open the newest backup to see whether it is ' +
    'intact, and keep a copy of this file as it is.';
  SOrphans = 'Objects that no version uses: %d. This is not a problem.';
  SColProblem = 'Problem';
  SColDetail = 'Detail';
  SCloseButton = 'Close';
  SBrokenChain = 'The chain of versions is broken at version #%d.';
  SCorruptCommit = 'Version #%d is damaged.';
  SHeadMismatch = 'The newest version recorded is not the last one in the file.';
  SMissingObject = 'Content used by version #%d is missing from the file.';
  SCorruptObject = 'Content used by version #%d is damaged.';
  SCorruptTree = 'The page tree of version #%d is damaged.';
  SCorruptDraft = 'The draft of the page "%s" is damaged.';
  SCorruptDraftUnknown = 'The draft of a page is damaged.';
  SCorruptSlotLabel = 'The name of password #%d is damaged.';

type
  TVerifyForm = class(TForm)
  public
    constructor CreateFor(Session: TSession; const Report: TVerifyReport);
  end;

{ The title of a page now, or '' when it cannot be read. }
function PageTitleNow(Session: TSession; const PageId: string): string;
var
  Tree: TNotebookTree;
  Page: TPageEntry;
begin
  Result := '';
  try
    Tree := Session.Repo.LoadTree;
    try
      if Tree.Find(PageId, Page) then
        Result := Session.Repo.GetTitle(Page);
    finally
      Tree.Free;
    end;
  except
    Result := '';
  end;
end;

function IssueText(Session: TSession; const Issue: TVerifyIssue): string;
var
  PageTitle: string;
begin
  case Issue.Kind of
    viBrokenChain: Result := Format(SBrokenChain, [Issue.Seq]);
    viCorruptCommit: Result := Format(SCorruptCommit, [Issue.Seq]);
    viHeadMismatch: Result := SHeadMismatch;
    viMissingObject: Result := Format(SMissingObject, [Issue.Seq]);
    viCorruptObject: Result := Format(SCorruptObject, [Issue.Seq]);
    viCorruptTree: Result := Format(SCorruptTree, [Issue.Seq]);
    viCorruptDraft:
      begin
        PageTitle := PageTitleNow(Session, Issue.Id);
        if PageTitle = '' then
          Result := SCorruptDraftUnknown
        else
          Result := Format(SCorruptDraft, [PageTitle]);
      end;
    viCorruptSlotLabel: Result := Format(SCorruptSlotLabel, [Issue.Seq]);
  else
    Result := '';
  end;
end;

constructor TVerifyForm.CreateFor(Session: TSession; const Report: TVerifyReport);
var
  Summary: TLabel;
  Buttons: TPanel;
  CloseButton: TButton;
  List: TListView;
  Item: TListItem;
  Lines: string;
  I: Integer;
begin
  inherited CreateNew(nil);
  Caption := SVerifyCaption;
  BorderStyle := bsSizeable;
  BorderIcons := [biSystemMenu];
  Position := poMainFormCenter;
  BorderWidth := 10;
  Width := 600;
  if Length(Report.Issues) = 0 then
    Height := 200
  else
    Height := 420;

  Lines := Format(SChecked, [Report.Commits, Report.Objects, Report.Drafts, Report.Slots]);
  if Length(Report.Issues) = 0 then
    Lines := SAllGood + LineEnding + LineEnding + Lines
  else
    Lines := Format(SProblems, [Length(Report.Issues)]) + LineEnding + LineEnding + Lines +
      LineEnding + LineEnding + SProblemsAdvice;
  if Report.Orphans > 0 then
    Lines := Lines + LineEnding + LineEnding + Format(SOrphans, [Report.Orphans]);

  Summary := TLabel.Create(Self);
  Summary.Parent := Self;
  Summary.Align := alTop;
  Summary.WordWrap := True;
  Summary.Caption := Lines;
  Summary.BorderSpacing.Bottom := 8;
  if Length(Report.Issues) > 0 then
    Summary.Font.Color := $0000C0;

  Buttons := TPanel.Create(Self);
  Buttons.Parent := Self;
  Buttons.Align := alBottom;
  Buttons.BevelOuter := bvNone;
  Buttons.AutoSize := True;
  Buttons.BorderSpacing.Top := 8;
  CloseButton := TButton.Create(Self);
  CloseButton.Parent := Buttons;
  CloseButton.Align := alRight;
  CloseButton.AutoSize := True;
  CloseButton.Constraints.MinWidth := 75;
  CloseButton.Caption := SCloseButton;
  CloseButton.Default := True;
  CloseButton.Cancel := True;
  CloseButton.ModalResult := mrOK;
  ActiveControl := CloseButton;

  if Length(Report.Issues) = 0 then
    Exit;
  List := TListView.Create(Self);
  List.Parent := Self;
  List.Align := alClient;
  List.ViewStyle := vsReport;
  List.ReadOnly := True;
  List.RowSelect := True;
  with List.Columns.Add do
  begin
    Caption := SColProblem;
    Width := 400;
  end;
  with List.Columns.Add do
  begin
    Caption := SColDetail;
    Width := 150;
  end;
  for I := 0 to High(Report.Issues) do
  begin
    Item := List.Items.Add;
    Item.Caption := IssueText(Session, Report.Issues[I]);
    // Ids only (decision X): useful for a closer look, never content.
    Item.SubItems.Add(Report.Issues[I].Id);
  end;
end;

procedure ShowVerifyReport(Session: TSession; const Report: TVerifyReport);
var
  Form: TVerifyForm;
begin
  Form := TVerifyForm.CreateFor(Session, Report);
  try
    Form.ShowModal;
  finally
    Form.Free;
  end;
end;

end.
