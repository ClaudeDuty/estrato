unit uConsoleIO;

{ Console helpers for estrato-cli.

  Passwords (decision AC) are read straight into bytes: from the console
  without echo, or one line from stdin when it is a pipe. Never from the
  command line or the environment, which other programs and the shell
  history can see. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

{ UTF-8 output on the Windows console. Call once at start. }
procedure SetupConsole;
{ Prompts on stdout and reads a password as UTF-8 bytes (no echo on a
  console). The caller wipes the result. }
function ReadPassword(const Prompt: string): TBytes;
{ Reads one visible line (labels, confirmations). }
function ReadVisibleLine(const Prompt: string): string;
{ All of stdin as bytes (for --from -). }
function ReadAllStdin: TBytes;
{ Command-line arguments as UTF-8, like ParamCount/ParamStr. On Windows
  ParamStr goes through the ANSI code page and loses accents; these read
  the UTF-16 command line instead. }
function ArgCount: Integer;
function ArgStr(Index: Integer): string;

implementation

uses
  {$IFDEF WINDOWS}
  Windows,
  {$ENDIF}
  {$IFDEF UNIX}
  termio,
  {$ENDIF}
  Classes;

var
  CachedArgs: array of string;
  ArgsLoaded: Boolean = False;

{$IFDEF WINDOWS}
function CommandLineToArgvW(lpCmdLine: PWideChar; out pNumArgs: Integer): PPWideChar;
  stdcall; external 'shell32.dll' name 'CommandLineToArgvW';
{$ENDIF}

procedure LoadArgs;
var
  {$IFDEF WINDOWS}
  List: PPWideChar;
  {$ENDIF}
  N, I: Integer;
begin
  if ArgsLoaded then
    Exit;
  ArgsLoaded := True;
  {$IFDEF WINDOWS}
  List := CommandLineToArgvW(GetCommandLineW, N);
  if List <> nil then
  begin
    SetLength(CachedArgs, N);
    for I := 0 to N - 1 do
      CachedArgs[I] := string(UTF8Encode(UnicodeString(List[I])));
    LocalFree(HLOCAL(List));
    Exit;
  end;
  {$ENDIF}
  N := ParamCount + 1;
  SetLength(CachedArgs, N);
  for I := 0 to N - 1 do
    CachedArgs[I] := ParamStr(I);
end;

function ArgCount: Integer;
begin
  LoadArgs;
  Result := Length(CachedArgs) - 1;
end;

function ArgStr(Index: Integer): string;
begin
  LoadArgs;
  if (Index < 0) or (Index >= Length(CachedArgs)) then
    Result := ''
  else
    Result := CachedArgs[Index];
end;

procedure SetupConsole;
begin
  {$IFDEF WINDOWS}
  SetConsoleOutputCP(CP_UTF8);
  {$ENDIF}
  SetTextCodePage(Output, CP_UTF8);
  SetTextCodePage(ErrOutput, CP_UTF8);
end;

{ One line from stdin as raw bytes, without the line break. }
function ReadStdinLineBytes: TBytes;
var
  Handle: THandle;
  B: Byte;
  N: Integer;
begin
  Result := nil;
  N := 0;
  Handle := StdInputHandle;
  while FileRead(Handle, B, 1) = 1 do
  begin
    if B = 10 then
      Break;
    if B = 13 then
      Continue;
    SetLength(Result, N + 1);
    Result[N] := B;
    Inc(N);
  end;
end;

{ One line typed at the prompt, as UTF-8 bytes. Echo off for passwords. }
function ReadLineBytes(const Prompt: string; Echo: Boolean): TBytes;
{$IFDEF WINDOWS}
var
  Handle: THandle;
  Mode, CharsRead: DWORD;
  Buffer: array[0..1023] of WideChar;
  Len, Written: Integer;
{$ENDIF}
{$IFDEF UNIX}
var
  OldMode, NewMode: Termios;
{$ENDIF}
begin
  Write(Prompt);
  Flush(Output);
  Result := nil;
  {$IFDEF WINDOWS}
  Handle := GetStdHandle(STD_INPUT_HANDLE);
  if GetConsoleMode(Handle, Mode) then
  begin
    if not Echo then
      SetConsoleMode(Handle, Mode and not ENABLE_ECHO_INPUT);
    try
      CharsRead := 0;
      ReadConsoleW(Handle, @Buffer[0], Length(Buffer), CharsRead, nil);
    finally
      SetConsoleMode(Handle, Mode);
      if not Echo then
        WriteLn;
    end;
    Len := CharsRead;
    while (Len > 0) and ((Buffer[Len - 1] = #13) or (Buffer[Len - 1] = #10)) do
      Dec(Len);
    // UTF-16 -> UTF-8 straight into a byte buffer (no string in between).
    SetLength(Result, Len * 3 + 1);
    FillChar(Result[0], Length(Result), 0);
    if Len > 0 then
      UnicodeToUtf8(PChar(@Result[0]), Length(Result), @Buffer[0], Len);
    Written := 0;
    while (Written < Length(Result)) and (Result[Written] <> 0) do
      Inc(Written);
    FillChar(Buffer, SizeOf(Buffer), 0);
    if Written < Length(Result) then
      FillChar(Result[Written], Length(Result) - Written, 0);
    SetLength(Result, Written);
    Exit;
  end;
  {$ENDIF}
  {$IFDEF UNIX}
  // A terminal: the line is read as bytes too, with the echo off.
  if (not Echo) and (IsATTY(StdInputHandle) = 1) and
    (TCGetAttr(StdInputHandle, OldMode) = 0) then
  begin
    NewMode := OldMode;
    NewMode.c_lflag := NewMode.c_lflag and not termio.ECHO;
    TCSetAttr(StdInputHandle, TCSANOW, NewMode);
    try
      Result := ReadStdinLineBytes;
    finally
      TCSetAttr(StdInputHandle, TCSANOW, OldMode);
      WriteLn;
    end;
    Exit;
  end;
  {$ENDIF}
  // Not a console (a pipe): one line, as bytes.
  Result := ReadStdinLineBytes;
  if not Echo then
    WriteLn;
end;

function ReadPassword(const Prompt: string): TBytes;
begin
  Result := ReadLineBytes(Prompt, False);
end;

function ReadVisibleLine(const Prompt: string): string;
var
  B: TBytes;
  U: UTF8String;
begin
  B := ReadLineBytes(Prompt, True);
  U := '';
  SetLength(U, Length(B));
  if Length(B) > 0 then
    Move(B[0], U[1], Length(B));
  Result := string(U);
end;

function ReadAllStdin: TBytes;
var
  Input: THandleStream;
  Chunk: array[0..65535] of Byte;
  N, Total: Integer;
begin
  Result := nil;
  Total := 0;
  Input := THandleStream.Create(StdInputHandle);
  try
    repeat
      N := Input.Read(Chunk[0], SizeOf(Chunk));
      if N > 0 then
      begin
        SetLength(Result, Total + N);
        Move(Chunk[0], Result[Total], N);
        Inc(Total, N);
      end;
    until N <= 0;
  finally
    Input.Free;
  end;
end;

end.
