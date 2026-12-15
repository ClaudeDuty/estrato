unit uUnlockForm;

{ Unlock dialog (RF02): notebook name, password, Open, and the ways out
  ("Open another notebook", "New notebook"). Built in code (decision AF);
  the layout grows with longer translations (RF64). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, StdCtrls, ExtCtrls, uSession;

type
  TUnlockChoice = (ucOpened, ucNewNotebook, ucOtherNotebook, ucCancel);

{ Asks for the password of FileName until it opens or the user picks
  another way. Session is set only for ucOpened. }
function ShowUnlockDialog(const FileName: string; out Session: TSession): TUnlockChoice;

implementation

uses
  uCrypto, uFormUtils;

resourcestring
  SUnlockCaption = 'Unlock Notebook';
  SPasswordFor = 'Password for "%s":';
  SOpenButton = 'Open';
  SOtherNotebook = 'Open Another Notebook...';
  SNewNotebook = 'New Notebook...';
  SCancelButton = 'Cancel';

type
  TUnlockForm = class(TForm)
  private
    FFileName: string;
    FSession: TSession;
    FChoice: TUnlockChoice;
    FPassword: TEdit;
    FError: TLabel;
    procedure OpenClick(Sender: TObject);
    procedure OtherClick(Sender: TObject);
    procedure NewClick(Sender: TObject);
  public
    constructor CreateFor(const AFileName: string);
  end;

function AddButton(Parent: TWinControl; const ACaption: string;
  AOnClick: TNotifyEvent): TButton;
begin
  Result := TButton.Create(Parent.Owner);
  Result.Parent := Parent;
  Result.Caption := ACaption;
  Result.AutoSize := True;
  Result.OnClick := AOnClick;
end;

constructor TUnlockForm.CreateFor(const AFileName: string);
var
  Prompt: TLabel;
  Buttons: TPanel;
  OpenButton, CancelButton: TButton;
begin
  inherited CreateNew(nil);
  FFileName := AFileName;
  FChoice := ucCancel;
  Caption := SUnlockCaption;
  BorderStyle := bsDialog;
  Position := poMainFormCenter;
  AutoSize := True;
  BorderWidth := 12;
  Constraints.MinWidth := 380;

  Prompt := TLabel.Create(Self);
  Prompt.Parent := Self;
  Prompt.Align := alTop;
  Prompt.Caption := Format(SPasswordFor, [ExtractFileName(AFileName)]);
  Prompt.BorderSpacing.Bottom := 4;

  FPassword := TEdit.Create(Self);
  FPassword.Parent := Self;
  FPassword.Align := alTop;
  FPassword.Top := 100;  // below the prompt
  FPassword.EchoMode := emPassword;
  FPassword.PasswordChar := '*';

  FError := TLabel.Create(Self);
  FError.Parent := Self;
  FError.Align := alTop;
  FError.Top := 200;
  FError.Font.Color := $0000C0;
  FError.WordWrap := True;
  FError.Caption := '';
  FError.BorderSpacing.Top := 4;

  Buttons := TPanel.Create(Self);
  Buttons.Parent := Self;
  Buttons.Align := alTop;
  Buttons.Top := 300;
  Buttons.BevelOuter := bvNone;
  Buttons.AutoSize := True;
  Buttons.BorderSpacing.Top := 10;
  Buttons.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Buttons.ChildSizing.ControlsPerLine := 4;
  Buttons.ChildSizing.HorizontalSpacing := 6;

  OpenButton := AddButton(Buttons, SOpenButton, @OpenClick);
  OpenButton.Default := True;
  AddButton(Buttons, SOtherNotebook, @OtherClick);
  AddButton(Buttons, SNewNotebook, @NewClick);
  CancelButton := AddButton(Buttons, SCancelButton, nil);
  CancelButton.Cancel := True;
  CancelButton.ModalResult := mrCancel;

  ActiveControl := FPassword;
end;

procedure TUnlockForm.OpenClick(Sender: TObject);
var
  Password: TBytes;
  OldCursor: TCursor;
begin
  Password := TakePassword(FPassword);
  OldCursor := Screen.Cursor;
  Screen.Cursor := crHourGlass;
  try
    try
      Application.ProcessMessages;
      FSession := TSession.Open(FFileName, Password);
      FChoice := ucOpened;
      ModalResult := mrOK;
    except
      on E: Exception do
      begin
        // Wrong password, damaged file, already open elsewhere, ...
        FError.Caption := E.Message;
        FPassword.SetFocus;
      end;
    end;
  finally
    Screen.Cursor := OldCursor;
    Wipe(Password);
  end;
end;

procedure TUnlockForm.OtherClick(Sender: TObject);
begin
  FChoice := ucOtherNotebook;
  ModalResult := mrOK;
end;

procedure TUnlockForm.NewClick(Sender: TObject);
begin
  FChoice := ucNewNotebook;
  ModalResult := mrOK;
end;

function ShowUnlockDialog(const FileName: string; out Session: TSession): TUnlockChoice;
var
  Form: TUnlockForm;
begin
  Session := nil;
  Form := TUnlockForm.CreateFor(FileName);
  try
    if Form.ShowModal = mrCancel then
      Result := ucCancel
    else
      Result := Form.FChoice;
    if Result = ucOpened then
      Session := Form.FSession;
  finally
    Form.Free;
  end;
end;

end.
