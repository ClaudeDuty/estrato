program estrato;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads, clocale,  // clocale: dates in the format of the system
  {$ENDIF}
  {$IFDEF WINDOWS}
  Windows,
  {$ENDIF}
  Interfaces, // this includes the LCL widgetset
  SysUtils, Forms, LCLTranslator, uSettings, uMainForm;

{$R *.res}

var
  Settings: TSettings;
  {$IFDEF WINDOWS}
  InstanceMutex: THandle;
  {$ENDIF}

begin
  {$IFDEF WINDOWS}
  // Decision AG: one instance. A second start brings the first to the front.
  ShowInstanceMessage := RegisterWindowMessage('Estrato.ShowInstance');
  InstanceMutex := CreateMutex(nil, False, 'Local\Estrato.SingleInstance');
  if (InstanceMutex <> 0) and (GetLastError = ERROR_ALREADY_EXISTS) then
  begin
    PostMessage(HWND_BROADCAST, ShowInstanceMessage, 0, 0);
    Exit;
  end;
  {$ENDIF}

  {$IFDEF UNIX}
  // clocale gives the short time the seconds of the long one.
  DefaultFormatSettings.ShortTimeFormat :=
    StringReplace(DefaultFormatSettings.ShortTimeFormat, ':ss', '', []);
  {$ENDIF}

  // RF60: the language chosen in Preferences, or the system's when empty.
  Settings := TSettings.Create(TSettings.DefaultFileName);
  try
    Settings.Load;
    SetDefaultLang(Settings.Language, 'languages');
  finally
    Settings.Free;
  end;

  RequireDerivedFormResource := True;
  Application.Title := 'Estrato';
  Application.Scaled := True;
  {$PUSH}{$WARN 5044 OFF}
  Application.MainFormOnTaskbar := True;
  {$POP}
  Application.Initialize;
  Application.CreateForm(TMainForm, MainForm);
  Application.Run;
end.
