unit uMoveToForm;

{ "Move to..." dialog (RF11): pick the new parent of a page in a tree of the
  visible pages, or the top level. The page itself and its subpages are not
  offered (a page cannot move into itself). Built in code (decision AF). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, ComCtrls, uSession;

{ True when the user chose a destination. NewParentId = '' is the top level. }
function ShowMoveToDialog(Session: TSession; const PageId: string;
  out NewParentId: string): Boolean;

implementation

uses
  uNotebook, uRepo;

resourcestring
  SMoveCaption = 'Move "%s"';
  STopLevel = '(Top Level)';
  SMoveButton = 'Move';
  SCancelButton = 'Cancel';

type
  TMoveToForm = class(TForm)
  private
    FTree: TTreeView;
    FIds: TStringList;  // node.Data = index; index 0 = top level ('')
    FMoveButton: TButton;
    procedure TreeChange(Sender: TObject; Node: TTreeNode);
    procedure TreeDblClick(Sender: TObject);
  public
    constructor CreateFor(Session: TSession; const PageId: string);
    destructor Destroy; override;
    function SelectedId(out Id: string): Boolean;
  end;

constructor TMoveToForm.CreateFor(Session: TSession; const PageId: string);
var
  Tree: TNotebookTree;
  Page: TPageEntry;
  Root: TTreeNode;
  Buttons: TPanel;
  CancelButton: TButton;

  procedure AddChildren(const ParentId: string; ParentNode: TTreeNode);
  var
    Kids: TPageIndexArray;
    I: Integer;
    Node: TTreeNode;
  begin
    Kids := Tree.Children(ParentId, False);
    for I := 0 to High(Kids) do
    begin
      if Tree[Kids[I]].Id = PageId then
        Continue;  // not into itself or its subpages
      FIds.Add(Tree[Kids[I]].Id);
      Node := FTree.Items.AddChildObject(ParentNode,
        Session.Repo.GetTitle(Tree[Kids[I]]), Pointer(PtrInt(FIds.Count - 1)));
      AddChildren(Tree[Kids[I]].Id, Node);
    end;
  end;

begin
  inherited CreateNew(nil);
  FIds := TStringList.Create;
  BorderStyle := bsSizeToolWin;
  Position := poMainFormCenter;
  Width := 360;
  Height := 420;
  BorderWidth := 8;

  Buttons := TPanel.Create(Self);
  Buttons.Parent := Self;
  Buttons.Align := alBottom;
  Buttons.BevelOuter := bvNone;
  Buttons.AutoSize := True;
  Buttons.BorderSpacing.Top := 8;
  Buttons.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Buttons.ChildSizing.ControlsPerLine := 2;
  Buttons.ChildSizing.HorizontalSpacing := 6;
  FMoveButton := TButton.Create(Self);
  FMoveButton.Parent := Buttons;
  FMoveButton.AutoSize := True;
  FMoveButton.Caption := SMoveButton;
  FMoveButton.Default := True;
  FMoveButton.ModalResult := mrOK;
  CancelButton := TButton.Create(Self);
  CancelButton.Parent := Buttons;
  CancelButton.AutoSize := True;
  CancelButton.Caption := SCancelButton;
  CancelButton.Cancel := True;
  CancelButton.ModalResult := mrCancel;

  FTree := TTreeView.Create(Self);
  FTree.Parent := Self;
  FTree.Align := alClient;
  FTree.ReadOnly := True;
  FTree.HideSelection := False;
  FTree.OnChange := @TreeChange;
  FTree.OnDblClick := @TreeDblClick;

  Tree := Session.Repo.LoadTree;
  try
    Tree.Find(PageId, Page);
    Caption := Format(SMoveCaption, [Session.Repo.GetTitle(Page)]);
    FIds.Add('');  // index 0: top level
    Root := FTree.Items.AddObject(nil, STopLevel, Pointer(PtrInt(0)));
    AddChildren('', Root);
  finally
    Tree.Free;
  end;
  FTree.FullExpand;
  FTree.Selected := Root;
  ActiveControl := FTree;
end;

destructor TMoveToForm.Destroy;
begin
  FIds.Free;
  inherited Destroy;
end;

procedure TMoveToForm.TreeChange(Sender: TObject; Node: TTreeNode);
begin
  FMoveButton.Enabled := FTree.Selected <> nil;
end;

procedure TMoveToForm.TreeDblClick(Sender: TObject);
begin
  if FTree.Selected <> nil then
    ModalResult := mrOK;
end;

function TMoveToForm.SelectedId(out Id: string): Boolean;
begin
  Result := FTree.Selected <> nil;
  if Result then
    Id := FIds[PtrInt(FTree.Selected.Data)]
  else
    Id := '';
end;

function ShowMoveToDialog(Session: TSession; const PageId: string;
  out NewParentId: string): Boolean;
var
  Form: TMoveToForm;
begin
  NewParentId := '';
  Form := TMoveToForm.CreateFor(Session, PageId);
  try
    Result := (Form.ShowModal = mrOK) and Form.SelectedId(NewParentId);
  finally
    Form.Free;
  end;
end;

end.
