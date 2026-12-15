unit uPasswordInputForm;

{ Password fields for the password manager (phase 7.1, decision CU): an
  optional name, an optional password of the notebook (to authorize the
  change, or the one being changed) and an optional new password typed
  twice, with the strength meter (decision AK). The passwords leave the
  window as bytes and the fields are cleared (CONTRIBUTING.md, rule 5: the
  caller wipes them). Built in code (decision AF). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, StdCtrls, ExtCtrls, Dialogs;

type
  TPasswordField = (pfName, pfCurrent, pfNew);
  TPasswordFields = set of TPasswordField;

{ Shows the fields asked for. AName is the initial name and receives the
  typed one. True on OK; Current and NewPassword are nil when not asked. }
function AskPasswords(const ACaption, AIntro, ACurrentLabel: string;
  Fields: TPasswordFields; var AName: string;
  out Current, NewPassword: TBytes): Boolean;

implementation

uses
  uCrypto, uPasswordStrength, uFormUtils;

resourcestring
  SNameLabel = 'Password Name (shown only after unlocking):';
  SNewLabel = 'New Password:';
  SRepeatLabel = 'Repeat the New Password:';
  SOkButton = 'OK';
  SCancelButton = 'Cancel';
  SStrengthVeryWeak = 'Very Weak';
  SStrengthWeak = 'Weak';
  SStrengthFair = 'Fair';
  SStrengthStrong = 'Strong';
  SStrengthVeryStrong = 'Very Strong';
  SNeedName = 'Type a name for the password.';
  SNeedCurrent = 'Type the password.';
  SNeedNew = 'Type the new password.';
  SPasswordsDiffer = 'The two new passwords are different.';
  SConfirmWeak = 'This password is very weak. Anyone who copies the file could guess it. ' +
    'Use it anyway?';

type
  TPasswordInputForm = class(TForm)
  private
    FFields: TPasswordFields;
    FNameEdit, FCurrentEdit, FNewEdit, FRepeatEdit: TEdit;
    FMeter: TPaintBox;
    FLevel: Integer;  // 0 = empty, 1..5 = very weak .. very strong
    FStrengthLabel, FErrorLabel: TLabel;
    FCurrent, FNew: TBytes;
    FTop: Integer;
    function AddLabel(const ACaption: string): TLabel;
    function AddEdit(IsPassword: Boolean): TEdit;
    procedure MeterPaint(Sender: TObject);
    procedure NewChange(Sender: TObject);
    procedure OkClick(Sender: TObject);
  public
    constructor CreateFor(const ACaption, AIntro, ACurrentLabel: string;
      AFields: TPasswordFields; const AName: string);
    destructor Destroy; override;
  end;

function TPasswordInputForm.AddLabel(const ACaption: string): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := Self;
  Result.Align := alTop;
  Inc(FTop, 10);
  Result.Top := FTop;
  Result.Caption := ACaption;
  Result.WordWrap := True;
  Result.BorderSpacing.Top := 8;
end;

function TPasswordInputForm.AddEdit(IsPassword: Boolean): TEdit;
begin
  Result := TEdit.Create(Self);
  Result.Parent := Self;
  Result.Align := alTop;
  Inc(FTop, 10);
  Result.Top := FTop;
  Result.BorderSpacing.Top := 2;
  if IsPassword then
    Result.PasswordChar := '*';
end;

constructor TPasswordInputForm.CreateFor(const ACaption, AIntro, ACurrentLabel: string;
  AFields: TPasswordFields; const AName: string);
var
  Buttons: TPanel;
  OkButton, CancelButton: TButton;
begin
  inherited CreateNew(nil);
  FFields := AFields;
  Caption := ACaption;
  BorderStyle := bsDialog;
  Position := poMainFormCenter;
  AutoSize := True;
  BorderWidth := 12;
  Constraints.MinWidth := 420;
  Constraints.MaxWidth := 560;
  FTop := 0;

  if AIntro <> '' then
    AddLabel(AIntro).BorderSpacing.Top := 0;
  if pfName in AFields then
  begin
    AddLabel(SNameLabel);
    FNameEdit := AddEdit(False);
    FNameEdit.Text := AName;
  end;
  if pfCurrent in AFields then
  begin
    AddLabel(ACurrentLabel);
    FCurrentEdit := AddEdit(True);
  end;
  if pfNew in AFields then
  begin
    AddLabel(SNewLabel);
    FNewEdit := AddEdit(True);
    FNewEdit.OnChange := @NewChange;
    FMeter := TPaintBox.Create(Self);
    FMeter.Parent := Self;
    FMeter.Align := alTop;
    Inc(FTop, 10);
    FMeter.Top := FTop;
    FMeter.Height := 8;
    FMeter.BorderSpacing.Top := 4;
    FMeter.OnPaint := @MeterPaint;
    FStrengthLabel := AddLabel('');
    FStrengthLabel.BorderSpacing.Top := 2;
    AddLabel(SRepeatLabel);
    FRepeatEdit := AddEdit(True);
  end;

  FErrorLabel := AddLabel('');
  FErrorLabel.Font.Color := $0000C0;

  Buttons := TPanel.Create(Self);
  Buttons.Parent := Self;
  Buttons.Align := alTop;
  Inc(FTop, 10);
  Buttons.Top := FTop;
  Buttons.BevelOuter := bvNone;
  Buttons.AutoSize := True;
  Buttons.BorderSpacing.Top := 8;
  Buttons.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Buttons.ChildSizing.ControlsPerLine := 2;
  Buttons.ChildSizing.HorizontalSpacing := 6;
  OkButton := TButton.Create(Self);
  OkButton.Parent := Buttons;
  OkButton.AutoSize := True;
  OkButton.Constraints.MinWidth := 75;
  OkButton.Caption := SOkButton;
  OkButton.Default := True;
  OkButton.OnClick := @OkClick;
  CancelButton := TButton.Create(Self);
  CancelButton.Parent := Buttons;
  CancelButton.AutoSize := True;
  CancelButton.Constraints.MinWidth := 75;
  CancelButton.Caption := SCancelButton;
  CancelButton.Cancel := True;
  CancelButton.ModalResult := mrCancel;

  if FNameEdit <> nil then
    ActiveControl := FNameEdit
  else if FCurrentEdit <> nil then
    ActiveControl := FCurrentEdit
  else if FNewEdit <> nil then
    ActiveControl := FNewEdit;
end;

destructor TPasswordInputForm.Destroy;
begin
  // Bytes not taken by the caller (cancelled) are wiped here.
  Wipe(FCurrent);
  Wipe(FNew);
  inherited Destroy;
end;

procedure TPasswordInputForm.MeterPaint(Sender: TObject);
const
  Segments = 5;
  Gap = 3;
  // very weak, weak, fair, strong, very strong (BGR)
  Colors: array[1..5] of TColor = ($3030D0, $2080F0, $20C0E0, $40B060, $208020);
var
  I, W, X: Integer;
begin
  W := (FMeter.Width - Gap * (Segments - 1)) div Segments;
  X := 0;
  for I := 1 to Segments do
  begin
    if I <= FLevel then
      FMeter.Canvas.Brush.Color := Colors[FLevel]
    else
      FMeter.Canvas.Brush.Color := $E0E0E0;
    FMeter.Canvas.FillRect(X, 0, X + W, FMeter.Height);
    Inc(X, W + Gap);
  end;
end;

procedure TPasswordInputForm.NewChange(Sender: TObject);
var
  Password: TBytes;
  Bits: Double;
  Strength: TPasswordStrength;
begin
  Password := PeekPassword(FNewEdit);
  try
    Strength := EstimatePasswordStrength(Password, Bits);
  finally
    Wipe(Password);
  end;
  if FNewEdit.Text = '' then
    FLevel := 0
  else
    FLevel := Ord(Strength) + 1;
  FMeter.Invalidate;
  if FLevel = 0 then
  begin
    FStrengthLabel.Caption := '';
    Exit;
  end;
  case Strength of
    psVeryWeak: FStrengthLabel.Caption := SStrengthVeryWeak;
    psWeak: FStrengthLabel.Caption := SStrengthWeak;
    psFair: FStrengthLabel.Caption := SStrengthFair;
    psStrong: FStrengthLabel.Caption := SStrengthStrong;
    psVeryStrong: FStrengthLabel.Caption := SStrengthVeryStrong;
  end;
end;

procedure TPasswordInputForm.OkClick(Sender: TObject);
var
  NewBytes, Again: TBytes;
  Bits: Double;
begin
  FErrorLabel.Caption := '';
  if (FNameEdit <> nil) and (Trim(FNameEdit.Text) = '') then
  begin
    FErrorLabel.Caption := SNeedName;
    Exit;
  end;
  if (FCurrentEdit <> nil) and (FCurrentEdit.Text = '') then
  begin
    FErrorLabel.Caption := SNeedCurrent;
    Exit;
  end;
  if FNewEdit <> nil then
  begin
    NewBytes := PeekPassword(FNewEdit);
    Again := PeekPassword(FRepeatEdit);
    try
      if Length(NewBytes) = 0 then
      begin
        FErrorLabel.Caption := SNeedNew;
        Exit;
      end;
      if not SecureEquals(NewBytes, Again) then
      begin
        FErrorLabel.Caption := SPasswordsDiffer;
        Exit;
      end;
      if (EstimatePasswordStrength(NewBytes, Bits) = psVeryWeak) and
        (MessageDlg(SConfirmWeak, mtWarning, [mbYes, mbNo], 0) <> mrYes) then
        Exit;
    finally
      Wipe(NewBytes);
      Wipe(Again);
    end;
    FNew := TakePassword(FNewEdit);
    FRepeatEdit.Text := '';
  end;
  if FCurrentEdit <> nil then
    FCurrent := TakePassword(FCurrentEdit);
  ModalResult := mrOK;
end;

function AskPasswords(const ACaption, AIntro, ACurrentLabel: string;
  Fields: TPasswordFields; var AName: string;
  out Current, NewPassword: TBytes): Boolean;
var
  Form: TPasswordInputForm;
begin
  Current := nil;
  NewPassword := nil;
  Form := TPasswordInputForm.CreateFor(ACaption, AIntro, ACurrentLabel, Fields, AName);
  try
    Result := Form.ShowModal = mrOK;
    if Result then
    begin
      if Form.FNameEdit <> nil then
        AName := Trim(Form.FNameEdit.Text);
      // Hand the bytes over; the form no longer holds them.
      Current := Form.FCurrent;
      Form.FCurrent := nil;
      NewPassword := Form.FNew;
      Form.FNew := nil;
    end;
  finally
    Form.Free;
  end;
end;

end.
