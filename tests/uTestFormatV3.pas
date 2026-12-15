unit uTestFormatV3;

{ Tests for format version 3 (phase 5.2, decision CB): the replace commit
  payload and the search_cleared log event (notebook restores are tested in
  uTestRestoreNotebook). The migration from version 2 is tested with the v2
  fixture (uTestFixtures). }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpcunit, testregistry, uCrypto, uBytes, uSession, uRepo, uActivityLog,
  uSearchHistory, uTestHelpers;

type
  TFormatV3Test = class(TTestCase)
  private
    FPath: string;
    FSession: TSession;
    function RoundTrip(const Info: TCommitInfo): TCommitInfo;
    procedure CheckRejected(const What, Json: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestReplaceRoundTrip;
    procedure TestBadPayloadsRejected;
    procedure TestSearchClearedRecorded;
  end;

implementation

const
  Password = 'format v3 test password';
  PageA = 'aaaaaaaa-1111-4111-8111-111111111111';
  PageB = 'bbbbbbbb-2222-4222-8222-222222222222';
  IdHex1 = '1111111111111111111111111111111111111111111111111111111111111111';
  IdHex2 = '2222222222222222222222222222222222222222222222222222222222222222';

procedure TFormatV3Test.SetUp;
begin
  FPath := TempNotebookPath;
  FSession := TSession.CreateNew(FPath, AsciiBytes(Password), 'Personal', CheapKdf);
end;

procedure TFormatV3Test.TearDown;
begin
  FSession.Free;
  DeleteNotebookFiles(FPath);
end;

function TFormatV3Test.RoundTrip(const Info: TCommitInfo): TCommitInfo;
begin
  Result := Default(TCommitInfo);
  Result.Seq := 7;
  FSession.Repo.DecodePayload(FSession.Repo.EncodePayload(Info), Result);
end;

procedure TFormatV3Test.CheckRejected(const What, Json: string);
var
  Info: TCommitInfo;
  Data: TBytes;
begin
  Data := nil;
  SetLength(Data, Length(Json));
  Move(Json[1], Data[0], Length(Json));
  Info := Default(TCommitInfo);
  try
    FSession.Repo.DecodePayload(Data, Info);
    Fail('Accepted: ' + What);
  except
    on ERepoCorrupt do
      ; // expected
  end;
end;

function Id(const Hex: string): TBytes;
begin
  if not TryHexToBytes(Hex, Result) then
    raise Exception.Create('bad hex in the test');
end;

procedure TFormatV3Test.TestReplaceRoundTrip;
var
  Info, Back: TCommitInfo;
begin
  Info := Default(TCommitInfo);
  Info.Time := '2026-12-03T10:00:00Z';
  Info.Kind := ckReplace;
  Info.PageId := '';
  SetLength(Info.ReplacePages, 2);
  Info.ReplacePages[0] := PageA;
  Info.ReplacePages[1] := PageB;
  Info.ReplaceFind := Id(IdHex1);
  Info.ReplaceWith := Id(IdHex2);
  Back := RoundTrip(Info);
  AssertTrue('Kind', Back.Kind = ckReplace);
  AssertEquals('Kind name', 'replace', CommitKindName(Back.Kind));
  AssertEquals('Two pages', 2, Length(Back.ReplacePages));
  AssertEquals('Second page', PageB, Back.ReplacePages[1]);
  AssertEquals('Term found', IdHex1, BytesToHex(Back.ReplaceFind));
  AssertEquals('New term', IdHex2, BytesToHex(Back.ReplaceWith));
end;

procedure TFormatV3Test.TestBadPayloadsRejected;
const
  Head = '{"v":1,"time":"2026-12-03T10:00:00Z",';
begin
  // Permanent deletion was dropped (decision CI): "purge" is no kind.
  CheckRejected('a purge commit', Head +
    '"kind":"purge","page":"' + PageA + '","params":{"scope":"page","objects":[]},"message":""}');
  CheckRejected('replace without pages', Head +
    '"kind":"replace","page":"","params":{"pages":[],"find":"' + IdHex1 +
    '","with":"' + IdHex2 + '"},"message":""}');
  CheckRejected('replace of an invalid page', Head +
    '"kind":"replace","page":"","params":{"pages":["x"],"find":"' + IdHex1 +
    '","with":"' + IdHex2 + '"},"message":""}');
  CheckRejected('a notebook restore without its source', Head +
    '"kind":"restore_notebook","page":"","params":{},"message":""}');
  CheckRejected('an edit with no page', Head +
    '"kind":"edit","page":"","params":{},"message":""}');
end;

procedure TFormatV3Test.TestSearchClearedRecorded;
var
  Filter: TActivityFilter;
  Recs: TActivityRecordArray;
begin
  FSession.SearchHistory.Add(stkFind, 'secret term');
  FSession.ClearSearchHistory;
  AssertEquals('History empty', 0, Length(FSession.SearchHistory.Terms(stkFind)));
  Filter := DefaultActivityFilter;
  Filter.Events := [aeSearchCleared];
  Recs := FSession.Log.Query(Filter);
  AssertEquals('Recorded once', 1, Length(Recs));
  AssertEquals('Event name', 'search_cleared', ActivityEventName(Recs[0].Event));
  AssertEquals('No term in the record', '', Recs[0].Detail);
  // Read back after reopening, like any other event.
  FreeAndNil(FSession);
  FSession := TSession.Open(FPath, AsciiBytes(Password));
  AssertEquals('Still there', 1, Length(FSession.Log.Query(Filter)));
end;

initialization
  RegisterTest(TFormatV3Test);

end.
