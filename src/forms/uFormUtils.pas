unit uFormUtils;

{ Small helpers shared by the forms. No business logic. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, StdCtrls, Controls, Forms;

{ Takes the password typed in Edit as UTF-8 bytes and clears the field.
  The LCL keeps text in strings, so this is best effort: our own copy of the
  string is overwritten with zeros and the edit emptied (CONTRIBUTING.md, rule 5;
  known limit). The caller wipes the result. }
function TakePassword(Edit: TCustomEdit): TBytes;

{ UTF-8 bytes of the edit's text without clearing it (strength meter). }
function PeekPassword(Edit: TCustomEdit): TBytes;

{ Folder of the executable, with the trailing delimiter: where the open and
  save dialogs start. }
function AppFolder: string;

{ Selects Len characters of Memo from Start (1-based, UTF-16 positions as
  uSearch reports them) and scrolls them into view. }
procedure SelectInMemo(Memo: TCustomMemo; Start, Len: Integer);

{ Runs a slow action (Argon2id) with the hourglass cursor. }
type
  TSlowAction = procedure of object;
procedure WithBusyCursor(Action: TSlowAction);

type
  { The native edit control (decision AN) with Estrato's idea of a word.
    The window is subclassed for two things the control's word-break
    procedure cannot do well: a double click selects what is under the
    pointer (uSearch.WordAt: the word, "2702564" and not "2702564, ", or
    only the symbol clicked), and Ctrl+Left/Right, with or without Shift,
    go to the previous / next word stop (uSearch.PrevWordStop/NextWordStop,
    as in Notepad++). The word-break procedure (EM_SETWORDBREAKPROC) is
    kept for wrapping lines, which only asks whether a character is a
    blank. All of it is set each time the window is created (changing Word
    Wrap recreates it). Elsewhere than Windows, the control's own behavior
    stays. }
  TWordBreakMemo = class(TMemo)
  protected
    procedure InitializeWnd; override;
  end;

implementation

uses
  {$IFDEF WINDOWS}
  Windows,
  {$ENDIF}
  LCLType, LCLIntf, uBytes, uSearch;

const
  EM_SCROLLCARET = $00B7;  // Win32: bring the caret into view
  EM_SETWORDBREAKPROC = $00D0;
  WB_LEFT = 0;
  WB_RIGHT = 1;
  WB_ISDELIMITER = 2;

{$IFDEF WINDOWS}
{ EditWordBreakProc of the Win32 API. The control is a Unicode window, so
  the text is UTF-16 and the positions count UTF-16 units. }
function EditWordBreak(Text: PWideChar; Current, Count, Code: LongInt): LongInt; stdcall;
begin
  case Code of
    WB_LEFT: Result := WordBreakLeft(Text, Count, Current);
    WB_RIGHT: Result := WordBreakRight(Text, Count, Current);
    WB_ISDELIMITER: Result := Ord(WordBreakIsDelimiter(Text, Count, Current));
  else
    Result := 0;
  end;
end;
{$ENDIF}

{$IFDEF WINDOWS}
const
  EM_GETSEL_ = $00B0;
  EM_SETSEL_ = $00B1;
  EM_LINEINDEX_ = $00BB;
  EM_LINELENGTH_ = $00C1;
  EM_POSFROMCHAR_ = $00D6;
  EM_CHARFROMPOS_ = $00D7;
  PrevProcProp: PWideChar = 'Estrato.WordMemo.PrevProc';

{ The boundary (0..length) nearest the client point X, Y of the edit
  control Wnd, and the start of its line; False when the control cannot
  tell. }
function BoundaryAtPoint(Wnd: Windows.HWND; X, Y: Integer;
  out Index, LineStart: PtrInt): Boolean;
var
  R: Windows.LRESULT;
begin
  Index := 0;
  // Low word: the character index (only 16 bits); high word: the line
  // (16 bits too: past 65535 lines the position may be wrong).
  R := Windows.SendMessageW(Wnd, EM_CHARFROMPOS_, 0,
    Windows.LPARAM((Y and $FFFF) shl 16 or (X and $FFFF)));
  LineStart := Windows.SendMessageW(Wnd, EM_LINEINDEX_, (R shr 16) and $FFFF, 0);
  Result := LineStart >= 0;
  if not Result then
    Exit;
  // The full index from the 16 bits and the start of its line.
  Index := (LineStart and not PtrInt($FFFF)) or (R and $FFFF);
  if Index < LineStart then
    Inc(Index, $10000);
end;

{ The whole text of the control, as UTF-16. The caller wipes it. }
function ControlText(Wnd: Windows.HWND): UnicodeString;
var
  Len: Integer;
begin
  Len := Windows.GetWindowTextLengthW(Wnd);
  Result := '';
  SetLength(Result, Len);
  if Len > 0 then
    SetLength(Result, Windows.GetWindowTextW(Wnd, PWideChar(Result), Len + 1));
end;

procedure WipeWide(var S: UnicodeString);
begin
  // The note's text in our copy is wiped (best effort, as with passwords).
  if Length(S) > 0 then
  begin
    UniqueString(S);
    FillChar(S[1], Length(S) * SizeOf(WideChar), 0);
  end;
  S := '';
end;

{ Selects the word (or symbol) under the client point X, Y of the edit
  control Wnd. False when it cannot tell, and the control does as usual. }
function SelectWordAtPoint(Wnd: Windows.HWND; X, Y: Integer): Boolean;
var
  PosXY: Windows.LRESULT;
  LineStart, LineLen, Index: PtrInt;
  A, B: Integer;
  Text: UnicodeString;
begin
  Result := False;
  if not BoundaryAtPoint(Wnd, X, Y, Index, LineStart) then
    Exit;
  LineLen := Windows.SendMessageW(Wnd, EM_LINELENGTH_, LineStart, 0);
  if LineLen <= 0 then
  begin
    // An empty line: only the caret.
    Windows.SendMessageW(Wnd, EM_SETSEL_, LineStart, LineStart);
    Exit(True);
  end;
  if Index >= LineStart + LineLen then
    Index := LineStart + LineLen - 1  // past the end of the line: its last character
  else if Index > LineStart then
  begin
    // The control gives the boundary nearest the point; the character
    // under it starts left of the point.
    PosXY := Windows.SendMessageW(Wnd, EM_POSFROMCHAR_, Index, 0);
    if (PosXY <> -1) and (SmallInt(PosXY and $FFFF) > X) then
      Dec(Index);
  end;
  Text := ControlText(Wnd);
  WordAt(PWideChar(Text), Length(Text), Index, A, B);
  WipeWide(Text);
  Windows.SendMessageW(Wnd, EM_SETSEL_, A, B);
  Result := True;
end;

{ Ctrl+Left/Right (Right when Forward), extending the selection with Shift:
  the caret goes to the previous / next word stop. }
procedure MoveToWordStop(Wnd: Windows.HWND; Forward, Extend: Boolean);
var
  SelStart, SelEnd: Windows.DWORD;
  Caret: Windows.POINT;
  Active, Anchor, Index, LineStart: PtrInt;
  Target: Integer;
  Text: UnicodeString;
begin
  SelStart := 0;
  SelEnd := 0;
  Windows.SendMessageW(Wnd, EM_GETSEL_, Windows.WPARAM(@SelStart), Windows.LPARAM(@SelEnd));
  // Which end of a selection the caret is on: where it is drawn.
  Active := SelEnd;
  Anchor := SelStart;
  if (SelStart <> SelEnd) and Windows.GetCaretPos(@Caret) and
    BoundaryAtPoint(Wnd, Caret.X, Caret.Y, Index, LineStart) and (Index = SelStart) then
  begin
    Active := SelStart;
    Anchor := SelEnd;
  end;
  Text := ControlText(Wnd);
  if Forward then
    Target := NextWordStop(PWideChar(Text), Length(Text), Active)
  else
    Target := PrevWordStop(PWideChar(Text), Length(Text), Active);
  WipeWide(Text);
  // The caret goes to the second position, even when it is the smaller one.
  if Extend then
    Windows.SendMessageW(Wnd, EM_SETSEL_, Anchor, Target)
  else
    Windows.SendMessageW(Wnd, EM_SETSEL_, Target, Target);
  Windows.SendMessageW(Wnd, EM_SCROLLCARET, 0, 0);
end;

function WordMemoWndProc(Wnd: Windows.HWND; Msg: Windows.UINT; WP: Windows.WPARAM;
  LP: Windows.LPARAM): Windows.LRESULT; stdcall;
var
  Prev: Windows.LONG_PTR;  // the window procedure before ours (LCL's)
begin
  Prev := Windows.LONG_PTR(Windows.GetPropW(Wnd, PrevProcProp));
  if (Msg = Windows.WM_LBUTTONDBLCLK) and
    SelectWordAtPoint(Wnd, SmallInt(LP and $FFFF), SmallInt((LP shr 16) and $FFFF)) then
    Exit(0);
  // Ctrl+Left/Right, with or without Shift (not with Alt).
  if (Msg = Windows.WM_KEYDOWN) and ((WP = Windows.VK_LEFT) or (WP = Windows.VK_RIGHT)) and
    (Windows.GetKeyState(Windows.VK_CONTROL) < 0) and (Windows.GetKeyState(Windows.VK_MENU) >= 0) then
  begin
    MoveToWordStop(Wnd, WP = Windows.VK_RIGHT, Windows.GetKeyState(Windows.VK_SHIFT) < 0);
    Exit(0);
  end;
  if Msg = Windows.WM_NCDESTROY then
  begin
    Windows.SetWindowLongPtrW(Wnd, Windows.GWLP_WNDPROC, Prev);
    Windows.RemovePropW(Wnd, PrevProcProp);
  end;
  Result := Windows.CallWindowProcW(Windows.WNDPROC(Pointer(Prev)), Wnd, Msg, WP, LP);
end;
{$ENDIF}

procedure TWordBreakMemo.InitializeWnd;
{$IFDEF WINDOWS}
var
  Prev: Windows.LONG_PTR;
{$ENDIF}
begin
  inherited InitializeWnd;
  {$IFDEF WINDOWS}
  SendMessage(Handle, EM_SETWORDBREAKPROC, 0, LPARAM(@EditWordBreak));
  // Double click and Ctrl+Left/Right: handled here (WordMemoWndProc).
  Prev := Windows.SetWindowLongPtrW(Handle, Windows.GWLP_WNDPROC,
    Windows.LONG_PTR(@WordMemoWndProc));
  Windows.SetPropW(Handle, PrevProcProp, Windows.HANDLE(Prev));
  {$ENDIF}
end;

procedure WipeString(var S: string);
begin
  if Length(S) > 0 then
  begin
    UniqueString(S);
    FillChar(S[1], Length(S), 0);
  end;
  S := '';
end;

function PeekPassword(Edit: TCustomEdit): TBytes;
var
  S: string;
begin
  S := Edit.Text;
  try
    Result := StringToUtf8(S);
  finally
    WipeString(S);
  end;
end;

function TakePassword(Edit: TCustomEdit): TBytes;
begin
  Result := PeekPassword(Edit);
  Edit.Text := '';
end;

function AppFolder: string;
begin
  Result := ExtractFilePath(Application.ExeName);
end;

procedure SelectInMemo(Memo: TCustomMemo; Start, Len: Integer);
begin
  Memo.SelStart := Start - 1;
  Memo.SelLength := Len;
  {$IFDEF WINDOWS}
  if Memo.HandleAllocated then
    SendMessage(Memo.Handle, EM_SCROLLCARET, 0, 0);
  {$ENDIF}
end;

procedure WithBusyCursor(Action: TSlowAction);
var
  Old: TCursor;
begin
  Old := Screen.Cursor;
  Screen.Cursor := crHourGlass;
  try
    Application.ProcessMessages;
    Action;
  finally
    Screen.Cursor := Old;
  end;
end;

end.
