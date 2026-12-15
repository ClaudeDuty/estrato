unit uDiff;

{ Line diff between two versions of a page (phase 5, decision BY): Myers'
  O(ND) algorithm on the lines left after removing the common beginning and
  end, so the usual small edit of a long page costs little.

  The trace Myers keeps grows with the square of the number of differences;
  past MaxEditDistance the middle part is reported as all removed, then all
  added. The result is still a correct diff, just not the smallest one. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

const
  MaxEditDistance = 2000;

type
  TDiffOp = (doEqual, doDelete, doInsert);

  TDiffLine = record
    Op: TDiffOp;
    Text: string;
    OldLine: Integer;  // 1-based line in the old text; 0 for an insertion
    NewLine: Integer;  // 1-based line in the new text; 0 for a deletion
  end;
  TDiffLines = array of TDiffLine;

{ Lines separated by CRLF, LF or CR. '' has no lines; a text ending with a
  line break has an empty last line, as the editor shows it. }
function SplitLines(const S: string): TStringArray;

{ The lines of OldLines and NewLines in order, each kept, removed or added.
  Where a block changes, its removed lines come before its added ones. }
function DiffLines(const OldLines, NewLines: TStringArray): TDiffLines;
function DiffText(const OldText, NewText: string): TDiffLines;

procedure DiffStats(const Diff: TDiffLines; out Added, Removed: Integer);

implementation

function SplitLines(const S: string): TStringArray;
var
  I, Start, N: Integer;

  procedure Add(AEnd: Integer);
  begin
    if N = Length(Result) then
      SetLength(Result, N * 2 + 16);
    Result[N] := Copy(S, Start, AEnd - Start);
    Inc(N);
  end;

begin
  Result := nil;
  if S = '' then
    Exit;
  N := 0;
  Start := 1;
  I := 1;
  while I <= Length(S) do
  begin
    if S[I] = #13 then
    begin
      Add(I);
      if (I < Length(S)) and (S[I + 1] = #10) then
        Inc(I);
      Start := I + 1;
    end
    else if S[I] = #10 then
    begin
      Add(I);
      Start := I + 1;
    end;
    Inc(I);
  end;
  Add(Length(S) + 1);
  SetLength(Result, N);
end;

type
  TOpArray = array of TDiffOp;
  TIntWindow = array of Integer;  // V[-d..d], index k + d

{ The ops for A[ALo..AHi) against B[BLo..BHi), in order. }
procedure MyersMiddle(const A, B: TStringArray; ALo, AHi, BLo, BHi: Integer;
  var Ops: TOpArray; var OpCount: Integer);
var
  N, M, MaxD, D, K, X, Y, PrevK, PrevX, PrevY, I: Integer;
  V: array of Integer;     // index k + MaxD + 1
  Trace: array of TIntWindow;
  Found: Boolean;
  Rev: TOpArray;
  RevCount: Integer;

  function VAt(const W: TIntWindow; AD, AK: Integer): Integer;
  begin
    // A window of step AD holds k in [-AD..AD].
    if (AK < -AD) or (AK > AD) then
      Result := -1
    else
      Result := W[AK + AD];
  end;

  procedure Emit(Op: TDiffOp);
  begin
    if OpCount = Length(Ops) then
      SetLength(Ops, OpCount * 2 + 64);
    Ops[OpCount] := Op;
    Inc(OpCount);
  end;

  procedure PushRev(Op: TDiffOp);
  begin
    if RevCount = Length(Rev) then
      SetLength(Rev, RevCount * 2 + 64);
    Rev[RevCount] := Op;
    Inc(RevCount);
  end;

begin
  N := AHi - ALo;
  M := BHi - BLo;
  if (N = 0) and (M = 0) then
    Exit;
  if N = 0 then
  begin
    for I := 1 to M do
      Emit(doInsert);
    Exit;
  end;
  if M = 0 then
  begin
    for I := 1 to N do
      Emit(doDelete);
    Exit;
  end;

  MaxD := N + M;
  if MaxD > MaxEditDistance then
    MaxD := MaxEditDistance;
  V := nil;
  SetLength(V, 2 * (N + M) + 3);
  for I := 0 to High(V) do
    V[I] := 0;
  Trace := nil;
  Found := False;
  D := 0;
  while D <= MaxD do
  begin
    // Keep V[-d..d] as it was before step d, for the way back.
    SetLength(Trace, D + 1);
    SetLength(Trace[D], 2 * D + 1);
    for K := -D to D do
      Trace[D][K + D] := V[K + N + M + 1];
    K := -D;
    while K <= D do
    begin
      if (K = -D) or ((K <> D) and (V[K - 1 + N + M + 1] < V[K + 1 + N + M + 1])) then
        X := V[K + 1 + N + M + 1]
      else
        X := V[K - 1 + N + M + 1] + 1;
      Y := X - K;
      while (X < N) and (Y < M) and (A[ALo + X] = B[BLo + Y]) do
      begin
        Inc(X);
        Inc(Y);
      end;
      V[K + N + M + 1] := X;
      if (X >= N) and (Y >= M) then
      begin
        Found := True;
        Break;
      end;
      Inc(K, 2);
    end;
    if Found then
      Break;
    Inc(D);
  end;

  if not Found then
  begin
    // Too many differences for the trace: removed, then added.
    for I := 1 to N do
      Emit(doDelete);
    for I := 1 to M do
      Emit(doInsert);
    Exit;
  end;

  // Back from (N, M) to (0, 0), collecting the ops in reverse.
  Rev := nil;
  RevCount := 0;
  X := N;
  Y := M;
  while D >= 0 do
  begin
    K := X - Y;
    if (K = -D) or ((K <> D) and (VAt(Trace[D], D, K - 1) < VAt(Trace[D], D, K + 1))) then
      PrevK := K + 1
    else
      PrevK := K - 1;
    if D = 0 then
    begin
      PrevX := 0;
      PrevY := 0;
    end
    else
    begin
      PrevX := VAt(Trace[D], D, PrevK);
      PrevY := PrevX - PrevK;
    end;
    while (X > PrevX) and (Y > PrevY) do
    begin
      PushRev(doEqual);
      Dec(X);
      Dec(Y);
    end;
    if D > 0 then
    begin
      if X = PrevX then
        PushRev(doInsert)
      else
        PushRev(doDelete);
    end;
    X := PrevX;
    Y := PrevY;
    Dec(D);
  end;

  // Forward order; inside a changed block, removals before additions.
  I := RevCount - 1;
  while I >= 0 do
  begin
    if Rev[I] = doEqual then
    begin
      Emit(doEqual);
      Dec(I);
      Continue;
    end;
    K := I;
    while (K >= 0) and (Rev[K] <> doEqual) do
      Dec(K);
    for X := I downto K + 1 do
      if Rev[X] = doDelete then
        Emit(doDelete);
    for X := I downto K + 1 do
      if Rev[X] = doInsert then
        Emit(doInsert);
    I := K;
  end;
end;

function DiffLines(const OldLines, NewLines: TStringArray): TDiffLines;
var
  Prefix, Suffix, N, M, I, OpCount, OldNo, NewNo, R: Integer;
  Ops: TOpArray;
begin
  N := Length(OldLines);
  M := Length(NewLines);
  Prefix := 0;
  while (Prefix < N) and (Prefix < M) and (OldLines[Prefix] = NewLines[Prefix]) do
    Inc(Prefix);
  Suffix := 0;
  while (Suffix < N - Prefix) and (Suffix < M - Prefix) and
    (OldLines[N - 1 - Suffix] = NewLines[M - 1 - Suffix]) do
    Inc(Suffix);

  Ops := nil;
  OpCount := 0;
  SetLength(Ops, Prefix);
  for I := 0 to Prefix - 1 do
    Ops[I] := doEqual;
  OpCount := Prefix;
  MyersMiddle(OldLines, NewLines, Prefix, N - Suffix, Prefix, M - Suffix, Ops, OpCount);
  if OpCount + Suffix > Length(Ops) then
    SetLength(Ops, OpCount + Suffix);
  for I := 1 to Suffix do
  begin
    Ops[OpCount] := doEqual;
    Inc(OpCount);
  end;

  Result := nil;
  SetLength(Result, OpCount);
  OldNo := 0;
  NewNo := 0;
  for R := 0 to OpCount - 1 do
  begin
    Result[R].Op := Ops[R];
    Result[R].OldLine := 0;
    Result[R].NewLine := 0;
    case Ops[R] of
      doEqual:
        begin
          Inc(OldNo);
          Inc(NewNo);
          Result[R].Text := OldLines[OldNo - 1];
          Result[R].OldLine := OldNo;
          Result[R].NewLine := NewNo;
        end;
      doDelete:
        begin
          Inc(OldNo);
          Result[R].Text := OldLines[OldNo - 1];
          Result[R].OldLine := OldNo;
        end;
      doInsert:
        begin
          Inc(NewNo);
          Result[R].Text := NewLines[NewNo - 1];
          Result[R].NewLine := NewNo;
        end;
    end;
  end;
end;

function DiffText(const OldText, NewText: string): TDiffLines;
begin
  Result := DiffLines(SplitLines(OldText), SplitLines(NewText));
end;

procedure DiffStats(const Diff: TDiffLines; out Added, Removed: Integer);
var
  I: Integer;
begin
  Added := 0;
  Removed := 0;
  for I := 0 to High(Diff) do
    case Diff[I].Op of
      doInsert: Inc(Added);
      doDelete: Inc(Removed);
    end;
end;

end.
