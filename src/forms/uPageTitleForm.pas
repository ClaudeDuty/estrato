unit uPageTitleForm;

{ Page title dialog (decision AY): a text box with OK and Cancel, used for
  a new page, a new subpage and renaming (RF10, RF11), so nothing is
  committed by accident. OK stays disabled while the title is empty
  (decision S). Built in code (decision AF). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls;

{ True when the user confirmed a non-empty title (already trimmed). }
function ShowPageTitleDialog(const ADialogCaption, AInitialTitle: string;
  out ATitle: string): Boolean;

implementation

resourcestring
  STitleLabel = 'Title:';
  SOkButton = 'OK';
  SCancelButton = 'Cancel';

type
  TPageTitleForm = class(TForm)
  private
    FTitleEdit: TEdit;
    FOkButton: TButton;
    procedure TitleChange(Sender: TObject);
  public
    constructor CreateFor(const ADialogCaption, AInitialTitle: string);
  end;

constructor TPageTitleForm.CreateFor(const ADialogCaption, AInitialTitle: string);
var
  Prompt: TLabel;
  Buttons: TPanel;
  CancelButton: TButton;
begin
  inherited CreateNew(nil);
  Caption := ADialogCaption;
  BorderStyle := bsDialog;
  Position := poMainFormCenter;
  AutoSize := True;
  BorderWidth := 12;
  Constraints.MinWidth := 360;

  Prompt := TLabel.Create(Self);
  Prompt.Parent := Self;
  Prompt.Align := alTop;
  Prompt.Caption := STitleLabel;
  Prompt.BorderSpacing.Bottom := 4;

  FTitleEdit := TEdit.Create(Self);
  FTitleEdit.Parent := Self;
  FTitleEdit.Align := alTop;
  FTitleEdit.Top := 100;  // below the label
  FTitleEdit.Text := AInitialTitle;
  FTitleEdit.OnChange := @TitleChange;

  Buttons := TPanel.Create(Self);
  Buttons.Parent := Self;
  Buttons.Align := alTop;
  Buttons.Top := 200;
  Buttons.BevelOuter := bvNone;
  Buttons.AutoSize := True;
  Buttons.BorderSpacing.Top := 12;
  Buttons.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Buttons.ChildSizing.ControlsPerLine := 2;
  Buttons.ChildSizing.HorizontalSpacing := 6;
  FOkButton := TButton.Create(Self);
  FOkButton.Parent := Buttons;
  FOkButton.AutoSize := True;
  FOkButton.Constraints.MinWidth := 75;
  FOkButton.Caption := SOkButton;
  FOkButton.Default := True;
  FOkButton.ModalResult := mrOK;
  CancelButton := TButton.Create(Self);
  CancelButton.Parent := Buttons;
  CancelButton.AutoSize := True;
  CancelButton.Constraints.MinWidth := 75;
  CancelButton.Caption := SCancelButton;
  CancelButton.Cancel := True;
  CancelButton.ModalResult := mrCancel;

  ActiveControl := FTitleEdit;
  FTitleEdit.SelectAll;
  TitleChange(nil);
end;

procedure TPageTitleForm.TitleChange(Sender: TObject);
begin
  FOkButton.Enabled := Trim(FTitleEdit.Text) <> '';
end;

function ShowPageTitleDialog(const ADialogCaption, AInitialTitle: string;
  out ATitle: string): Boolean;
var
  Form: TPageTitleForm;
begin
  ATitle := '';
  Form := TPageTitleForm.CreateFor(ADialogCaption, AInitialTitle);
  try
    Result := (Form.ShowModal = mrOK) and (Trim(Form.FTitleEdit.Text) <> '');
    if Result then
      ATitle := Trim(Form.FTitleEdit.Text);
  finally
    Form.Free;
  end;
end;

end.
