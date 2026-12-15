unit uTestUiSupport;

{ Tests for the non-visual units the interface relies on:
  uPasswordStrength (RF01) and uSettings (decision AJ). }

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  SysUtils, fpcunit, testregistry, uBytes, uPasswordStrength, uSettings,
  uTestHelpers;

type
  TPasswordStrengthTest = class(TTestCase)
  private
    function Strength(const S: string): TPasswordStrength;
  published
    procedure TestEmptyAndCommonAreVeryWeak;
    procedure TestRepeatsAndRunsAreWeak;
    procedure TestShortSimpleIsWeak;
    procedure TestPassphraseIsStrong;
    procedure TestRandomIsVeryStrong;
    procedure TestAccentsCount;
    procedure TestLongerIsNotWorse;
  end;

  TSettingsTest = class(TTestCase)
  private
    FPath: string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestDefaultsWithoutFile;
    procedure TestSaveAndLoad;
    procedure TestZoomIsClamped;
    procedure TestNothingSensitiveIsWritten;
  end;

implementation

function TPasswordStrengthTest.Strength(const S: string): TPasswordStrength;
var
  Bits: Double;
begin
  Result := EstimatePasswordStrength(StringToUtf8(S), Bits);
end;

procedure TPasswordStrengthTest.TestEmptyAndCommonAreVeryWeak;
begin
  AssertTrue('Empty', Strength('') = psVeryWeak);
  AssertTrue('password', Strength('password') = psVeryWeak);
  AssertTrue('Password (case ignored)', Strength('Password') = psVeryWeak);
  AssertTrue('123456', Strength('123456') = psVeryWeak);
  AssertTrue('Senha123', Strength('Senha123') = psVeryWeak);
end;

procedure TPasswordStrengthTest.TestRepeatsAndRunsAreWeak;
begin
  AssertTrue('Repeated letter', Strength('aaaaaaaaaaaaaaaaaaaa') <= psWeak);
  AssertTrue('Alphabet run', Strength('abcdefghijkl') <= psWeak);
  AssertTrue('Digit run', Strength('1234567890') <= psWeak);
end;

procedure TPasswordStrengthTest.TestShortSimpleIsWeak;
begin
  AssertTrue('hunter2', Strength('hunter2') <= psWeak);
end;

procedure TPasswordStrengthTest.TestPassphraseIsStrong;
begin
  AssertTrue('Four-word passphrase', Strength('correct horse battery staple') >= psStrong);
end;

procedure TPasswordStrengthTest.TestRandomIsVeryStrong;
begin
  AssertTrue('Random mixed 20', Strength('k9#Qv!2mZ@x7Lp$4Wn&B') = psVeryStrong);
end;

procedure TPasswordStrengthTest.TestAccentsCount;
begin
  AssertTrue('Accented passphrase', Strength('Pão-de-açúcar no inverno 2026!') >= psStrong);
end;

procedure TPasswordStrengthTest.TestLongerIsNotWorse;
begin
  AssertTrue('Adding words never lowers the estimate',
    Strength('maple river') <= Strength('maple river lantern quietly'));
end;

{ TSettingsTest }

procedure TSettingsTest.SetUp;
begin
  FPath := ChangeFileExt(TempNotebookPath, '.ini');
end;

procedure TSettingsTest.TearDown;
begin
  DeleteFile(FPath);
end;

procedure TSettingsTest.TestDefaultsWithoutFile;
var
  S: TSettings;
begin
  S := TSettings.Create(FPath);
  try
    S.Load;
    AssertEquals('Zoom', DefaultZoom, S.Zoom);
    AssertEquals('Lock after (decision AL)', 10, S.LockAfterMinutes);
    AssertTrue('Lock on minimize', S.LockOnMinimize);
    AssertTrue('Lock on suspend', S.LockOnSuspend);
    AssertFalse('Close to tray', S.CloseToTray);
    AssertEquals('Minimize to tray: on Windows only (decisions BD and CX)',
      {$IFDEF WINDOWS}True{$ELSE}False{$ENDIF}, S.MinimizeToTray);
    AssertTrue('Lock on close to tray (decision BF)', S.LockOnCloseToTray);
    AssertEquals('No last notebook', '', S.LastNotebook);
    AssertTrue('Confirm tree moves (decision AY)', S.ConfirmTreeMoves);
    AssertTrue('Remember search terms (decision BU)', S.RememberSearchTerms);
    AssertEquals('Backup folder: next to the notebook (decision CR)', '', S.BackupFolder);
    AssertEquals('Backup every 100 versions (decision CQ)', 100, S.BackupEvery);
    AssertEquals('Keep 10 backups (decision CS)', 10, S.BackupKeep);
    AssertEquals('Tree font: system default (decision AV)', 0, S.TreeFontSize);
  finally
    S.Free;
  end;
end;

procedure TSettingsTest.TestSaveAndLoad;
var
  S: TSettings;
begin
  S := TSettings.Create(FPath);
  try
    S.LastNotebook := 'C:\Notas\Pessoal.estrato';
    S.WindowWidth := 1024;
    S.Zoom := 130;
    S.LockAfterMinutes := 3;
    S.CloseToTray := True;
    S.Language := 'pt_BR';
    S.ConfirmTreeMoves := False;
    S.RememberSearchTerms := False;
    S.MinimizeToTray := False;
    S.LockOnCloseToTray := False;
    S.BackupFolder := 'D:\Cópias';
    S.BackupEvery := 25;
    S.BackupKeep := 0;
    S.TreeFontSize := 12;
    S.Save;
  finally
    S.Free;
  end;
  S := TSettings.Create(FPath);
  try
    S.Load;
    AssertEquals('Last notebook', 'C:\Notas\Pessoal.estrato', S.LastNotebook);
    AssertEquals('Width', 1024, S.WindowWidth);
    AssertEquals('Zoom', 130, S.Zoom);
    AssertEquals('Lock after', 3, S.LockAfterMinutes);
    AssertTrue('Close to tray', S.CloseToTray);
    AssertEquals('Language', 'pt_BR', S.Language);
    AssertFalse('Confirm tree moves', S.ConfirmTreeMoves);
    AssertFalse('Remember search terms', S.RememberSearchTerms);
    AssertFalse('Minimize to tray', S.MinimizeToTray);
    AssertFalse('Lock on close to tray', S.LockOnCloseToTray);
    AssertEquals('Backup folder', 'D:\Cópias', S.BackupFolder);
    AssertEquals('Backup every', 25, S.BackupEvery);
    AssertEquals('Keep all backups', 0, S.BackupKeep);
    AssertEquals('Tree font size', 12, S.TreeFontSize);
  finally
    S.Free;
  end;
end;

procedure TSettingsTest.TestZoomIsClamped;
var
  S: TSettings;
begin
  S := TSettings.Create(FPath);
  try
    S.Zoom := 9999;
    S.Save;
    S.Load;
    AssertEquals('Clamped to the maximum', MaxZoom, S.Zoom);
  finally
    S.Free;
  end;
end;

procedure TSettingsTest.TestNothingSensitiveIsWritten;
var
  S: TSettings;
  Text: string;
begin
  S := TSettings.Create(FPath);
  try
    S.LastNotebook := 'C:\Notas\Pessoal.estrato';
    S.Save;
  finally
    S.Free;
  end;
  Text := LowerCase(BytesToAscii(ReadFileBytes(FPath)));
  AssertEquals('No password key', 0, Pos('password', Text));
  AssertEquals('No title key', 0, Pos('title', Text));
end;

initialization
  RegisterTest(TPasswordStrengthTest);
  RegisterTest(TSettingsTest);

end.
