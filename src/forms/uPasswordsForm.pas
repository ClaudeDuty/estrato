unit uPasswordsForm;

{ Password manager (phase 7.1, decision CU; RF04, RF06, RF07): the
  passwords of the notebook (name, kind, the one in use), Add Password,
  Change Password, Remove, Generate Recovery Key and Change Master Key
  (rekey). Every operation asks for a password of the notebook again; a
  wrong one counts as a failed attempt (RF73). Argon2id is slow, so the
  operations show the wait cursor. Removing a password or changing the
  master key does not reach old backups, which still open with the old
  passwords: the window says so. Built in code (decision AF). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, StdCtrls, ExtCtrls, ComCtrls,
  Dialogs, uSession;

{ Rekeyed is True when the master key changed (the content was
  re-encrypted, so version hashes changed too). }
procedure ShowPasswordsDialog(Session: TSession; out Rekeyed: Boolean);

implementation

uses
  Clipbrd, uCrypto, uStore, uVault, uFormUtils, uPasswordInputForm;

resourcestring
  SPasswordsCaption = 'Passwords of This Notebook';
  SIntro = 'Any of these passwords opens the notebook. Their names are encrypted and ' +
    'shown only after unlocking.';
  SColName = 'Name';
  SColKind = 'Kind';
  SColUse = 'In Use';
  SKindPassword = 'Password';
  SKindRecovery = 'Recovery Key';
  SInUse = 'Opened with it';
  SAddButton = 'Add Password...';
  SChangeButton = 'Change Password...';
  SRemoveButton = 'Remove...';
  SRecoveryButton = 'Generate Recovery Key...';
  SRekeyButton = 'Change Master Key...';
  SCloseButton = 'Close';
  SAddCaption = 'Add Password';
  SAddIntro = 'The new password opens the notebook like the others.';
  SDefaultName = 'Password %d';
  SAuthLabel = 'A Current Password of the Notebook:';
  SChangeCaption = 'Change Password';
  SChangeIntro = 'Type the password you want to change and the new one. The other ' +
    'passwords stay as they are.';
  SChangeCurrentLabel = 'The Password to Change:';
  SRemoveCaption = 'Remove Password';
  SConfirmRemove = 'Remove the password "%s"? It will no longer open the notebook.' +
    LineEnding + LineEnding +
    'Backups made before now still open with it. If it may have leaked, also use ' +
    'Change Master Key and delete the old backups.';
  SConfirmRemoveInUse = 'You opened the notebook with this password.';
  SRemoveIntro = 'Removing "%s". Type a password of the notebook (it may be this one).';
  SRecoveryCaption = 'Generate Recovery Key';
  SRecoveryIntro = 'A recovery key is a long random key that opens the notebook like a ' +
    'password. Write it down and keep it somewhere safe: it is the only way in if you ' +
    'forget every password. It is shown only once.';
  SRekeyCaption = 'Change Master Key';
  SAdded = 'Password "%s" added.';
  SChanged = 'The password "%s" was changed.';
  SRemoved = 'Password "%s" removed.';
  SRecoveryAdded = 'Recovery key added.';
  SRekeyed = 'The master key was changed and the whole notebook re-encrypted.';
  SRekeyedNoRecovery = 'The master key was changed and the whole notebook re-encrypted. ' +
    'The notebook has no recovery key now; you can generate a new one.';
  SWrongPassword = 'Wrong password. Nothing was changed.';
  SWorking = 'Working...';
  SKeyCaption = 'Recovery Key';
  SKeyText = 'Write this key down now, on paper, and keep it somewhere safe. It is not ' +
    'shown again and it is not saved anywhere outside the notebook.';
  SKeyCopyWarning = 'Copy puts the key on the clipboard, where other programs can read it.';
  SCopyButton = 'Copy';
  SWroteItButton = 'I Wrote It Down';
  SRekeyIntro = 'A new master key is made and the whole notebook is re-encrypted with it. ' +
    'Use it when a password may have leaked or after removing the password of someone ' +
    'who had access to the file.';
  SRekeyRows = 'Type the password of each entry to keep. Entries left empty are removed.';
  SRekeyBackups = 'Backups made before now still open with the old passwords: delete them ' +
    'if a password leaked.';
  SRekeyRowLabel = '%s (%s):';
  SRekeyButtonOk = 'Change Master Key';
  SCancelButton = 'Cancel';
  SRekeyNeedOne = 'Type the password of at least one entry to keep.';

type
  TPasswordsForm = class(TForm)
  private
    FSession: TSession;
    FList: TListView;
    FInfo: TLabel;
    FAddButton, FChangeButton, FRemoveButton, FRecoveryButton: TButton;
    FRekeyed: Boolean;
    procedure LoadList;
    procedure UpdateButtons;
    function SelectedSlot: Integer;
    function KindText(SlotId: Integer): string;
    procedure ShowInfo(const Msg: string);
    procedure ShowFailure(E: Exception);
    procedure BeginWork;
    procedure EndWork;
    procedure ListSelectItem(Sender: TObject; Item: TListItem; Selected: Boolean);
    procedure AddClick(Sender: TObject);
    procedure ChangeClick(Sender: TObject);
    procedure RemoveClick(Sender: TObject);
    procedure RecoveryClick(Sender: TObject);
    procedure RekeyClick(Sender: TObject);
  public
    constructor CreateFor(ASession: TSession);
  end;

  { Shows a new recovery key once (no printing: the spooler writes to disk). }
  TRecoveryKeyForm = class(TForm)
  private
    FKeyEdit: TEdit;
    procedure CopyClick(Sender: TObject);
  public
    constructor CreateFor(const AKey: string);
  end;

  { One password field per entry; empty = the entry is removed. }
  TRekeyForm = class(TForm)
  private
    FSession: TSession;
    FIds: array of Integer;
    FEdits: array of TEdit;
    FError: TLabel;
    FKeep: TSlotPasswordArray;
    procedure OkClick(Sender: TObject);
  public
    constructor CreateFor(ASession: TSession);
    destructor Destroy; override;
  end;

procedure WipeKeep(var Keep: TSlotPasswordArray);
var
  I: Integer;
begin
  for I := 0 to High(Keep) do
    Wipe(Keep[I].Password);
  Keep := nil;
end;

{ TPasswordsForm }

constructor TPasswordsForm.CreateFor(ASession: TSession);
var
  Intro: TLabel;
  Buttons, Bottom: TPanel;
  CloseButton: TButton;

  function AddButton(AParent: TWinControl; const ACaption: string;
    AOnClick: TNotifyEvent): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := AParent;
    Result.AutoSize := True;
    Result.Caption := ACaption;
    Result.OnClick := AOnClick;
  end;

  procedure AddColumn(const ACaption: string; AWidth: Integer);
  begin
    with FList.Columns.Add do
    begin
      Caption := ACaption;
      Width := AWidth;
    end;
  end;

begin
  inherited CreateNew(nil);
  FSession := ASession;
  Caption := SPasswordsCaption;
  BorderStyle := bsSizeable;
  BorderIcons := [biSystemMenu];
  Position := poMainFormCenter;
  Width := 640;
  Height := 400;
  Constraints.MinWidth := 560;
  Constraints.MinHeight := 320;
  BorderWidth := 8;

  Intro := TLabel.Create(Self);
  Intro.Parent := Self;
  Intro.Align := alTop;
  Intro.WordWrap := True;
  Intro.Caption := SIntro;
  Intro.BorderSpacing.Bottom := 6;

  Bottom := TPanel.Create(Self);
  Bottom.Parent := Self;
  Bottom.Align := alBottom;
  Bottom.BevelOuter := bvNone;
  Bottom.AutoSize := True;
  Bottom.BorderSpacing.Top := 8;
  CloseButton := AddButton(Bottom, SCloseButton, nil);
  CloseButton.Align := alRight;
  CloseButton.Cancel := True;
  CloseButton.ModalResult := mrCancel;
  FInfo := TLabel.Create(Self);
  FInfo.Parent := Bottom;
  FInfo.Align := alClient;
  FInfo.Layout := tlCenter;
  FInfo.WordWrap := True;
  FInfo.Caption := '';

  Buttons := TPanel.Create(Self);
  Buttons.Parent := Self;
  Buttons.Align := alBottom;
  Buttons.BevelOuter := bvNone;
  Buttons.AutoSize := True;
  Buttons.BorderSpacing.Top := 8;
  Buttons.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Buttons.ChildSizing.ControlsPerLine := 3;
  Buttons.ChildSizing.HorizontalSpacing := 6;
  Buttons.ChildSizing.VerticalSpacing := 4;
  Buttons.ChildSizing.EnlargeHorizontal := crsHomogenousChildResize;
  FAddButton := AddButton(Buttons, SAddButton, @AddClick);
  FChangeButton := AddButton(Buttons, SChangeButton, @ChangeClick);
  FRemoveButton := AddButton(Buttons, SRemoveButton, @RemoveClick);
  FRecoveryButton := AddButton(Buttons, SRecoveryButton, @RecoveryClick);
  AddButton(Buttons, SRekeyButton, @RekeyClick);

  FList := TListView.Create(Self);
  FList.Parent := Self;
  FList.Align := alClient;
  FList.ViewStyle := vsReport;
  FList.ReadOnly := True;
  FList.RowSelect := True;
  FList.HideSelection := False;
  AddColumn(SColName, 260);
  AddColumn(SColKind, 140);
  AddColumn(SColUse, 140);
  FList.OnSelectItem := @ListSelectItem;

  LoadList;
  ActiveControl := FList;
end;

function TPasswordsForm.KindText(SlotId: Integer): string;
begin
  if FSession.Vault.SlotKind(SlotId) = SlotKindRecovery then
    Result := SKindRecovery
  else
    Result := SKindPassword;
end;

procedure TPasswordsForm.LoadList;
var
  Ids: TSlotIdArray;
  Item: TListItem;
  I: Integer;
begin
  FList.Items.BeginUpdate;
  try
    FList.Items.Clear;
    Ids := FSession.Vault.SlotIds;
    for I := 0 to High(Ids) do
    begin
      Item := FList.Items.Add;
      Item.Caption := FSession.Vault.SlotLabel(Ids[I]);
      Item.SubItems.Add(KindText(Ids[I]));
      if Ids[I] = FSession.Vault.CurrentSlotId then
        Item.SubItems.Add(SInUse)
      else
        Item.SubItems.Add('');
      Item.Data := Pointer(PtrInt(Ids[I]));
    end;
  finally
    FList.Items.EndUpdate;
  end;
  UpdateButtons;
end;

function TPasswordsForm.SelectedSlot: Integer;
begin
  if FList.Selected = nil then
    Result := 0
  else
    Result := PtrInt(FList.Selected.Data);
end;

procedure TPasswordsForm.UpdateButtons;
var
  Count: Integer;
begin
  Count := FList.Items.Count;
  FAddButton.Enabled := Count < MaxKeySlots;
  FRecoveryButton.Enabled := Count < MaxKeySlots;
  FRemoveButton.Enabled := (SelectedSlot > 0) and (Count > 1);
  FChangeButton.Enabled := True;
end;

procedure TPasswordsForm.ListSelectItem(Sender: TObject; Item: TListItem;
  Selected: Boolean);
begin
  UpdateButtons;
end;

procedure TPasswordsForm.ShowInfo(const Msg: string);
begin
  FInfo.Font.Color := clWindowText;
  FInfo.Caption := Msg;
end;

procedure TPasswordsForm.ShowFailure(E: Exception);
begin
  FInfo.Font.Color := $0000C0;
  if E is EVaultWrongPassword then
    FInfo.Caption := SWrongPassword
  else
    FInfo.Caption := E.Message;
end;

procedure TPasswordsForm.BeginWork;
begin
  FInfo.Font.Color := clWindowText;
  FInfo.Caption := SWorking;
  Screen.Cursor := crHourGlass;
  Application.ProcessMessages;
end;

procedure TPasswordsForm.EndWork;
begin
  Screen.Cursor := crDefault;
end;

procedure TPasswordsForm.AddClick(Sender: TObject);
var
  NewName: string;
  Auth, NewPassword: TBytes;
begin
  NewName := Format(SDefaultName, [FList.Items.Count + 1]);
  if not AskPasswords(SAddCaption, SAddIntro, SAuthLabel, [pfName, pfCurrent, pfNew],
    NewName, Auth, NewPassword) then
    Exit;
  try
    BeginWork;
    try
      FSession.AddSlot(Auth, NewPassword, NewName, CalibrateKdf(1000));
    finally
      EndWork;
    end;
    LoadList;
    ShowInfo(Format(SAdded, [NewName]));
  except
    on E: Exception do
      ShowFailure(E);
  end;
  Wipe(Auth);
  Wipe(NewPassword);
end;

procedure TPasswordsForm.ChangeClick(Sender: TObject);
var
  Unused: string;
  Current, NewPassword: TBytes;
  SlotId: Integer;
begin
  Unused := '';
  if not AskPasswords(SChangeCaption, SChangeIntro, SChangeCurrentLabel,
    [pfCurrent, pfNew], Unused, Current, NewPassword) then
    Exit;
  try
    BeginWork;
    try
      SlotId := FSession.ChangePassword(Current, NewPassword, CalibrateKdf(1000));
    finally
      EndWork;
    end;
    LoadList;
    ShowInfo(Format(SChanged, [FSession.Vault.SlotLabel(SlotId)]));
  except
    on E: Exception do
      ShowFailure(E);
  end;
  Wipe(Current);
  Wipe(NewPassword);
end;

procedure TPasswordsForm.RemoveClick(Sender: TObject);
var
  SlotId: Integer;
  SlotName, Question, Unused: string;
  Auth, Nothing: TBytes;
begin
  SlotId := SelectedSlot;
  if SlotId <= 0 then
    Exit;
  SlotName := FSession.Vault.SlotLabel(SlotId);
  Question := Format(SConfirmRemove, [SlotName]);
  if SlotId = FSession.Vault.CurrentSlotId then
    Question := SConfirmRemoveInUse + LineEnding + LineEnding + Question;
  if MessageDlg(SRemoveCaption, Question, mtWarning, [mbYes, mbNo], 0) <> mrYes then
    Exit;
  Unused := '';
  if not AskPasswords(SRemoveCaption, Format(SRemoveIntro, [SlotName]), SAuthLabel,
    [pfCurrent], Unused, Auth, Nothing) then
    Exit;
  try
    BeginWork;
    try
      FSession.RemoveSlot(SlotId, Auth);
    finally
      EndWork;
    end;
    LoadList;
    ShowInfo(Format(SRemoved, [SlotName]));
  except
    on E: Exception do
      ShowFailure(E);
  end;
  Wipe(Auth);
end;

procedure TPasswordsForm.RecoveryClick(Sender: TObject);
var
  Unused, KeyText: string;
  Auth, Nothing, Key: TBytes;
  KeyForm: TRecoveryKeyForm;
begin
  Unused := '';
  if not AskPasswords(SRecoveryCaption, SRecoveryIntro, SAuthLabel, [pfCurrent],
    Unused, Auth, Nothing) then
    Exit;
  Key := nil;
  try
    try
      BeginWork;
      try
        FSession.AddRecoveryKey(Auth, CalibrateKdf(1000), Key);
      finally
        EndWork;
      end;
    except
      on E: Exception do
      begin
        ShowFailure(E);
        Exit;
      end;
    end;
    LoadList;
    ShowInfo(SRecoveryAdded);
    KeyText := '';
    SetString(KeyText, PAnsiChar(@Key[0]), Length(Key));
    KeyForm := TRecoveryKeyForm.CreateFor(KeyText);
    try
      KeyForm.ShowModal;
      KeyForm.FKeyEdit.Text := '';
    finally
      KeyForm.Free;
    end;
    // Best effort: our copy of the text is overwritten (rule 5).
    if Length(KeyText) > 0 then
    begin
      UniqueString(KeyText);
      FillChar(KeyText[1], Length(KeyText), 0);
    end;
  finally
    Wipe(Key);
    Wipe(Auth);
  end;
end;

procedure TPasswordsForm.RekeyClick(Sender: TObject);
var
  RekeyForm: TRekeyForm;
  Keep: TSlotPasswordArray;
  Ids: TSlotIdArray;
  I: Integer;
  HasRecovery: Boolean;
begin
  Keep := nil;
  RekeyForm := TRekeyForm.CreateFor(FSession);
  try
    if RekeyForm.ShowModal <> mrOK then
      Exit;
    // Hand the passwords over; the form no longer holds them.
    Keep := RekeyForm.FKeep;
    RekeyForm.FKeep := nil;
  finally
    RekeyForm.Free;
  end;
  try
    try
      BeginWork;
      try
        FSession.Rekey(Keep, CalibrateKdf(1000));
      finally
        EndWork;
      end;
    except
      on E: Exception do
      begin
        ShowFailure(E);
        Exit;
      end;
    end;
    FRekeyed := True;
    LoadList;
    HasRecovery := False;
    Ids := FSession.Vault.SlotIds;
    for I := 0 to High(Ids) do
      if FSession.Vault.SlotKind(Ids[I]) = SlotKindRecovery then
        HasRecovery := True;
    if HasRecovery then
      ShowInfo(SRekeyed)
    else
      ShowInfo(SRekeyedNoRecovery);
  finally
    WipeKeep(Keep);
  end;
end;

{ TRecoveryKeyForm }

constructor TRecoveryKeyForm.CreateFor(const AKey: string);
var
  Explanation, Warning: TLabel;
  Buttons: TPanel;
  CopyButton, DoneButton: TButton;
begin
  inherited CreateNew(nil);
  Caption := SKeyCaption;
  BorderStyle := bsDialog;
  Position := poMainFormCenter;
  AutoSize := True;
  BorderWidth := 12;
  Constraints.MinWidth := 480;
  Constraints.MaxWidth := 600;

  Explanation := TLabel.Create(Self);
  Explanation.Parent := Self;
  Explanation.Align := alTop;
  Explanation.Top := 0;
  Explanation.WordWrap := True;
  Explanation.Caption := SKeyText;

  FKeyEdit := TEdit.Create(Self);
  FKeyEdit.Parent := Self;
  FKeyEdit.Align := alTop;
  FKeyEdit.Top := 100;
  FKeyEdit.BorderSpacing.Top := 10;
  FKeyEdit.BorderSpacing.Bottom := 10;
  FKeyEdit.ReadOnly := True;
  FKeyEdit.Font.Name := 'Consolas';
  FKeyEdit.Font.Size := 14;
  FKeyEdit.Alignment := taCenter;
  FKeyEdit.Text := AKey;

  Warning := TLabel.Create(Self);
  Warning.Parent := Self;
  Warning.Align := alTop;
  Warning.Top := 200;
  Warning.WordWrap := True;
  Warning.Caption := SKeyCopyWarning;

  Buttons := TPanel.Create(Self);
  Buttons.Parent := Self;
  Buttons.Align := alTop;
  Buttons.Top := 300;
  Buttons.BevelOuter := bvNone;
  Buttons.AutoSize := True;
  Buttons.BorderSpacing.Top := 12;
  Buttons.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Buttons.ChildSizing.ControlsPerLine := 2;
  Buttons.ChildSizing.HorizontalSpacing := 6;
  CopyButton := TButton.Create(Self);
  CopyButton.Parent := Buttons;
  CopyButton.AutoSize := True;
  CopyButton.Caption := SCopyButton;
  CopyButton.OnClick := @CopyClick;
  DoneButton := TButton.Create(Self);
  DoneButton.Parent := Buttons;
  DoneButton.AutoSize := True;
  DoneButton.Caption := SWroteItButton;
  DoneButton.Default := True;
  DoneButton.Cancel := True;
  DoneButton.ModalResult := mrOK;
  ActiveControl := DoneButton;
end;

procedure TRecoveryKeyForm.CopyClick(Sender: TObject);
begin
  Clipboard.AsText := FKeyEdit.Text;
end;

{ TRekeyForm }

constructor TRekeyForm.CreateFor(ASession: TSession);
var
  Ids: TSlotIdArray;
  I, NextTop: Integer;
  Row: TLabel;
  Buttons: TPanel;
  OkButton, CancelButton: TButton;
  KindName: string;

  function AddText(const ACaption: string): TLabel;
  begin
    Result := TLabel.Create(Self);
    Result.Parent := Self;
    Result.Align := alTop;
    Inc(NextTop, 10);
    Result.Top := NextTop;
    Result.WordWrap := True;
    Result.Caption := ACaption;
    Result.BorderSpacing.Top := 8;
  end;

begin
  inherited CreateNew(nil);
  FSession := ASession;
  Caption := SRekeyCaption;
  BorderStyle := bsDialog;
  Position := poMainFormCenter;
  AutoSize := True;
  BorderWidth := 12;
  Constraints.MinWidth := 480;
  Constraints.MaxWidth := 600;
  NextTop := 0;

  AddText(SRekeyIntro).BorderSpacing.Top := 0;
  AddText(SRekeyBackups);
  AddText(SRekeyRows);

  Ids := ASession.Vault.SlotIds;
  SetLength(FIds, Length(Ids));
  SetLength(FEdits, Length(Ids));
  for I := 0 to High(Ids) do
  begin
    FIds[I] := Ids[I];
    if ASession.Vault.SlotKind(Ids[I]) = SlotKindRecovery then
      KindName := SKindRecovery
    else
      KindName := SKindPassword;
    Row := AddText(Format(SRekeyRowLabel, [ASession.Vault.SlotLabel(Ids[I]), KindName]));
    Row.BorderSpacing.Top := 10;
    FEdits[I] := TEdit.Create(Self);
    FEdits[I].Parent := Self;
    FEdits[I].Align := alTop;
    Inc(NextTop, 10);
    FEdits[I].Top := NextTop;
    FEdits[I].PasswordChar := '*';
    FEdits[I].BorderSpacing.Top := 2;
  end;

  FError := AddText('');
  FError.Font.Color := $0000C0;

  Buttons := TPanel.Create(Self);
  Buttons.Parent := Self;
  Buttons.Align := alTop;
  Inc(NextTop, 10);
  Buttons.Top := NextTop;
  Buttons.BevelOuter := bvNone;
  Buttons.AutoSize := True;
  Buttons.BorderSpacing.Top := 8;
  Buttons.ChildSizing.Layout := cclLeftToRightThenTopToBottom;
  Buttons.ChildSizing.ControlsPerLine := 2;
  Buttons.ChildSizing.HorizontalSpacing := 6;
  OkButton := TButton.Create(Self);
  OkButton.Parent := Buttons;
  OkButton.AutoSize := True;
  OkButton.Caption := SRekeyButtonOk;
  OkButton.Default := True;
  OkButton.OnClick := @OkClick;
  CancelButton := TButton.Create(Self);
  CancelButton.Parent := Buttons;
  CancelButton.AutoSize := True;
  CancelButton.Constraints.MinWidth := 75;
  CancelButton.Caption := SCancelButton;
  CancelButton.Cancel := True;
  CancelButton.ModalResult := mrCancel;
  if Length(FEdits) > 0 then
    ActiveControl := FEdits[0];
end;

destructor TRekeyForm.Destroy;
begin
  WipeKeep(FKeep);
  inherited Destroy;
end;

procedure TRekeyForm.OkClick(Sender: TObject);
var
  I, N: Integer;
begin
  FError.Caption := '';
  N := 0;
  for I := 0 to High(FEdits) do
    if FEdits[I].Text <> '' then
      Inc(N);
  if N = 0 then
  begin
    FError.Caption := SRekeyNeedOne;
    Exit;
  end;
  WipeKeep(FKeep);
  SetLength(FKeep, N);
  N := 0;
  for I := 0 to High(FEdits) do
    if FEdits[I].Text <> '' then
    begin
      FKeep[N].SlotId := FIds[I];
      FKeep[N].Password := TakePassword(FEdits[I]);
      Inc(N);
    end;
  ModalResult := mrOK;
end;

{ Entry point }

procedure ShowPasswordsDialog(Session: TSession; out Rekeyed: Boolean);
var
  Form: TPasswordsForm;
begin
  Rekeyed := False;
  Form := TPasswordsForm.CreateFor(Session);
  try
    Form.ShowModal;
    Rekeyed := Form.FRekeyed;
  finally
    Form.Free;
  end;
end;

end.
