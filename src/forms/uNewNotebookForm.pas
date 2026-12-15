unit uNewNotebookForm;

{ New notebook dialog (RF01): file, password twice, strength meter
  (decision AK), label of the password, and the warning that a lost
  password means a lost notebook. Built in code (decision AF). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, StdCtrls, ExtCtrls, Dialogs,
  uSession;

{ True when a notebook was created; Session is then open on FileName. }
function ShowNewNotebookDialog(out Session: TSession; out FileName: string): Boolean;

implementation

uses
  uCrypto, uPasswordStrength, uFormUtils;

resourcestring
  SNewCaption = 'New Notebook';
  SFileLabel = 'File:';
  SBrowse = 'Browse...';
  SPasswordLabel = 'Password:';
  SRepeatLabel = 'Repeat Password:';
  SSlotLabel = 'Password Name (shown only after unlocking):';
  SDefaultSlotLabel = 'Personal';
  SWarning = 'If you forget the password, the notebook cannot be opened by anyone, ' +
    'including you. There is no way around the encryption. You can add other ' +
    'passwords and a recovery key later (Menu > Passwords).';
  SCreateButton = 'Create';
  SCancelButton = 'Cancel';
  SFilter = 'Estrato Notebook (*.estrato)|*.estrato';
  SStrengthVeryWeak = 'Very Weak';
  SStrengthWeak = 'Weak';
  SStrengthFair = 'Fair';
  SStrengthStrong = 'Strong';
  SStrengthVeryStrong = 'Very Strong';
  SNeedFile = 'Choose where to save the notebook.';
  SNeedPassword = 'Type a password.';
  SPasswordsDiffer = 'The two passwords are different.';
  SConfirmWeak = 'This password is very weak. Anyone who copies the file could guess it. ' +
    'Use it anyway?';

type
  TNewNotebookForm = class(TForm)
  private
    FFile, FPassword, FRepeat, FSlotLabel: TEdit;
    FMeter: TPaintBox;
    FLevel: Integer;  // 0 = empty, 1..5 = very weak .. very strong
    FStrength, FError: TLabel;
    FSession: TSession;
    procedure MeterPaint(Sender: TObject);
    procedure BrowseClick(Sender: TObject);
    procedure PasswordChange(Sender: TObject);
    procedure CreateClick(Sender: TObject);
    function AddLabel(const ACaption: string; ATop: Integer): TLabel;
    function AddEdit(ATop: Integer): TEdit;
  public
    constructor CreateDialog;
  end;

function TNewNotebookForm.AddLabel(const ACaption: string; ATop: Integer): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := Self;
  Result.Align := alTop;
  Result.Top := ATop;
  Result.Caption := ACaption;
  Result.WordWrap := True;
  Result.BorderSpacing.Top := 8;
end;

function TNewNotebookForm.AddEdit(ATop: Integer): TEdit;
begin
  Result := TEdit.Create(Self);
  Result.Parent := Self;
  Result.Align := alTop;
  Result.Top := ATop;
  Result.BorderSpacing.Top := 2;
end;

constructor TNewNotebookForm.CreateDialog;
var
  FileRow, Buttons: TPanel;
  Browse, CreateButton, CancelButton: TButton;
  Warning: TLabel;
begin
  inherited CreateNew(nil);
  Caption := SNewCaption;
  BorderStyle := bsDialog;
  Position := poMainFormCenter;
  AutoSize := True;
  BorderWidth := 12;
  Constraints.MinWidth := 460;
  Constraints.MaxWidth := 640;

  AddLabel(SFileLabel, 10);
  FileRow := TPanel.Create(Self);
  FileRow.Parent := Self;
  FileRow.Align := alTop;
  FileRow.Top := 20;
  FileRow.BevelOuter := bvNone;
  FileRow.AutoSize := True;
  Browse := TButton.Create(Self);
  Browse.Parent := FileRow;
  Browse.Align := alRight;
  Browse.AutoSize := True;
  Browse.Caption := SBrowse;
  Browse.OnClick := @BrowseClick;
  Browse.BorderSpacing.Left := 6;
  FFile := TEdit.Create(Self);
  FFile.Parent := FileRow;
  FFile.Align := alClient;

  AddLabel(SPasswordLabel, 30);
  FPassword := AddEdit(40);
  FPassword.EchoMode := emPassword;
  FPassword.PasswordChar := '*';
  FPassword.OnChange := @PasswordChange;

  // A drawn bar: the themed Windows progress bar animates every change and
  // lags behind the typing.
  FMeter := TPaintBox.Create(Self);
  FMeter.Parent := Self;
  FMeter.Align := alTop;
  FMeter.Top := 45;
  FMeter.Height := 8;
  FMeter.BorderSpacing.Top := 4;
  FMeter.OnPaint := @MeterPaint;
  FStrength := AddLabel('', 47);
  FStrength.BorderSpacing.Top := 2;

  AddLabel(SRepeatLabel, 50);
  FRepeat := AddEdit(60);
  FRepeat.EchoMode := emPassword;
  FRepeat.PasswordChar := '*';

  AddLabel(SSlotLabel, 70);
  FSlotLabel := AddEdit(80);
  FSlotLabel.Text := SDefaultSlotLabel;

  Warning := AddLabel(SWarning, 90);
  Warning.Font.Style := [fsBold];
  Warning.BorderSpacing.Top := 12;

  FError := AddLabel('', 95);
  FError.Font.Color := $0000C0;

  Buttons := TPanel.Create(Self);
  Buttons.Parent := Self;
  Buttons.Align := alTop;
  Buttons.Top := 100;
  Buttons.BevelOuter := bvNone;
  Buttons.AutoSize := True;
  Buttons.BorderSpacing.Top := 12;
  Buttons.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Buttons.ChildSizing.ControlsPerLine := 2;
  Buttons.ChildSizing.HorizontalSpacing := 6;
  CreateButton := TButton.Create(Self);
  CreateButton.Parent := Buttons;
  CreateButton.AutoSize := True;
  CreateButton.Caption := SCreateButton;
  CreateButton.Default := True;
  CreateButton.OnClick := @CreateClick;
  CancelButton := TButton.Create(Self);
  CancelButton.Parent := Buttons;
  CancelButton.AutoSize := True;
  CancelButton.Caption := SCancelButton;
  CancelButton.Cancel := True;
  CancelButton.ModalResult := mrCancel;

  ActiveControl := FFile;
  PasswordChange(nil);
end;

procedure TNewNotebookForm.BrowseClick(Sender: TObject);
var
  Dialog: TSaveDialog;
begin
  Dialog := TSaveDialog.Create(Self);
  try
    Dialog.Filter := SFilter;
    Dialog.DefaultExt := 'estrato';
    Dialog.InitialDir := AppFolder;
    Dialog.Options := Dialog.Options + [ofOverwritePrompt];
    if Dialog.Execute then
      FFile.Text := Dialog.FileName;
  finally
    Dialog.Free;
  end;
end;

procedure TNewNotebookForm.MeterPaint(Sender: TObject);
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

procedure TNewNotebookForm.PasswordChange(Sender: TObject);
var
  Password: TBytes;
  Bits: Double;
  Strength: TPasswordStrength;
begin
  Password := PeekPassword(FPassword);
  try
    Strength := EstimatePasswordStrength(Password, Bits);
  finally
    Wipe(Password);
  end;
  if FPassword.Text = '' then
    FLevel := 0
  else
    FLevel := Ord(Strength) + 1;
  FMeter.Invalidate;
  if FLevel = 0 then
  begin
    FStrength.Caption := '';
    Exit;
  end;
  case Strength of
    psVeryWeak: FStrength.Caption := SStrengthVeryWeak;
    psWeak: FStrength.Caption := SStrengthWeak;
    psFair: FStrength.Caption := SStrengthFair;
    psStrong: FStrength.Caption := SStrengthStrong;
    psVeryStrong: FStrength.Caption := SStrengthVeryStrong;
  end;
end;

procedure TNewNotebookForm.CreateClick(Sender: TObject);
var
  Password, Again: TBytes;
  Bits: Double;
  Kdf: TKdfParams;
  OldCursor: TCursor;
  Path: string;
begin
  FError.Caption := '';
  Path := Trim(FFile.Text);
  if Path = '' then
  begin
    FError.Caption := SNeedFile;
    Exit;
  end;
  if ExtractFileExt(Path) = '' then
    Path := Path + '.estrato';
  Password := PeekPassword(FPassword);
  Again := PeekPassword(FRepeat);
  try
    if Length(Password) = 0 then
    begin
      FError.Caption := SNeedPassword;
      Exit;
    end;
    if not SecureEquals(Password, Again) then
    begin
      FError.Caption := SPasswordsDiffer;
      Exit;
    end;
    if (EstimatePasswordStrength(Password, Bits) = psVeryWeak) and
      (MessageDlg(SConfirmWeak, mtWarning, [mbYes, mbNo], 0) <> mrYes) then
      Exit;

    OldCursor := Screen.Cursor;
    Screen.Cursor := crHourGlass;
    try
      Application.ProcessMessages;
      try
        Kdf := CalibrateKdf(1000);
        FSession := TSession.CreateNew(Path, Password, Trim(FSlotLabel.Text), Kdf);
      except
        on E: Exception do
        begin
          FError.Caption := E.Message;
          Exit;
        end;
      end;
    finally
      Screen.Cursor := OldCursor;
    end;
    FFile.Text := Path;
    FPassword.Text := '';
    FRepeat.Text := '';
    ModalResult := mrOK;
  finally
    Wipe(Password);
    Wipe(Again);
  end;
end;

function ShowNewNotebookDialog(out Session: TSession; out FileName: string): Boolean;
var
  Form: TNewNotebookForm;
begin
  Session := nil;
  FileName := '';
  Form := TNewNotebookForm.CreateDialog;
  try
    Result := (Form.ShowModal = mrOK) and (Form.FSession <> nil);
    if Result then
    begin
      Session := Form.FSession;
      FileName := Form.FFile.Text;
    end;
  finally
    Form.Free;
  end;
end;

end.
