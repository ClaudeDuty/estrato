unit uPasswordStrength;

{ RF01: a simple password strength estimate for the meter (decision AK).

  Not a guarantee, only guidance: an entropy guess from the length and the
  kinds of characters used, minus obvious patterns (repeats, runs like
  "abcd" or "1234", and a short list of very common passwords). Works on
  the password bytes (UTF-8), never on a String. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  TPasswordStrength = (psVeryWeak, psWeak, psFair, psStrong, psVeryStrong);

{ Bits receives the estimated entropy. }
function EstimatePasswordStrength(const Password: TBytes; out Bits: Double): TPasswordStrength;

implementation

uses
  Math;

const
  CommonPasswords: array[0..19] of AnsiString = (
    'password', '123456', '12345678', '123456789', 'qwerty', 'abc123',
    'senha', 'senha123', 'admin', 'letmein', 'welcome', 'iloveyou',
    'monkey', 'dragon', 'football', 'master', 'sunshine', 'princess',
    '111111', '000000');

function LowerAscii(B: Byte): Byte;
begin
  if (B >= Ord('A')) and (B <= Ord('Z')) then
    Result := B + 32
  else
    Result := B;
end;

function IsCommon(const P: TBytes): Boolean;
var
  I, J: Integer;
  Same: Boolean;
begin
  for I := Low(CommonPasswords) to High(CommonPasswords) do
    if Length(CommonPasswords[I]) = Length(P) then
    begin
      Same := True;
      for J := 0 to High(P) do
        if LowerAscii(P[J]) <> Ord(CommonPasswords[I][J + 1]) then
        begin
          Same := False;
          Break;
        end;
      if Same then
        Exit(True);
    end;
  Result := False;
end;

function EstimatePasswordStrength(const Password: TBytes; out Bits: Double): TPasswordStrength;
var
  I, Chars, Pool, Penalized: Integer;
  HasLower, HasUpper, HasDigit, HasSymbol, HasOther: Boolean;
  B, Prev: Byte;
  Seen: array[Byte] of Boolean;
  Distinct: Integer;
begin
  Bits := 0;
  HasLower := False;
  HasUpper := False;
  HasDigit := False;
  HasSymbol := False;
  HasOther := False;
  Chars := 0;
  Distinct := 0;
  FillChar(Seen, SizeOf(Seen), 0);
  for I := 0 to High(Password) do
  begin
    B := Password[I];
    if (B and $C0) <> $80 then  // count characters, not UTF-8 continuation bytes
      Inc(Chars);
    if not Seen[B] then
    begin
      Seen[B] := True;
      Inc(Distinct);
    end;
    case B of
      Ord('a')..Ord('z'): HasLower := True;
      Ord('A')..Ord('Z'): HasUpper := True;
      Ord('0')..Ord('9'): HasDigit := True;
      32..47, 58..64, 91..96, 123..126: HasSymbol := True;
    else
      if B >= 128 then
        HasOther := True;
    end;
  end;
  if (Chars = 0) or IsCommon(Password) then
    Exit(psVeryWeak);

  Pool := 0;
  if HasLower then Inc(Pool, 26);
  if HasUpper then Inc(Pool, 26);
  if HasDigit then Inc(Pool, 10);
  if HasSymbol then Inc(Pool, 33);
  if HasOther then Inc(Pool, 64);

  // Characters that repeat the previous one, or continue a run (abc, 123),
  // add almost nothing.
  Penalized := 0;
  for I := 1 to High(Password) do
  begin
    Prev := Password[I - 1];
    B := Password[I];
    if (B = Prev) or (B = Prev + 1) or (B + 1 = Prev) then
      Inc(Penalized);
  end;

  Bits := (Chars - Penalized * 0.75) * Log2(Max(Pool, 2));
  // Few distinct characters cap the estimate.
  Bits := Min(Bits, Distinct * Log2(Max(Pool, 2)) * 1.5);
  if Bits < 0 then
    Bits := 0;

  if Bits < 28 then
    Result := psVeryWeak
  else if Bits < 40 then
    Result := psWeak
  else if Bits < 60 then
    Result := psFair
  else if Bits < 80 then
    Result := psStrong
  else
    Result := psVeryStrong;
end;

end.
