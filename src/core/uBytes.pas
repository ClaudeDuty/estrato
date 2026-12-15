unit uBytes;

{ Small byte-array helpers shared by the core units. Not for secrets that
  must be wiped: these functions make copies. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

{ Lower-case hex, two characters per byte. }
function BytesToHex(const B: TBytes): string;
{ Strict: even length, hex digits only (either case). }
function TryHexToBytes(const S: string; out B: TBytes): Boolean;
function ConcatBytes(const A, B: TBytes): TBytes;
function BytesEqual(const A, B: TBytes): Boolean;
{ Text <-> UTF-8 bytes. For note text, titles and labels; never passwords. }
function StringToUtf8(const S: string): TBytes;
function Utf8ToString(const B: TBytes): string;

implementation

const
  HexDigits: array[0..15] of Char = '0123456789abcdef';

function BytesToHex(const B: TBytes): string;
var
  I: Integer;
begin
  Result := '';
  SetLength(Result, Length(B) * 2);
  for I := 0 to High(B) do
  begin
    Result[2 * I + 1] := HexDigits[B[I] shr 4];
    Result[2 * I + 2] := HexDigits[B[I] and $0F];
  end;
end;

function HexValue(C: Char; out V: Integer): Boolean;
begin
  Result := True;
  case C of
    '0'..'9': V := Ord(C) - Ord('0');
    'a'..'f': V := Ord(C) - Ord('a') + 10;
    'A'..'F': V := Ord(C) - Ord('A') + 10;
  else
    Result := False;
  end;
end;

function TryHexToBytes(const S: string; out B: TBytes): Boolean;
var
  I, Hi, Lo: Integer;
begin
  B := nil;
  Result := False;
  if Odd(Length(S)) then
    Exit;
  SetLength(B, Length(S) div 2);
  for I := 0 to High(B) do
  begin
    if not HexValue(S[2 * I + 1], Hi) or not HexValue(S[2 * I + 2], Lo) then
    begin
      B := nil;
      Exit;
    end;
    B[I] := (Hi shl 4) or Lo;
  end;
  Result := True;
end;

function ConcatBytes(const A, B: TBytes): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(A) + Length(B));
  if Length(A) > 0 then
    Move(A[0], Result[0], Length(A));
  if Length(B) > 0 then
    Move(B[0], Result[Length(A)], Length(B));
end;

function StringToUtf8(const S: string): TBytes;
var
  U: UTF8String;
begin
  U := UTF8String(S);
  Result := nil;
  SetLength(Result, Length(U));
  if Length(U) > 0 then
    Move(U[1], Result[0], Length(U));
end;

function Utf8ToString(const B: TBytes): string;
var
  U: UTF8String;
begin
  U := '';
  SetLength(U, Length(B));
  if Length(B) > 0 then
    Move(B[0], U[1], Length(B));
  Result := string(U);
end;

function BytesEqual(const A, B: TBytes): Boolean;
begin
  Result := (Length(A) = Length(B)) and
    ((Length(A) = 0) or CompareMem(@A[0], @B[0], Length(A)));
end;

end.
