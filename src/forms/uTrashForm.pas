unit uTrashForm;

{ Trash dialog (RF13, decision BG): the deleted pages with the date of the
  deletion and how many subpages went with them. Restore (no confirmation:
  it is a commit and can be undone) and the page history. Nothing is ever
  deleted from the notebook (decision CI). Built in code (decision AF). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, StdCtrls, ExtCtrls, ComCtrls,
  Dialogs, uSession;

{ True when a page was restored; RestoredId is that page. The history is
  shown with ATextFont (the editor's font and zoom). }
function ShowTrashDialog(Session: TSession; ATextFont: TFont; AWordWrap: Boolean;
  out RestoredId: string): Boolean;

implementation

uses
  DateUtils, uNotebook, uRepo, uHistoryForm;

resourcestring
  STrashCaption = 'Trash';
  SColPage = 'Page';
  SColDeleted = 'Deleted';
  SColSubpages = 'Subpages';
  SRestoreButton = 'Restore';
  SHistoryButton = 'Page History...';
  SCloseButton = 'Close';
  SEmptyTrash = 'The Trash is empty.';
  SUnknownTitle = '(unknown page)';

type
  TTrashForm = class(TForm)
  private
    FSession: TSession;
    FTextFont: TFont;
    FWordWrap: Boolean;
    FList: TListView;
    FEmptyLabel: TLabel;
    FRestoreButton, FHistoryButton: TButton;
    FIds: TStringList;      // item.Data = index into this list
    FRestoredId: string;
    procedure LoadEntries;
    function SelectedId: string;
    procedure ListSelectItem(Sender: TObject; Item: TListItem; Selected: Boolean);
    procedure ListDblClick(Sender: TObject);
    procedure RestoreClick(Sender: TObject);
    procedure HistoryClick(Sender: TObject);
    procedure UpdateButtons;
  public
    constructor CreateFor(ASession: TSession; ATextFont: TFont; AWordWrap: Boolean);
    destructor Destroy; override;
  end;

function UtcToLocalText(const Utc: string): string;
var
  Value: TDateTime;
begin
  if TryParseUtcIso(Utc, Value) then
    Result := DateTimeToStr(UniversalTimeToLocal(Value))
  else
    Result := Utc;
end;

constructor TTrashForm.CreateFor(ASession: TSession; ATextFont: TFont; AWordWrap: Boolean);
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
  FTextFont := ATextFont;
  FWordWrap := AWordWrap;
  FIds := TStringList.Create;
  Caption := STrashCaption;
  BorderStyle := bsSizeable;
  BorderIcons := [biSystemMenu];
  Position := poMainFormCenter;
  Width := 520;
  Height := 360;
  BorderWidth := 8;

  Buttons := TPanel.Create(Self);
  Buttons.Parent := Self;
  Buttons.Align := alBottom;
  Buttons.BevelOuter := bvNone;
  Buttons.AutoSize := True;
  Buttons.BorderSpacing.Top := 8;
  Buttons.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Buttons.ChildSizing.ControlsPerLine := 3;
  Buttons.ChildSizing.HorizontalSpacing := 6;
  FRestoreButton := AddButton(SRestoreButton, @RestoreClick);
  FHistoryButton := AddButton(SHistoryButton, @HistoryClick);
  CloseButton := AddButton(SCloseButton, nil);
  CloseButton.Cancel := True;
  CloseButton.ModalResult := mrCancel;

  FEmptyLabel := TLabel.Create(Self);
  FEmptyLabel.Parent := Self;
  FEmptyLabel.Align := alTop;
  FEmptyLabel.Caption := SEmptyTrash;
  FEmptyLabel.BorderSpacing.Bottom := 6;
  FEmptyLabel.Visible := False;

  FList := TListView.Create(Self);
  FList.Parent := Self;
  FList.Align := alClient;
  FList.ViewStyle := vsReport;
  FList.ReadOnly := True;
  FList.RowSelect := True;
  FList.HideSelection := False;
  FList.MultiSelect := False;
  with FList.Columns.Add do
  begin
    Caption := SColPage;
    Width := 220;
  end;
  with FList.Columns.Add do
  begin
    Caption := SColDeleted;
    Width := 150;
  end;
  with FList.Columns.Add do
  begin
    Caption := SColSubpages;
    Width := 80;
    Alignment := taRightJustify;
  end;
  FList.OnSelectItem := @ListSelectItem;
  FList.OnDblClick := @ListDblClick;

  LoadEntries;
  ActiveControl := FList;
end;

destructor TTrashForm.Destroy;
begin
  FIds.Free;
  inherited Destroy;
end;

procedure TTrashForm.LoadEntries;
var
  Entries: TTrashEntryArray;
  Tree: TNotebookTree;
  Page: TPageEntry;
  PageTitle: string;
  I: Integer;
  Item: TListItem;
begin
  FList.Items.Clear;
  FIds.Clear;
  Entries := FSession.Repo.ListTrash;
  Tree := FSession.Repo.LoadTree;
  try
    FList.Items.BeginUpdate;
    try
      for I := 0 to High(Entries) do
      begin
        PageTitle := SUnknownTitle;
        if Tree.Find(Entries[I].PageId, Page) then
          try
            PageTitle := FSession.Repo.GetTitle(Page);
          except
            // A title that cannot be read keeps the placeholder.
          end;
        FIds.Add(Entries[I].PageId);
        Item := FList.Items.Add;
        Item.Caption := PageTitle;
        Item.SubItems.Add(UtcToLocalText(Entries[I].DeletedAt));
        Item.SubItems.Add(IntToStr(Entries[I].SubpageCount));
        Item.Data := Pointer(PtrInt(FIds.Count - 1));
      end;
    finally
      FList.Items.EndUpdate;
    end;
  finally
    Tree.Free;
  end;
  FEmptyLabel.Visible := FList.Items.Count = 0;
  if FList.Items.Count > 0 then
    FList.Selected := FList.Items[0];
  UpdateButtons;
end;

function TTrashForm.SelectedId: string;
begin
  if FList.Selected = nil then
    Result := ''
  else
    Result := FIds[PtrInt(FList.Selected.Data)];
end;

procedure TTrashForm.ListSelectItem(Sender: TObject; Item: TListItem; Selected: Boolean);
begin
  UpdateButtons;
end;

procedure TTrashForm.ListDblClick(Sender: TObject);
begin
  if SelectedId <> '' then
    HistoryClick(nil);
end;

procedure TTrashForm.UpdateButtons;
begin
  FRestoreButton.Enabled := SelectedId <> '';
  FHistoryButton.Enabled := SelectedId <> '';
end;

procedure TTrashForm.RestoreClick(Sender: TObject);
var
  PageId: string;
begin
  PageId := SelectedId;
  if PageId = '' then
    Exit;
  try
    FSession.Repo.RestorePage(PageId);
  except
    on E: Exception do
    begin
      MessageDlg(E.Message, mtError, [mbOK], 0);
      Exit;
    end;
  end;
  FRestoredId := PageId;
  ModalResult := mrOK;
end;

procedure TTrashForm.HistoryClick(Sender: TObject);
var
  Restored: Boolean;
begin
  if SelectedId = '' then
    Exit;
  // A page in the Trash cannot go back to an old version (decision BH);
  // its history is only for reading and copying.
  ShowPageHistory(FSession, SelectedId, FList.Selected.Caption, FTextFont,
    FWordWrap, Restored);
end;

function ShowTrashDialog(Session: TSession; ATextFont: TFont; AWordWrap: Boolean;
  out RestoredId: string): Boolean;
var
  Form: TTrashForm;
begin
  RestoredId := '';
  Form := TTrashForm.CreateFor(Session, ATextFont, AWordWrap);
  try
    Result := (Form.ShowModal = mrOK) and (Form.FRestoredId <> '');
    if Result then
      RestoredId := Form.FRestoredId;
  finally
    Form.Free;
  end;
end;

end.
