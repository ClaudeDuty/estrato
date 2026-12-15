unit uTestSearch;

{ Tests for uSearch (RF30-RF32), uSearchHistory (RF35) and uNotebookSearch
  (phase 4.3). }

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  SysUtils, fpcunit, testregistry, uCrypto, uSession, uSearch, uSearchHistory,
  uNotebookSearch, uTestHelpers;

type
  { Words in the editor: double click (WordAt), Ctrl+arrows (word stops)
    and the word-break procedure of the Windows edit control. }
  TWordBreakTest = class(TTestCase)
  published
    procedure TestNextWordStops;
    procedure TestPrevWordStops;
    procedure TestStopsAcrossLines;
    procedure TestSymbolRunIsOneStop;
    procedure TestWordBreakProcedure;
    procedure TestDelimiterIsOnlyBlank;
    procedure TestWordAtSymbolInsideWord;
    procedure TestWordAtWordsNumbersAndSpaces;
    procedure TestWordAtLineBreakAndEdges;
  end;

  TSearchTest = class(TTestCase)
  private
    function Opts(AMode: TSearchMode; AMatchCase, AWholeWord, AIgnoreAccents: Boolean): TSearchOptions;
    function Starts(const AText, Term: UnicodeString; const Options: TSearchOptions): string;
    function ReplaceIn(const AText, Term, Template: UnicodeString;
      const Options: TSearchOptions; out Count: Integer): UnicodeString;
  published
    procedure TestNormalCase;
    procedure TestIgnoreAccents;
    procedure TestIgnoreAccentsDecomposed;
    procedure TestWholeWord;
    procedure TestExtended;
    procedure TestExtendedBadEscape;
    procedure TestRegex;
    procedure TestRegexInvalid;
    procedure TestRegexDotNewline;
    procedure TestRegexIgnoreAccents;
    procedure TestEmptyMatchesDoNotLoop;
    procedure TestFindFromAndBefore;
    procedure TestReplaceAll;
    procedure TestReplacementOfOneMatch;
    procedure TestEmptyTerm;
    procedure TestHelpers;
  end;

  TSearchHistoryTest = class(TTestCase)
  private
    FPath: string;
    FSession: TSession;
    procedure Reopen;
    function Joined(const Terms: TStringArray): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestNewestFirstPerKind;
    procedure TestRepeatedTermMovesUp;
    procedure TestLimit;
    procedure TestClear;
    procedure TestSurvivesReopenAndIsSealed;
  end;

  TNotebookSearchTest = class(TTestCase)
  private
    FPath: string;
    FSession: TSession;
    A, B, C, D: string;
    FFirstCommit: TBytes;
    function Run(const Term: UnicodeString; Scope: TNotebookScope; const StartId: string;
      IncludeTrash, OldVersions, TitlesOnly: Boolean): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestWholeNotebook;
    procedure TestIncludeTrash;
    procedure TestPageAndSubpages;
    procedure TestCurrentPage;
    procedure TestOldVersions;
    procedure TestRepeatedTextReadOnce;
    procedure TestTitlesOnly;
    procedure TestLinesAndSnippets;
    procedure TestStepsAndCount;
  end;

implementation

const
  Password = 'search test password';

{ TSearchTest }

function TSearchTest.Opts(AMode: TSearchMode; AMatchCase, AWholeWord,
  AIgnoreAccents: Boolean): TSearchOptions;
begin
  Result := DefaultSearchOptions;
  Result.Mode := AMode;
  Result.MatchCase := AMatchCase;
  Result.WholeWord := AWholeWord;
  Result.IgnoreAccents := AIgnoreAccents;
end;

{ "start:length,start:length" of every match. }
function TSearchTest.Starts(const AText, Term: UnicodeString;
  const Options: TSearchOptions): string;
var
  S: TTextSearcher;
  All: TSearchMatchArray;
  I: Integer;
begin
  Result := '';
  S := TTextSearcher.Create(Term, Options);
  try
    S.SetText(AText);
    All := S.FindAll;
    for I := 0 to High(All) do
    begin
      if I > 0 then
        Result := Result + ',';
      Result := Result + IntToStr(All[I].Start) + ':' + IntToStr(All[I].Length);
    end;
  finally
    S.Free;
  end;
end;

function TSearchTest.ReplaceIn(const AText, Term, Template: UnicodeString;
  const Options: TSearchOptions; out Count: Integer): UnicodeString;
var
  S: TTextSearcher;
begin
  S := TTextSearcher.Create(Term, Options);
  try
    S.SetText(AText);
    Result := S.ReplaceAll(Template, Count);
  finally
    S.Free;
  end;
end;

procedure TSearchTest.TestNormalCase;
begin
  AssertEquals('Ignoring case', '1:5,14:5',
    Starts('Hello world, hello', 'hello', Opts(smNormal, False, False, False)));
  AssertEquals('Matching case', '14:5',
    Starts('Hello world, hello', 'hello', Opts(smNormal, True, False, False)));
  AssertEquals('Accented letters ignoring case', '1:4',
    Starts('AÇÃO', 'ação', Opts(smNormal, False, False, False)));
  AssertEquals('Metacharacters are literal', '4:3',
    Starts('a+b(.)c', '(.)', Opts(smNormal, False, False, False)));
end;

procedure TSearchTest.TestIgnoreAccents;
begin
  AssertEquals('Plain term finds both', '1:4,8:4',
    Starts('Ação e acao', 'acao', Opts(smNormal, False, False, True)));
  AssertEquals('Accented term finds both', '1:4,8:4',
    Starts('Ação e acao', 'ação', Opts(smNormal, False, False, True)));
  AssertEquals('Off: only the exact one', '8:4',
    Starts('Ação e acao', 'acao', Opts(smNormal, False, False, False)));
  AssertEquals('Case and accents together', '1:4',
    Starts('AÇÃO', 'acao', Opts(smNormal, False, False, True)));
end;

procedure TSearchTest.TestIgnoreAccentsDecomposed;
var
  Decomposed: UnicodeString;
  Count: Integer;
begin
  // "ação" written with combining marks: a, c, U+0327, a, U+0303, o.
  Decomposed := 'ac' + WideChar($0327) + 'a' + WideChar($0303) + 'o';
  AssertEquals('The whole span, marks included', '1:6',
    Starts(Decomposed + ' x', 'acao', Opts(smNormal, False, False, True)));
  AssertEquals('Replaced with its marks', 'X x',
    UTF8Encode(ReplaceIn(Decomposed + ' x', 'ação', 'X', Opts(smNormal, False, False, True), Count)));
  AssertEquals('One replacement', 1, Count);
end;

procedure TSearchTest.TestWholeWord;
begin
  AssertEquals('Only whole words', '1:3,18:3',
    Starts('cat concat cat_x cat.', 'cat', Opts(smNormal, False, True, False)));
  AssertEquals('Accented letters are part of words', '',
    Starts('ação', 'a', Opts(smNormal, False, True, False)));
  AssertEquals('Next to an accented word', '3:1',
    Starts('é a', 'a', Opts(smNormal, False, True, False)));
  AssertEquals('Overlapping candidates', '5:2',
    Starts('aaa aa', 'aa', Opts(smNormal, False, True, False)));
end;

procedure TSearchTest.TestExtended;
begin
  AssertEquals('Line break and tab', '1:6',
    Starts('a'#13#10'b'#9'c', 'a\nb\tc', Opts(smExtended, True, False, False)));
  AssertEquals('A lone LF is a line break too', '1:3',
    Starts('a'#10'b', 'a\nb', Opts(smExtended, True, False, False)));
  AssertEquals('Hex escape', '2:1',
    Starts('xAy', '\x41', Opts(smExtended, True, False, False)));
  AssertEquals('Unicode escape', '2:1',
    Starts('xçy', 'ç', Opts(smExtended, True, False, False)));
  AssertEquals('Backslash', '2:1',
    Starts('a\b', '\\', Opts(smExtended, True, False, False)));
  AssertEquals('Other characters are literal', '2:3',
    Starts('x(.)y', '(.)', Opts(smExtended, True, False, False)));
end;

procedure TSearchTest.TestExtendedBadEscape;
const
  Bad: array[0..2] of UnicodeString = ('a\q', 'a\', '\xZZ');
var
  I: Integer;
begin
  for I := 0 to High(Bad) do
    try
      TTextSearcher.Create(Bad[I], Opts(smExtended, False, False, False)).Free;
      Fail('Bad escape accepted: ' + UTF8Encode(Bad[I]));
    except
      on ESearchError do
        ; // expected
    end;
end;

procedure TSearchTest.TestRegex;
var
  Count: Integer;
begin
  AssertEquals('Classes and quantifiers', '1:2,4:3,8:4',
    Starts('a1 b22 c333', '[a-z]\d+', Opts(smRegex, False, False, False)));
  AssertEquals('Groups in the replacement', '1a 22b 333c',
    UTF8Encode(ReplaceIn('a1 b22 c333', '([a-z])(\d+)', '$2$1',
      Opts(smRegex, False, False, False), Count)));
  AssertEquals('Three replacements', 3, Count);
  AssertEquals('$$ is a dollar sign', '$5',
    UTF8Encode(ReplaceIn('5', '\d', '$$$0', Opts(smRegex, False, False, False), Count)));
  AssertEquals('^ at every line', '1:1,5:1',
    Starts('ab'#13#10'ac', '^a', Opts(smRegex, True, False, False)));
end;

procedure TSearchTest.TestRegexInvalid;
begin
  try
    TTextSearcher.Create('(abc', Opts(smRegex, False, False, False)).Free;
    Fail('Invalid regex accepted');
  except
    on ESearchError do
      ; // expected (RF37: the message is shown in the window)
  end;
end;

procedure TSearchTest.TestRegexDotNewline;
var
  O: TSearchOptions;
begin
  O := Opts(smRegex, False, False, False);
  AssertEquals('Off: the dot stops at the line break', '',
    Starts('a'#13#10'b', 'a.+b', O));
  O.DotMatchesNewline := True;
  AssertEquals('On: across the line break', '1:4',
    Starts('a'#13#10'b', 'a.+b', O));
end;

procedure TSearchTest.TestRegexIgnoreAccents;
begin
  AssertEquals('Folded text and pattern', '1:4',
    Starts('Ação', 'a[cç]ao', Opts(smRegex, False, False, True)));
  AssertEquals('Accented pattern', '1:4,6:4',
    Starts('Ação acao', 'aç.o', Opts(smRegex, False, False, True)));
end;

procedure TSearchTest.TestEmptyMatchesDoNotLoop;
var
  Count: Integer;
begin
  AssertEquals('One empty match per position', '1:0,2:0,3:0',
    Starts('ab', 'x*', Opts(smRegex, False, False, False)));
  AssertEquals('Replacing empty matches', 'XaXbX',
    UTF8Encode(ReplaceIn('ab', 'x*', 'X', Opts(smRegex, False, False, False), Count)));
  AssertEquals('Three of them', 3, Count);
end;

procedure TSearchTest.TestFindFromAndBefore;
var
  S: TTextSearcher;
  M: TSearchMatch;
begin
  S := TTextSearcher.Create('two', Opts(smNormal, False, False, True));
  try
    S.SetText('one two one two');
    AssertTrue('From the start', S.FindFrom(1, M));
    AssertEquals('First', 5, M.Start);
    AssertTrue('After the first', S.FindFrom(6, M));
    AssertEquals('Second', 13, M.Start);
    AssertFalse('Nothing after the second', S.FindFrom(14, M));
    AssertTrue('Backwards from the second', S.FindBefore(13, M));
    AssertEquals('Back to the first', 5, M.Start);
    AssertFalse('Nothing before the first', S.FindBefore(5, M));
    S.SetText('');
    AssertFalse('Empty text', S.FindFrom(1, M));
  finally
    S.Free;
  end;
end;

procedure TSearchTest.TestReplaceAll;
var
  Count: Integer;
begin
  AssertEquals('Normal', 'bird dog bird',
    UTF8Encode(ReplaceIn('cat dog cat', 'cat', 'bird', Opts(smNormal, False, False, False), Count)));
  AssertEquals('Two', 2, Count);
  AssertEquals('Accents ignored, original text kept elsewhere', 'chá, chá e pão',
    UTF8Encode(ReplaceIn('café, cafe e pão', 'cafe', 'chá', Opts(smNormal, False, False, True), Count)));
  AssertEquals('Extended: \n is a line break', 'a' + LineEnding + 'b',
    UTF8Encode(ReplaceIn('a,b', ',', '\n', Opts(smExtended, False, False, False), Count)));
  AssertEquals('Normal: the template is literal', 'a\nb',
    UTF8Encode(ReplaceIn('a,b', ',', '\n', Opts(smNormal, False, False, False), Count)));
  AssertEquals('No match, same text', 'abc',
    UTF8Encode(ReplaceIn('abc', 'x', 'y', Opts(smNormal, False, False, False), Count)));
  AssertEquals('None', 0, Count);
end;

procedure TSearchTest.TestReplacementOfOneMatch;
var
  S: TTextSearcher;
  M: TSearchMatch;
begin
  S := TTextSearcher.Create('(\w)=(\d)', Opts(smRegex, False, False, False));
  try
    S.SetText('x=1 y=2');
    AssertTrue('Second match', S.FindFrom(2, M));
    AssertEquals('Its groups', '2=y', UTF8Encode(S.Replacement(M, '$2=$1')));
  finally
    S.Free;
  end;
end;

procedure TSearchTest.TestEmptyTerm;
begin
  try
    TTextSearcher.Create('', DefaultSearchOptions).Free;
    Fail('Empty term accepted');
  except
    on ESearchError do
      ; // expected
  end;
end;

procedure TSearchTest.TestHelpers;
var
  LineStart: Integer;
begin
  AssertEquals('Remove accents', 'Acao Uber', UTF8Encode(RemoveAccents('Ação Über')));
  AssertTrue('Loose contains', ContainsLoosely('Projeto Ação', 'ACAO'));
  AssertFalse('Loose contains, absent', ContainsLoosely('Projeto', 'acao'));
  AssertEquals('Line after CRLF and LF', 3, LineOfPosition('a'#13#10'b'#10'c', 6, LineStart));
  AssertEquals('Its start', 6, LineStart);
  AssertEquals('Second line', 2, LineOfPosition('a'#13#10'b', 4, LineStart));
  AssertEquals('Second line start', 4, LineStart);
  AssertEquals('First line', 1, LineOfPosition('abc', 3, LineStart));
  AssertTrue('Default ignores accents (RF30)', DefaultSearchOptions.IgnoreAccents);
  AssertEquals('Snippet of the second line', 'b c',
    UTF8Encode(LineSnippet('a'#13#10'  b c  '#13#10'd', 6, LineStart)));
  AssertEquals('Its line number', 2, LineStart);
end;

{ TSearchHistoryTest }

procedure TSearchHistoryTest.SetUp;
begin
  FPath := TempNotebookPath;
  FSession := TSession.CreateNew(FPath, AsciiBytes(Password), 'Personal', CheapKdf);
end;

procedure TSearchHistoryTest.TearDown;
begin
  FSession.Free;
  DeleteNotebookFiles(FPath);
end;

procedure TSearchHistoryTest.Reopen;
begin
  FreeAndNil(FSession);
  FSession := TSession.Open(FPath, AsciiBytes(Password));
end;

function TSearchHistoryTest.Joined(const Terms: TStringArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Terms) do
  begin
    if I > 0 then
      Result := Result + ',';
    Result := Result + Terms[I];
  end;
end;

procedure TSearchHistoryTest.TestNewestFirstPerKind;
begin
  FSession.SearchHistory.Add(stkFind, 'a');
  FSession.SearchHistory.Add(stkReplace, 'x');
  FSession.SearchHistory.Add(stkFind, 'b');
  FSession.SearchHistory.Add(stkFind, '');  // ignored
  FSession.SearchHistory.Add(stkFind, 'c');
  AssertEquals('Find terms', 'c,b,a', Joined(FSession.SearchHistory.Terms(stkFind)));
  AssertEquals('Replace terms', 'x', Joined(FSession.SearchHistory.Terms(stkReplace)));
end;

procedure TSearchHistoryTest.TestRepeatedTermMovesUp;
begin
  FSession.SearchHistory.Add(stkFind, 'a');
  FSession.SearchHistory.Add(stkFind, 'b');
  FSession.SearchHistory.Add(stkFind, 'c');
  FSession.SearchHistory.Add(stkFind, 'a');
  AssertEquals('Once, at the top', 'a,c,b', Joined(FSession.SearchHistory.Terms(stkFind)));
  FSession.SearchHistory.Add(stkFind, 'a');
  AssertEquals('Unchanged', 'a,c,b', Joined(FSession.SearchHistory.Terms(stkFind)));
end;

procedure TSearchHistoryTest.TestLimit;
var
  I: Integer;
  Terms: TStringArray;
begin
  for I := 1 to SearchHistoryLimit + 5 do
    FSession.SearchHistory.Add(stkFind, 'term' + IntToStr(I));
  FSession.SearchHistory.Add(stkReplace, 'kept');
  Terms := FSession.SearchHistory.Terms(stkFind);
  AssertEquals('Only the newest', SearchHistoryLimit, Length(Terms));
  AssertEquals('Newest first', 'term' + IntToStr(SearchHistoryLimit + 5), Terms[0]);
  AssertEquals('Oldest kept', 'term6', Terms[High(Terms)]);
  AssertEquals('Other kind untouched', 'kept', Joined(FSession.SearchHistory.Terms(stkReplace)));
end;

procedure TSearchHistoryTest.TestClear;
begin
  FSession.SearchHistory.Add(stkFind, 'a');
  FSession.SearchHistory.Add(stkReplace, 'b');
  FSession.SearchHistory.Clear;
  AssertEquals('No find terms', 0, Length(FSession.SearchHistory.Terms(stkFind)));
  AssertEquals('No replace terms', 0, Length(FSession.SearchHistory.Terms(stkReplace)));
  FSession.SearchHistory.Add(stkFind, 'again');
  AssertEquals('Usable after clearing', 'again', Joined(FSession.SearchHistory.Terms(stkFind)));
end;

procedure TSearchHistoryTest.TestSurvivesReopenAndIsSealed;
const
  Marker = 'SearchMarker5531';
begin
  FSession.SearchHistory.Add(stkFind, Marker);
  FSession.SearchHistory.Add(stkFind, 'ação');
  FreeAndNil(FSession);
  AssertFalse('Term not readable in the file (RF35)', FileContainsAscii(FPath, Marker));
  Reopen;
  AssertEquals('After reopening', 'ação,' + Marker, Joined(FSession.SearchHistory.Terms(stkFind)));
end;

{ TNotebookSearchTest }

procedure TNotebookSearchTest.SetUp;
begin
  FPath := TempNotebookPath;
  FSession := TSession.CreateNew(FPath, AsciiBytes(Password), 'Personal', CheapKdf);
  // Alpha (top) > Bravo; Charlie (top); Delta (top, in the Trash).
  A := FSession.Repo.CreatePage('', 'Alpha', 'old beta');          // seq 1
  FFirstCommit := FSession.Repo.HeadHash;
  FSession.Repo.EditPage(A, 'alpha beta');                          // seq 2
  B := FSession.Repo.CreatePage(A, 'Bravo', 'beta'#13#10'second line beta');
  C := FSession.Repo.CreatePage('', 'Charlie', 'gamma');
  D := FSession.Repo.CreatePage('', 'Delta', 'beta in trash');
  FSession.Repo.DeletePage(D, True);
end;

procedure TNotebookSearchTest.TearDown;
begin
  FSession.Free;
  DeleteNotebookFiles(FPath);
end;

{ "Title[@seq][(trash)][(title)]=matches;..." in the order found. }
function TNotebookSearchTest.Run(const Term: UnicodeString; Scope: TNotebookScope;
  const StartId: string; IncludeTrash, OldVersions, TitlesOnly: Boolean): string;
var
  O: TNotebookSearchOptions;
  S: TNotebookSearch;
  Hit: TNotebookHit;
  Item: string;
begin
  O := Default(TNotebookSearchOptions);
  O.Scope := Scope;
  O.StartPageId := StartId;
  O.IncludeTrash := IncludeTrash;
  O.IncludeOldVersions := OldVersions;
  O.TitlesOnly := TitlesOnly;
  Result := '';
  S := TNotebookSearch.Create(FSession.Repo, Term, DefaultSearchOptions, O);
  try
    while S.Step(Hit) do
    begin
      if Hit.PageId = '' then
        Continue;
      Item := Hit.Title;
      if Length(Hit.Commit) > 0 then
        Item := Item + '@' + IntToStr(Hit.VersionSeq);
      if Hit.InTrash then
        Item := Item + '(trash)';
      if Hit.InTitle then
        Item := Item + '(title)';
      Item := Item + '=' + IntToStr(Length(Hit.Matches));
      if Result <> '' then
        Result := Result + ';';
      Result := Result + Item;
    end;
  finally
    S.Free;
  end;
end;

procedure TNotebookSearchTest.TestWholeNotebook;
begin
  AssertEquals('Visible pages, tree order', 'Alpha=1;Bravo=2',
    Run('beta', nsWholeNotebook, '', False, False, False));
  AssertEquals('Nothing', '', Run('zzz', nsWholeNotebook, '', False, False, False));
end;

procedure TNotebookSearchTest.TestIncludeTrash;
begin
  AssertEquals('With the Trash', 'Alpha=1;Bravo=2;Delta(trash)=1',
    Run('beta', nsWholeNotebook, '', True, False, False));
  AssertEquals('Trash only for the whole notebook', 'Alpha=1;Bravo=2',
    Run('beta', nsPageAndSubpages, A, True, False, False));
end;

procedure TNotebookSearchTest.TestPageAndSubpages;
begin
  AssertEquals('From Alpha', 'Alpha=1;Bravo=2',
    Run('beta', nsPageAndSubpages, A, False, False, False));
  AssertEquals('From Bravo', 'Bravo=2',
    Run('beta', nsPageAndSubpages, B, False, False, False));
  AssertEquals('A page in the Trash is not a start', '',
    Run('beta', nsPageAndSubpages, D, False, False, False));
end;

procedure TNotebookSearchTest.TestCurrentPage;
begin
  AssertEquals('Only Alpha', 'Alpha=1', Run('beta', nsCurrentPage, A, False, False, False));
  AssertEquals('Charlie', 'Charlie=1', Run('gamma', nsCurrentPage, C, False, False, False));
end;

procedure TNotebookSearchTest.TestOldVersions;
begin
  AssertEquals('Not without old versions', '',
    Run('old', nsWholeNotebook, '', False, False, False));
  AssertEquals('In the first version of Alpha', 'Alpha@1=1',
    Run('old', nsWholeNotebook, '', False, True, False));
  AssertEquals('Now and before; Bravo''s only version is its current text',
    'Alpha=1;Alpha@1=1;Bravo=2', Run('beta', nsWholeNotebook, '', False, True, False));
end;

procedure TNotebookSearchTest.TestRepeatedTextReadOnce;
begin
  // Alpha back to its first text: the same content as version 1.
  FSession.Repo.RevertPage(A, FFirstCommit);
  AssertEquals('Found once, as the current text', 'Alpha=1',
    Run('old', nsWholeNotebook, '', False, True, False));
end;

procedure TNotebookSearchTest.TestTitlesOnly;
begin
  AssertEquals('Titles', 'Bravo(title)=1', Run('ravo', nsWholeNotebook, '', False, False, True));
  AssertEquals('Text is not searched', '', Run('gamma', nsWholeNotebook, '', False, False, True));
  AssertEquals('Old versions ignored with titles', 'Alpha(title)=1',
    Run('alpha', nsWholeNotebook, '', False, True, True));
end;

procedure TNotebookSearchTest.TestLinesAndSnippets;
var
  O: TNotebookSearchOptions;
  S: TNotebookSearch;
  Hit: TNotebookHit;
begin
  O := Default(TNotebookSearchOptions);
  O.Scope := nsCurrentPage;
  O.StartPageId := B;
  S := TNotebookSearch.Create(FSession.Repo, 'beta', DefaultSearchOptions, O);
  try
    AssertTrue('One step', S.Step(Hit));
    AssertEquals('Bravo', B, Hit.PageId);
    AssertEquals('Two matches', 2, Length(Hit.Matches));
    AssertEquals('First line', 1, Hit.Matches[0].Line);
    AssertEquals('First snippet', 'beta', Hit.Matches[0].Snippet);
    AssertEquals('Second start', 19, Hit.Matches[1].Start);
    AssertEquals('Second line', 2, Hit.Matches[1].Line);
    AssertEquals('Second snippet', 'second line beta', Hit.Matches[1].Snippet);
    AssertEquals('Current text', 0, Length(Hit.Commit));
    AssertFalse('Nothing left', S.Step(Hit));
  finally
    S.Free;
  end;
end;

procedure TNotebookSearchTest.TestStepsAndCount;
var
  O: TNotebookSearchOptions;
  S: TNotebookSearch;
  Hit: TNotebookHit;
  Steps: Integer;
begin
  O := Default(TNotebookSearchOptions);
  O.Scope := nsWholeNotebook;
  S := TNotebookSearch.Create(FSession.Repo, 'beta', DefaultSearchOptions, O);
  try
    AssertEquals('Alpha, Bravo, Charlie', 3, S.Count);
    Steps := 0;
    while S.Step(Hit) do
      Inc(Steps);
    AssertEquals('One step each', 3, Steps);
    AssertEquals('Position at the end', S.Count, S.Position);
  finally
    S.Free;
  end;
end;

{ TWordBreakTest }

{ Where Ctrl+Right (or Ctrl+Left) goes from every position of T, as
  "a b c ..." (the same expectations were checked in the real Windows edit
  control while designing this). }
function Stops(const T: UnicodeString; Right: Boolean): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to Length(T) do
  begin
    if Right then
      Result := Result + IntToStr(NextWordStop(PWideChar(T), Length(T), I))
    else
      Result := Result + IntToStr(PrevWordStop(PWideChar(T), Length(T), I));
    if I < Length(T) then
      Result := Result + ' ';
  end;
end;

procedure TWordBreakTest.TestNextWordStops;
begin
  AssertEquals('ab, cd  ef', '2 2 4 4 8 8 8 8 10 10 10', Stops('ab, cd  ef', True));
  AssertEquals('Number, comma, hyphen',
    '7 7 7 7 7 7 7 9 9 13 13 13 13 16 16 16 17 20 20 20 20',
    Stops('2702564, 345 abc-def', True));
end;

procedure TWordBreakTest.TestPrevWordStops;
begin
  AssertEquals('ab, cd  ef', '0 0 0 2 2 4 4 4 4 8 8', Stops('ab, cd  ef', False));
  AssertEquals('Number, comma, hyphen',
    '0 0 0 0 0 0 0 0 7 7 9 9 9 9 13 13 13 16 17 17 17',
    Stops('2702564, 345 abc-def', False));
end;

procedure TWordBreakTest.TestStopsAcrossLines;
var
  T: UnicodeString;
begin
  T := 'um' + #13#10 + '  dois, três';
  AssertEquals('Right: over the line break to the next word',
    '6 6 6 6 6 6 10 10 10 10 12 12 16 16 16 16 16', Stops(T, True));
  AssertEquals('Left: back over the line break',
    '0 0 0 0 0 0 0 6 6 6 6 10 10 12 12 12 12', Stops(T, False));
end;

procedure TWordBreakTest.TestSymbolRunIsOneStop;
begin
  // "->" is one stop, like a word; a comma between digits is a symbol too.
  AssertEquals('Arrow', '1 3 3 4 4', Stops('a->b', True));
  AssertEquals('Decimal', '3 3 3 4 5 8 8 8 9 9', Stops('pi 3,14 x', True));
end;

procedure TWordBreakTest.TestWordBreakProcedure;
const
  T: UnicodeString = 'ab, cd';
begin
  // LEFT: the last stop before; RIGHT: the first stop at or after.
  AssertEquals('Left from inside cd', 4, WordBreakLeft(PWideChar(T), Length(T), 5));
  AssertEquals('Left from the start of cd', 2, WordBreakLeft(PWideChar(T), Length(T), 4));
  AssertEquals('Right at a stop', 4, WordBreakRight(PWideChar(T), Length(T), 4));
  AssertEquals('Right from inside ab', 2, WordBreakRight(PWideChar(T), Length(T), 1));
  AssertEquals('Empty text, left', 0, WordBreakLeft(nil, 0, 0));
  AssertEquals('Empty text, right', 0, WordBreakRight(nil, 0, 0));
end;

procedure TWordBreakTest.TestDelimiterIsOnlyBlank;
var
  T: UnicodeString;
begin
  // Line wrapping uses this alone: a comma or a bracket never starts a line.
  T := 'ab, (cd)' + #9 + 'x' + #13#10;
  AssertTrue('Space', WordBreakIsDelimiter(PWideChar(T), Length(T), 3));
  AssertTrue('Tab', WordBreakIsDelimiter(PWideChar(T), Length(T), 8));
  AssertTrue('Line break', WordBreakIsDelimiter(PWideChar(T), Length(T), 10));
  AssertFalse('Comma', WordBreakIsDelimiter(PWideChar(T), Length(T), 2));
  AssertFalse('Bracket', WordBreakIsDelimiter(PWideChar(T), Length(T), 4));
  AssertFalse('Letter', WordBreakIsDelimiter(PWideChar(T), Length(T), 0));
  AssertFalse('Out of range', WordBreakIsDelimiter(PWideChar(T), Length(T), 99));
end;

function WordAtText(const T: UnicodeString; Index: Integer): UnicodeString;
var
  A, B: Integer;
begin
  WordAt(PWideChar(T), Length(T), Index, A, B);
  Result := Copy(T, A + 1, B - A);
end;

procedure TWordBreakTest.TestWordAtSymbolInsideWord;
begin
  // The case that started it: a symbol in the middle selects only itself.
  AssertEquals('Hyphen', '-', UTF8Encode(WordAtText('abc-def', 3)));
  AssertEquals('Slash', '/', UTF8Encode(WordAtText('a/b', 1)));
  AssertEquals('Comma after a number', ',', UTF8Encode(WordAtText('2702564, 345', 7)));
  AssertEquals('Bracket', '(', UTF8Encode(WordAtText('f(x)', 1)));
  AssertEquals('The word next to it', 'def', UTF8Encode(WordAtText('abc-def', 5)));
end;

procedure TWordBreakTest.TestWordAtWordsNumbersAndSpaces;
begin
  AssertEquals('Number, first digit', '2702564', UTF8Encode(WordAtText('2702564, 345', 0)));
  AssertEquals('Number, last digit', '2702564', UTF8Encode(WordAtText('2702564, 345', 6)));
  AssertEquals('Comma between digits: only the comma', ',',
    UTF8Encode(WordAtText('pi 3,14 x', 4)));
  AssertEquals('Digits before it', '3', UTF8Encode(WordAtText('pi 3,14 x', 3)));
  AssertEquals('Digits after it', '14', UTF8Encode(WordAtText('2.702,14', 6)));
  AssertEquals('Underscore', 'snake_case', UTF8Encode(WordAtText('a snake_case b', 7)));
  AssertEquals('Accents', 'ação', UTF8Encode(WordAtText('(ação)', 2)));
  AssertEquals('Run of spaces', '   ', UTF8Encode(WordAtText('a   b', 2)));
end;

procedure TWordBreakTest.TestWordAtLineBreakAndEdges;
var
  T: UnicodeString;
  A, B: Integer;
begin
  T := 'ab' + #13#10 + 'cd';
  WordAt(PWideChar(T), Length(T), 2, A, B);
  AssertEquals('Line break: nothing selected', A, B);
  AssertEquals('Past the end: the last word', 'cd', UTF8Encode(WordAtText(T, 99)));
  T := 'a ' + WideChar($D83D) + WideChar($DE00) + ' b';
  AssertEquals('Emoji, second half clicked', 2, Length(WordAtText(T, 3)));
  WordAt(nil, 0, 0, A, B);
  AssertEquals('Empty text', 0, B - A);
end;

initialization
  RegisterTest(TWordBreakTest);
  RegisterTest(TSearchTest);
  RegisterTest(TSearchHistoryTest);
  RegisterTest(TNotebookSearchTest);

end.
