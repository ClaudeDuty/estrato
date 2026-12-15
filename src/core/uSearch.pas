unit uSearch;

{ Text search for the page and the notebook (RF30-RF32, decision BL).

  Three modes: Normal (the term as typed), Extended (\n, \r, \t, \xNN,
  \uNNNN, \\) and Regex (TRegExpr from the FPC unit uregexpr). Options:
  match case, whole word, ignore accents ("acao" finds "ação") and, in
  Regex mode, ". matches newline".

  Positions are 1-based and counted in UTF-16 code units of the original
  text: the unit the Windows edit control uses, so the interface selects a
  match with SelStart := Start - 1 and SelLength := Length.

  Ignoring accents searches a folded copy of the text (accented Latin
  letters replaced by their base letter, combining marks removed) and maps
  each match back to the original text, so the right span is selected and
  replaced. }

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  SysUtils, uregexpr;

type
  ESearchError = class(Exception);

  TSearchMode = (smNormal, smExtended, smRegex);

  TSearchOptions = record
    Mode: TSearchMode;
    MatchCase: Boolean;
    WholeWord: Boolean;
    IgnoreAccents: Boolean;
    DotMatchesNewline: Boolean;  // Regex mode only
  end;

  TSearchMatch = record
    Start: Integer;   // 1-based, UTF-16 code units of the original text
    Length: Integer;  // 0 for an empty regex match (e.g. "^")
  end;
  TSearchMatchArray = array of TSearchMatch;

  { One term, compiled once, searched in one text at a time (SetText). }
  TTextSearcher = class
  private
    FOptions: TSearchOptions;
    FRegex: TRegExpr;
    FText: UnicodeString;     // the original text
    FFolded: UnicodeString;   // what the engine searches
    FMap: array of Integer;   // folded position -> original position
    FFolding: Boolean;
    function ToOriginal(FoldedPos: Integer): Integer;
    function ToFolded(OriginalPos: Integer): Integer;
    function WordBoundariesOk: Boolean;
    function ExecFrom(FoldedStart: Integer): Boolean;
    function CurrentMatch: TSearchMatch;
    function GroupText(Index: Integer): UnicodeString;
    function ExpandTemplate(const Template: UnicodeString): UnicodeString;
  public
    { Raises ESearchError for an empty term, a bad escape (Extended) or an
      invalid regular expression. }
    constructor Create(const Term: UnicodeString; const Options: TSearchOptions);
    destructor Destroy; override;
    procedure SetText(const AText: UnicodeString);
    property Text: UnicodeString read FText;
    { The first match that starts at or after Start. }
    function FindFrom(Start: Integer; out Match: TSearchMatch): Boolean;
    { The last match that starts before Start (searching backwards). }
    function FindBefore(Start: Integer; out Match: TSearchMatch): Boolean;
    function FindAll: TSearchMatchArray;
    { The text that replaces Match (found in the current text). Normal:
      the template as typed; Extended: with its escapes; Regex: also $0-$9
      for the groups (taken from the original text) and $$ for "$". }
    function Replacement(const Match: TSearchMatch; const Template: UnicodeString): UnicodeString;
    { The current text with every match replaced. }
    function ReplaceAll(const Template: UnicodeString; out Count: Integer): UnicodeString;
  end;

{ Normal mode, accents ignored (RF30), everything else off. }
function DefaultSearchOptions: TSearchOptions;
{ Accented Latin letters to their base letter, combining marks removed. }
function RemoveAccents(const S: UnicodeString): UnicodeString;
{ For filtering by title (Go to Page): ignores case and accents. }
function ContainsLoosely(const AText, Part: UnicodeString): Boolean;
{ 1-based line of Position (CRLF, LF and CR end a line) and where that
  line starts. }
function LineOfPosition(const AText: UnicodeString; Position: Integer;
  out LineStart: Integer): Integer;
{ The line around Position, trimmed and cut at SnippetLength characters,
  for the results panel (RF33); LineNo is its 1-based number. }
function LineSnippet(const AText: UnicodeString; Position: Integer;
  out LineNo: Integer): UnicodeString;

const
  SnippetLength = 160;

{ Words for the editor. A word is what Whole Word search calls one
  (letters, accented ones too, digits and "_"); "." and "," are symbols
  even between digits ("3,14" is "3", "," and "14"). Text is P[0..Count-1]; positions are
  0-based boundaries between characters (0..Count), as the Windows edit
  control counts them. }

{ Ctrl+Left/Right, as in Notepad++: the previous / next stop. Stops are the
  starts of words and of runs of symbols, plus 0 and Count; spaces and line
  breaks are skipped. }
function PrevWordStop(P: PWideChar; Count, Index: Integer): Integer;
function NextWordStop(P: PWideChar; Count, Index: Integer): Integer;

{ The word-break procedure of the Windows edit control. The control wraps
  lines with WordBreakIsDelimiter alone: only a blank (space, tab, line
  break) is a delimiter, as in Notepad, so a line never starts with a
  comma. WordBreakLeft (the last stop before Index) and WordBreakRight (the
  first stop at or after it) answer the control's own Ctrl+arrow questions;
  Estrato handles those keys itself (uFormUtils), because the control
  combines the answers in a way that cannot stop at every word. }
function WordBreakLeft(P: PWideChar; Count, Index: Integer): Integer;
function WordBreakRight(P: PWideChar; Count, Index: Integer): Integer;
function WordBreakIsDelimiter(P: PWideChar; Count, Index: Integer): Boolean;

{ What a double click on the character P[Index] selects, as
  [WordStart, WordEnd): its word; the run of spaces and tabs around it; or
  only that symbol (a surrogate pair stays whole). A line break selects
  nothing (WordStart = WordEnd). }
procedure WordAt(P: PWideChar; Count, Index: Integer; out WordStart, WordEnd: Integer);

implementation

uses
  Character;

resourcestring
  SEmptyTerm = 'Type something to search for.';
  SBadEscape = 'Invalid escape sequence "%s". Use \n, \r, \t, \xNN, \uNNNN or \\.';
  SBadRegex = 'Invalid regular expression: %s';

const
  // Latin-1 Supplement and Latin Extended-A letters with their base letter.
  AccentedChars: UnicodeString =
    'ÀÁÂÃÄÅàáâãäåÇçÈÉÊËèéêëÌÍÎÏìíîïÑñÒÓÔÕÖØòóôõöøÙÚÛÜùúûüÝýÿ' +
    'ĀāĂăĄąĆćĈĉĊċČčĎďĐđĒēĔĕĖėĘęĚěĜĝĞğĠġĢģĤĥĨĩĪīĬĭĮįİĴĵĶķĹĺĻļĽľŁłŃńŅņŇňŌōŎŏŐőŔŕŖŗŘřŚśŜŝŞşŠšŢţŤťŨũŪūŬŭŮůŰűŲųŴŵŶŷŸŹźŻżŽž';
  BaseChars: UnicodeString =
    'AAAAAAaaaaaaCcEEEEeeeeIIIIiiiiNnOOOOOOooooooUUUUuuuuYyy' +
    'AaAaAaCcCcCcCcDdDdEeEeEeEeEeGgGgGgGgHhIiIiIiIiIJjKkLlLlLlLlNnNnNnOoOoOoRrRrRrSsSsSsSsTtTtUuUuUuUuUuUuWwYyYZzZzZz';
  LineBreakPattern = '(\r\n|\n|\r)';

var
  FoldTable: array[$C0..$17F] of WideChar;

procedure InitFoldTable;
var
  I: Integer;
begin
  for I := Low(FoldTable) to High(FoldTable) do
    FoldTable[I] := WideChar(I);
  for I := 1 to Length(AccentedChars) do
    FoldTable[Ord(AccentedChars[I])] := BaseChars[I];
end;

function IsCombiningMark(C: WideChar): Boolean; inline;
begin
  Result := (Ord(C) >= $0300) and (Ord(C) <= $036F);
end;

function FoldChar(C: WideChar): WideChar; inline;
begin
  if (Ord(C) >= Low(FoldTable)) and (Ord(C) <= High(FoldTable)) then
    Result := FoldTable[Ord(C)]
  else
    Result := C;
end;

function RemoveAccents(const S: UnicodeString): UnicodeString;
var
  I, N: Integer;
begin
  Result := '';
  SetLength(Result, Length(S));
  N := 0;
  for I := 1 to Length(S) do
    if not IsCombiningMark(S[I]) then
    begin
      Inc(N);
      Result[N] := FoldChar(S[I]);
    end;
  SetLength(Result, N);
end;

function ContainsLoosely(const AText, Part: UnicodeString): Boolean;
begin
  Result := Pos(UnicodeLowerCase(RemoveAccents(Part)),
    UnicodeLowerCase(RemoveAccents(AText))) > 0;
end;

function LineOfPosition(const AText: UnicodeString; Position: Integer;
  out LineStart: Integer): Integer;
var
  I: Integer;
begin
  Result := 1;
  LineStart := 1;
  I := 1;
  while (I < Position) and (I <= Length(AText)) do
  begin
    if AText[I] = #13 then
    begin
      if (I < Length(AText)) and (AText[I + 1] = #10) then
        Inc(I);
      Inc(Result);
      LineStart := I + 1;
    end
    else if AText[I] = #10 then
    begin
      Inc(Result);
      LineStart := I + 1;
    end;
    Inc(I);
  end;
end;

function LineSnippet(const AText: UnicodeString; Position: Integer;
  out LineNo: Integer): UnicodeString;
var
  LineStart, LineEnd: Integer;
begin
  LineNo := LineOfPosition(AText, Position, LineStart);
  LineEnd := LineStart;
  while (LineEnd <= Length(AText)) and (AText[LineEnd] <> #10) and (AText[LineEnd] <> #13) do
    Inc(LineEnd);
  Result := Trim(Copy(AText, LineStart, LineEnd - LineStart));
  if Length(Result) > SnippetLength then
    Result := Copy(Result, 1, SnippetLength) + '...';
end;

function DefaultSearchOptions: TSearchOptions;
begin
  Result := Default(TSearchOptions);
  Result.Mode := smNormal;
  Result.IgnoreAccents := True;
end;

function IsWordChar(C: WideChar): Boolean;
begin
  Result := (C = '_') or IsCombiningMark(C) or TCharacter.IsLetterOrDigit(C);
end;

type
  TBreakClass = (bcWord, bcBlank, bcOther);

function BreakClass(P: PWideChar; Count, K: Integer): TBreakClass;
var
  C: WideChar;
begin
  C := P[K];
  if (C = ' ') or (C = #9) or (C = #13) or (C = #10) then
    Exit(bcBlank);
  if IsWordChar(C) then
    Exit(bcWord);
  Result := bcOther;
end;

{ True when P[K - 1] and P[K] belong to the same piece of text. }
function SameToken(P: PWideChar; Count, K: Integer): Boolean;
var
  A: TBreakClass;
begin
  A := BreakClass(P, Count, K - 1);
  if A <> BreakClass(P, Count, K) then
    Exit(False);
  if A <> bcOther then
    Exit(True);
  // Each punctuation mark stands alone, but a surrogate pair is one character.
  Result := TCharacter.IsHighSurrogate(P[K - 1]) and TCharacter.IsLowSurrogate(P[K]);
end;

{ True when a stop is at boundary K (0..Count): the start of a word or of
  a run of symbols, or either end of the text. }
function IsWordStop(P: PWideChar; Count, K: Integer): Boolean;
var
  C: TBreakClass;
begin
  if (K <= 0) or (K >= Count) then
    Exit(True);
  C := BreakClass(P, Count, K);
  Result := (C <> bcBlank) and (BreakClass(P, Count, K - 1) <> C);
end;

function PrevWordStop(P: PWideChar; Count, Index: Integer): Integer;
begin
  if (Index <= 0) or (Count <= 0) then
    Exit(0);
  if Index > Count then
    Index := Count;
  Result := Index - 1;
  while not IsWordStop(P, Count, Result) do
    Dec(Result);
end;

function NextWordStop(P: PWideChar; Count, Index: Integer): Integer;
begin
  if Count <= 0 then
    Exit(0);
  if Index >= Count then
    Exit(Count);
  if Index < 0 then
    Index := -1;
  Result := Index + 1;
  while not IsWordStop(P, Count, Result) do
    Inc(Result);
end;

function WordBreakLeft(P: PWideChar; Count, Index: Integer): Integer;
begin
  Result := PrevWordStop(P, Count, Index);
end;

function WordBreakRight(P: PWideChar; Count, Index: Integer): Integer;
begin
  if Count <= 0 then
    Exit(0);
  if Index <= 0 then
    Exit(0);
  Result := NextWordStop(P, Count, Index - 1);
end;

function WordBreakIsDelimiter(P: PWideChar; Count, Index: Integer): Boolean;
begin
  Result := (Index >= 0) and (Index < Count) and (BreakClass(P, Count, Index) = bcBlank);
end;

procedure WordAt(P: PWideChar; Count, Index: Integer; out WordStart, WordEnd: Integer);

  function IsSpaceOrTab(K: Integer): Boolean;
  begin
    Result := (P[K] = ' ') or (P[K] = #9);
  end;

begin
  WordStart := 0;
  WordEnd := 0;
  if Count <= 0 then
    Exit;
  if Index < 0 then
    Index := 0;
  if Index >= Count then
    Index := Count - 1;
  // The second half of a surrogate pair: the character starts one before.
  if (Index > 0) and TCharacter.IsLowSurrogate(P[Index]) and
    TCharacter.IsHighSurrogate(P[Index - 1]) then
    Dec(Index);
  WordStart := Index;
  WordEnd := Index;
  if (P[Index] = #13) or (P[Index] = #10) then
    Exit;  // a line break: nothing to select
  if IsSpaceOrTab(Index) then
  begin
    while (WordStart > 0) and IsSpaceOrTab(WordStart - 1) do
      Dec(WordStart);
    while (WordEnd < Count) and IsSpaceOrTab(WordEnd) do
      Inc(WordEnd);
    Exit;
  end;
  if BreakClass(P, Count, Index) = bcWord then
  begin
    while (WordStart > 0) and SameToken(P, Count, WordStart) do
      Dec(WordStart);
    WordEnd := Index + 1;
    while (WordEnd < Count) and SameToken(P, Count, WordEnd) do
      Inc(WordEnd);
    Exit;
  end;
  // A symbol: only itself.
  WordEnd := Index + 1;
  if (WordEnd < Count) and SameToken(P, Count, WordEnd) then
    Inc(WordEnd);
end;

{ Extended mode: the term with its escapes turned into a pattern; every
  literal character quoted. \n matches any line break. }
function ExtendedToPattern(const Term: UnicodeString; Fold: Boolean): UnicodeString;
var
  I, Code, Digits: Integer;
  Literal: UnicodeString;

  procedure Flush;
  begin
    if Literal <> '' then
    begin
      if Fold then
        Literal := RemoveAccents(Literal);
      Result := Result + QuoteRegExprMetaChars(Literal);
      Literal := '';
    end;
  end;

  procedure Bad(const Seq: UnicodeString);
  begin
    raise ESearchError.CreateFmt(SBadEscape, [UTF8Encode(Seq)]);
  end;

begin
  Result := '';
  Literal := '';
  I := 1;
  while I <= Length(Term) do
  begin
    if Term[I] <> '\' then
    begin
      Literal := Literal + Term[I];
      Inc(I);
      Continue;
    end;
    if I = Length(Term) then
      Bad('\');
    case Term[I + 1] of
      'n':
        begin
          Flush;
          Result := Result + LineBreakPattern;
          Inc(I, 2);
        end;
      'r':
        begin
          Literal := Literal + #13;
          Inc(I, 2);
        end;
      't':
        begin
          Literal := Literal + #9;
          Inc(I, 2);
        end;
      '\':
        begin
          Literal := Literal + '\';
          Inc(I, 2);
        end;
      'x', 'u':
        begin
          if Term[I + 1] = 'x' then
            Digits := 2
          else
            Digits := 4;
          if (I + 1 + Digits > Length(Term)) or
            not TryStrToInt('$' + UTF8Encode(Copy(Term, I + 2, Digits)), Code) then
            Bad(Copy(Term, I, 2 + Digits));
          Literal := Literal + WideChar(Code);
          Inc(I, 2 + Digits);
        end;
    else
      Bad(Copy(Term, I, 2));
    end;
  end;
  Flush;
end;

{ Extended replacement: the same escapes, \n is a line break. }
function UnescapeExtended(const Template: UnicodeString): UnicodeString;
var
  I, Code, Digits: Integer;
begin
  Result := '';
  I := 1;
  while I <= Length(Template) do
  begin
    if (Template[I] <> '\') or (I = Length(Template)) then
    begin
      Result := Result + Template[I];
      Inc(I);
      Continue;
    end;
    case Template[I + 1] of
      'n': Result := Result + UnicodeString(LineEnding);
      'r': Result := Result + #13;
      't': Result := Result + #9;
      '\': Result := Result + '\';
      'x', 'u':
        begin
          if Template[I + 1] = 'x' then
            Digits := 2
          else
            Digits := 4;
          if (I + 1 + Digits > Length(Template)) or
            not TryStrToInt('$' + UTF8Encode(Copy(Template, I + 2, Digits)), Code) then
            raise ESearchError.CreateFmt(SBadEscape, [UTF8Encode(Copy(Template, I, 2 + Digits))]);
          Result := Result + WideChar(Code);
          Inc(I, 2 + Digits);
          Continue;
        end;
    else
      raise ESearchError.CreateFmt(SBadEscape, [UTF8Encode(Copy(Template, I, 2))]);
    end;
    Inc(I, 2);
  end;
end;

{ TTextSearcher }

constructor TTextSearcher.Create(const Term: UnicodeString; const Options: TSearchOptions);
var
  Pattern: UnicodeString;
begin
  inherited Create;
  if Term = '' then
    raise ESearchError.Create(SEmptyTerm);
  FOptions := Options;
  FFolding := Options.IgnoreAccents;
  case Options.Mode of
    smNormal:
      if FFolding then
        Pattern := QuoteRegExprMetaChars(RemoveAccents(Term))
      else
        Pattern := QuoteRegExprMetaChars(Term);
    smExtended:
      Pattern := ExtendedToPattern(Term, FFolding);
  else
    // Accented letters are never syntax, so folding the pattern is safe.
    if FFolding then
      Pattern := RemoveAccents(Term)
    else
      Pattern := Term;
  end;

  FRegex := TRegExpr.Create;
  FRegex.ModifierI := not Options.MatchCase;
  FRegex.ModifierR := False;
  FRegex.ModifierS := (Options.Mode = smRegex) and Options.DotMatchesNewline;
  FRegex.ModifierM := True;   // ^ and $ at every line
  FRegex.ModifierG := True;
  FRegex.ModifierX := False;
  try
    FRegex.Expression := Pattern;
    FRegex.Compile;
  except
    on E: ERegExpr do
      raise ESearchError.CreateFmt(SBadRegex, [E.Message]);
  end;
  SetText('');
end;

destructor TTextSearcher.Destroy;
begin
  FRegex.Free;
  inherited Destroy;
end;

procedure TTextSearcher.SetText(const AText: UnicodeString);
var
  I, N: Integer;
begin
  FText := AText;
  if not FFolding then
  begin
    FFolded := AText;
    FMap := nil;
  end
  else
  begin
    FFolded := '';
    SetLength(FFolded, Length(AText));
    FMap := nil;
    SetLength(FMap, Length(AText) + 2);
    N := 0;
    for I := 1 to Length(AText) do
      if not IsCombiningMark(AText[I]) then
      begin
        Inc(N);
        FFolded[N] := FoldChar(AText[I]);
        FMap[N] := I;
      end;
    SetLength(FFolded, N);
    FMap[N + 1] := Length(AText) + 1;
  end;
  FRegex.InputString := FFolded;
end;

function TTextSearcher.ToOriginal(FoldedPos: Integer): Integer;
begin
  if FFolding then
    Result := FMap[FoldedPos]
  else
    Result := FoldedPos;
end;

{ The first folded position whose original position is at or after
  OriginalPos. }
function TTextSearcher.ToFolded(OriginalPos: Integer): Integer;
var
  Lo, Hi, Mid: Integer;
begin
  if not FFolding then
    Exit(OriginalPos);
  Lo := 1;
  Hi := Length(FFolded) + 1;
  while Lo < Hi do
  begin
    Mid := (Lo + Hi) div 2;
    if FMap[Mid] < OriginalPos then
      Lo := Mid + 1
    else
      Hi := Mid;
  end;
  Result := Lo;
end;

function TTextSearcher.WordBoundariesOk: Boolean;
var
  M: TSearchMatch;
begin
  M := CurrentMatch;
  if M.Length = 0 then
    Exit(False);
  Result := ((M.Start = 1) or not IsWordChar(FText[M.Start - 1])) and
    ((M.Start + M.Length > Length(FText)) or not IsWordChar(FText[M.Start + M.Length]));
end;

{ The next acceptable match at or after FoldedStart; leaves the engine on
  it. }
function TTextSearcher.ExecFrom(FoldedStart: Integer): Boolean;
var
  Next: Integer;
begin
  Result := False;
  if (FoldedStart < 1) or (FoldedStart > Length(FFolded) + 1) then
    Exit;
  if not FRegex.ExecPos(FoldedStart) then
    Exit;
  repeat
    if not FOptions.WholeWord or WordBoundariesOk then
      Exit(True);
    Next := FRegex.MatchPos[0] + 1;
    if Next > Length(FFolded) + 1 then
      Exit(False);
  until not FRegex.ExecPos(Next);
end;

function TTextSearcher.CurrentMatch: TSearchMatch;
var
  FoldedStart: Integer;
begin
  FoldedStart := FRegex.MatchPos[0];
  Result.Start := ToOriginal(FoldedStart);
  Result.Length := ToOriginal(FoldedStart + FRegex.MatchLen[0]) - Result.Start;
end;

function TTextSearcher.FindFrom(Start: Integer; out Match: TSearchMatch): Boolean;
begin
  Match := Default(TSearchMatch);
  if Start < 1 then
    Start := 1;
  Result := ExecFrom(ToFolded(Start));
  if Result then
    Match := CurrentMatch;
end;

function TTextSearcher.FindBefore(Start: Integer; out Match: TSearchMatch): Boolean;
var
  All: TSearchMatchArray;
  I: Integer;
begin
  Match := Default(TSearchMatch);
  Result := False;
  All := FindAll;
  for I := High(All) downto 0 do
    if All[I].Start < Start then
    begin
      Match := All[I];
      Exit(True);
    end;
end;

function TTextSearcher.FindAll: TSearchMatchArray;
var
  F, N: Integer;
begin
  Result := nil;
  N := 0;
  F := 1;
  while ExecFrom(F) do
  begin
    if N = Length(Result) then
      SetLength(Result, N * 2 + 8);
    Result[N] := CurrentMatch;
    Inc(N);
    // An empty match must not be found again at the same place.
    if FRegex.MatchLen[0] > 0 then
      F := FRegex.MatchPos[0] + FRegex.MatchLen[0]
    else
      F := FRegex.MatchPos[0] + 1;
  end;
  SetLength(Result, N);
end;

function TTextSearcher.GroupText(Index: Integer): UnicodeString;
var
  S, E: Integer;
begin
  Result := '';
  if (Index > FRegex.SubExprMatchCount) or (FRegex.MatchPos[Index] < 1) then
    Exit;
  S := ToOriginal(FRegex.MatchPos[Index]);
  E := ToOriginal(FRegex.MatchPos[Index] + FRegex.MatchLen[Index]);
  Result := Copy(FText, S, E - S);
end;

{ Regex replacement: $0-$9 groups, $$, and the Extended escapes. }
function TTextSearcher.ExpandTemplate(const Template: UnicodeString): UnicodeString;
var
  I: Integer;
  Plain: UnicodeString;
begin
  case FOptions.Mode of
    smNormal:
      Exit(Template);
    smExtended:
      Exit(UnescapeExtended(Template));
  end;
  Result := '';
  Plain := '';
  I := 1;
  while I <= Length(Template) do
  begin
    if (Template[I] = '$') and (I < Length(Template)) then
    begin
      if Template[I + 1] = '$' then
      begin
        Plain := Plain + '$';
        Inc(I, 2);
        Continue;
      end;
      if (Template[I + 1] >= '0') and (Template[I + 1] <= '9') then
      begin
        Result := Result + UnescapeExtended(Plain) + GroupText(Ord(Template[I + 1]) - Ord('0'));
        Plain := '';
        Inc(I, 2);
        Continue;
      end;
    end;
    Plain := Plain + Template[I];
    Inc(I);
  end;
  Result := Result + UnescapeExtended(Plain);
end;

function TTextSearcher.Replacement(const Match: TSearchMatch;
  const Template: UnicodeString): UnicodeString;
begin
  // Put the engine back on this match, for its groups.
  if not ExecFrom(ToFolded(Match.Start)) then
    Exit('');
  Result := ExpandTemplate(Template);
end;

function TTextSearcher.ReplaceAll(const Template: UnicodeString; out Count: Integer): UnicodeString;
var
  F, Last: Integer;
  M: TSearchMatch;
begin
  Count := 0;
  Result := '';
  Last := 1;
  F := 1;
  while ExecFrom(F) do
  begin
    M := CurrentMatch;
    Result := Result + Copy(FText, Last, M.Start - Last) + ExpandTemplate(Template);
    Last := M.Start + M.Length;
    Inc(Count);
    if FRegex.MatchLen[0] > 0 then
      F := FRegex.MatchPos[0] + FRegex.MatchLen[0]
    else
      F := FRegex.MatchPos[0] + 1;
  end;
  Result := Result + Copy(FText, Last, MaxInt);
end;

initialization
  InitFoldTable;

end.
