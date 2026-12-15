unit uTestDiff;

{ Tests for uDiff (phase 5.1, decision BY). }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpcunit, testregistry, uDiff;

type
  TDiffTest = class(TTestCase)
  private
    function Lines(const S: string): TStringArray;
    function Show(const D: TDiffLines): string;
    procedure CheckRebuilds(const OldText, NewText: string; const D: TDiffLines);
    function Changes(const D: TDiffLines): Integer;
  published
    procedure TestSplitLines;
    procedure TestIdentical;
    procedure TestEmptySides;
    procedure TestChangedLine;
    procedure TestInsertAtStartAndEnd;
    procedure TestClassicExample;
    procedure TestLineNumbers;
    procedure TestStats;
    procedure TestLongTextOneChange;
    procedure TestTooManyDifferencesStillCorrect;
  end;

implementation

{ "a b c" -> lines a, b, c (test shorthand; the real texts use line breaks). }
function TDiffTest.Lines(const S: string): TStringArray;
var
  Rest: string;
  P, N: Integer;
begin
  Result := nil;
  Rest := S;
  N := 0;
  while Rest <> '' do
  begin
    P := Pos(' ', Rest);
    SetLength(Result, N + 1);
    if P = 0 then
    begin
      Result[N] := Rest;
      Rest := '';
    end
    else
    begin
      Result[N] := Copy(Rest, 1, P - 1);
      Delete(Rest, 1, P);
    end;
    Inc(N);
  end;
end;

{ "=a -b +x =c" }
function TDiffTest.Show(const D: TDiffLines): string;
const
  Marks: array[TDiffOp] of string = ('=', '-', '+');
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(D) do
  begin
    if I > 0 then
      Result := Result + ' ';
    Result := Result + Marks[D[I].Op] + D[I].Text;
  end;
end;

{ Equal + removed lines give the old text back; equal + added, the new. }
procedure TDiffTest.CheckRebuilds(const OldText, NewText: string; const D: TDiffLines);
var
  OldBack, NewBack: string;
  I: Integer;
begin
  OldBack := '';
  NewBack := '';
  for I := 0 to High(D) do
  begin
    if D[I].Op <> doInsert then
      OldBack := OldBack + D[I].Text + #10;
    if D[I].Op <> doDelete then
      NewBack := NewBack + D[I].Text + #10;
  end;
  AssertEquals('Old text rebuilt', OldText, OldBack);
  AssertEquals('New text rebuilt', NewText, NewBack);
end;

function TDiffTest.Changes(const D: TDiffLines): Integer;
var
  Added, Removed: Integer;
begin
  DiffStats(D, Added, Removed);
  Result := Added + Removed;
end;

procedure TDiffTest.TestSplitLines;
begin
  AssertEquals('Empty text, no lines', 0, Length(SplitLines('')));
  AssertEquals('One line', 1, Length(SplitLines('abc')));
  AssertEquals('CRLF, LF and CR', 4, Length(SplitLines('a'#13#10'b'#10'c'#13'd')));
  AssertEquals('Third line', 'c', SplitLines('a'#13#10'b'#10'c'#13'd')[2]);
  AssertEquals('Line break at the end: an empty last line', 2, Length(SplitLines('a'#13#10)));
  AssertEquals('That last line', '', SplitLines('a'#13#10)[1]);
end;

procedure TDiffTest.TestIdentical;
begin
  AssertEquals('All kept', '=a =b =c', Show(DiffLines(Lines('a b c'), Lines('a b c'))));
  AssertEquals('Nothing at all', '', Show(DiffLines(nil, nil)));
end;

procedure TDiffTest.TestEmptySides;
begin
  AssertEquals('All added', '+a +b', Show(DiffLines(nil, Lines('a b'))));
  AssertEquals('All removed', '-a -b', Show(DiffLines(Lines('a b'), nil)));
end;

procedure TDiffTest.TestChangedLine;
begin
  AssertEquals('Removed before added', '=a -b +x =c',
    Show(DiffLines(Lines('a b c'), Lines('a x c'))));
  AssertEquals('Block of two', '=a -b -c +x +y =d',
    Show(DiffLines(Lines('a b c d'), Lines('a x y d'))));
end;

procedure TDiffTest.TestInsertAtStartAndEnd;
begin
  AssertEquals('At the start', '+x =a =b', Show(DiffLines(Lines('a b'), Lines('x a b'))));
  AssertEquals('At the end', '=a =b +x', Show(DiffLines(Lines('a b'), Lines('a b x'))));
  AssertEquals('Removed in the middle', '=a -b =c', Show(DiffLines(Lines('a b c'), Lines('a c'))));
end;

procedure TDiffTest.TestClassicExample;
var
  D: TDiffLines;
begin
  // Myers' paper: ABCABBA -> CBABAC has an edit distance of 5.
  D := DiffLines(Lines('A B C A B B A'), Lines('C B A B A C'));
  AssertEquals('Smallest number of changes', 5, Changes(D));
  CheckRebuilds('A'#10'B'#10'C'#10'A'#10'B'#10'B'#10'A'#10,
    'C'#10'B'#10'A'#10'B'#10'A'#10'C'#10, D);
end;

procedure TDiffTest.TestLineNumbers;
var
  D: TDiffLines;
begin
  D := DiffLines(Lines('a b c'), Lines('a x c'));
  AssertEquals('Four lines', 4, Length(D));
  AssertEquals('a old', 1, D[0].OldLine);
  AssertEquals('a new', 1, D[0].NewLine);
  AssertEquals('b old', 2, D[1].OldLine);
  AssertEquals('b has no new line', 0, D[1].NewLine);
  AssertEquals('x has no old line', 0, D[2].OldLine);
  AssertEquals('x new', 2, D[2].NewLine);
  AssertEquals('c old', 3, D[3].OldLine);
  AssertEquals('c new', 3, D[3].NewLine);
end;

procedure TDiffTest.TestStats;
var
  Added, Removed: Integer;
begin
  DiffStats(DiffText('a'#13#10'b'#13#10'c', 'a'#13#10'x'#13#10'y'#13#10'c'), Added, Removed);
  AssertEquals('Added', 2, Added);
  AssertEquals('Removed', 1, Removed);
end;

procedure TDiffTest.TestLongTextOneChange;
var
  OldText, NewText: string;
  I: Integer;
  D: TDiffLines;
begin
  OldText := '';
  NewText := '';
  for I := 1 to 5000 do
  begin
    OldText := OldText + 'line ' + IntToStr(I) + #10;
    if I = 2500 then
      NewText := NewText + 'changed' + #10
    else
      NewText := NewText + 'line ' + IntToStr(I) + #10;
  end;
  D := DiffText(OldText, NewText);
  AssertEquals('One line out, one in', 2, Changes(D));
  // SplitLines gives an empty last line after the final #10.
  AssertEquals('Every line listed', 5002, Length(D));
end;

procedure TDiffTest.TestTooManyDifferencesStillCorrect;
var
  OldText, NewText: string;
  I: Integer;
  D: TDiffLines;
begin
  OldText := '';
  NewText := '';
  for I := 1 to MaxEditDistance + 500 do
  begin
    OldText := OldText + 'old ' + IntToStr(I) + #10;
    NewText := NewText + 'new ' + IntToStr(I) + #10;
  end;
  D := DiffText(OldText, NewText);
  // Past the limit the middle is removed, then added: still correct.
  AssertEquals('Everything changed', 2 * (MaxEditDistance + 500), Changes(D));
  CheckRebuilds(OldText + #10, NewText + #10, D);
end;

initialization
  RegisterTest(TDiffTest);

end.
