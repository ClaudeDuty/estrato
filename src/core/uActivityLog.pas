unit uActivityLog;

(* RF70-RF75: encrypted, append-only activity log.

  Each row of activity_log is sealed with the object subkey,
    AAD = "estrato/v1/activity/<seq>"
  over compact JSON:
    {"v":1,"time":"<UTC>","host":"<computer name>","event":"<event>",
     "page":"<page id or empty>","detail":"<text>","number":<int>,"at":"<UTC or empty>"}

  Records never hold titles or text (RF72), only page ids, so a purge never
  needs to touch the log. There is no way to edit or delete records. *)

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uVault;

type
  EActivityError = class(Exception);

  TActivityEvent = (
    aeOpen,              // notebook opened (detail: '')
    aeLock,              // detail: 'manual' or 'auto'
    aeUnlock,
    aeEditBegin,         // page
    aeEditEnd,           // page; detail: 'committed', 'draft' or 'discarded'
    aeCommit,            // page; detail: commit kind; number: commit seq
    aeFailedAttempts,    // number: wrong passwords; at: time of the last one (RF73)
    aePasswordChanged,   // number: slot id
    aePasswordAdded,     // number: slot id
    aePasswordRemoved,   // number: slot id
    aeRecoveryKeyAdded,  // number: slot id
    aeRekey,             // number: slots kept
    aeMigrate,           // detail: backup file name; number: new format version
    aeVerify,            // number: issues found
    aePurge, aeImport, aeExport, aeBackup,  // later phases
    aeSearchCleared      // format version 3: the search history was cleared (RF35)
  );
  TActivityEvents = set of TActivityEvent;

  TActivityRecord = record
    Seq: Int64;
    Time: string;    // UTC, YYYY-MM-DDThh:mm:ssZ (RF71)
    Host: string;    // computer name (RF71)
    Event: TActivityEvent;
    PageId: string;
    Detail: string;
    Number: Int64;
    At: string;
  end;
  TActivityRecordArray = array of TActivityRecord;

  TActivityFilter = record
    Events: TActivityEvents;  // [] = any
    PageId: string;           // '' = any
    FromUtc, ToUtc: string;   // '' = open; inclusive
    Limit: Integer;           // 0 = no limit
  end;

  TActivityLog = class
  private
    FVault: TVault;
    function Aad(Seq: Int64): TBytes;
    function Decode(Seq: Int64; const Plain: TBytes): TActivityRecord;
  public
    { Does not own the vault. }
    constructor Create(AVault: TVault);
    { Appends a record. Inside an open transaction it joins it (so a
      commit and its record are written together); otherwise it uses its
      own. Returns the record's seq. }
    function Add(Event: TActivityEvent; const PageId: string = '';
      const Detail: string = ''; Number: Int64 = 0; const At: string = ''): Int64;
    { Matching records, newest first. }
    function Query(const Filter: TActivityFilter): TActivityRecordArray;
    { The "open" before the most recent one (RF74). False if none. }
    function PreviousOpen(out Rec: TActivityRecord): Boolean;
    function Count: Integer;
  end;

function ActivityEventName(Event: TActivityEvent): string;
function DefaultActivityFilter: TActivityFilter;
{ COMPUTERNAME (Windows) or HOSTNAME, or '?'. }
function ComputerName: string;

implementation

uses
  fpjson, jsonparser, uCrypto, uStore, uRepo;

resourcestring
  SActivityCorrupt = 'Record %d of the activity log is damaged.';

const
  EventNames: array[TActivityEvent] of string = ('open', 'lock', 'unlock',
    'edit_begin', 'edit_end', 'commit', 'failed_attempts', 'password_changed',
    'password_added', 'password_removed', 'recovery_key_added', 'rekey',
    'migrate', 'verify', 'purge', 'import', 'export', 'backup', 'search_cleared');

function ActivityEventName(Event: TActivityEvent): string;
begin
  Result := EventNames[Event];
end;

function DefaultActivityFilter: TActivityFilter;
begin
  Result := Default(TActivityFilter);
end;

function ComputerName: string;
begin
  Result := GetEnvironmentVariable('COMPUTERNAME');
  if Result = '' then
    Result := GetEnvironmentVariable('HOSTNAME');
  if Result = '' then
    Result := '?';
end;

function EventFromName(const S: string; out Event: TActivityEvent): Boolean;
var
  E: TActivityEvent;
begin
  for E := Low(TActivityEvent) to High(TActivityEvent) do
    if EventNames[E] = S then
    begin
      Event := E;
      Exit(True);
    end;
  Event := aeOpen;
  Result := False;
end;

{ TActivityLog }

constructor TActivityLog.Create(AVault: TVault);
begin
  inherited Create;
  FVault := AVault;
end;

function TActivityLog.Aad(Seq: Int64): TBytes;
begin
  Result := AsciiBytes('estrato/v1/activity/' + IntToStr(Seq));
end;

function TActivityLog.Add(Event: TActivityEvent; const PageId: string;
  const Detail: string; Number: Int64; const At: string): Int64;
var
  Root: TJSONObject;
  Text: TJSONStringType;
  Plain: TBytes;
  OwnTransaction: Boolean;
  Store: TStore;
begin
  Root := TJSONObject.Create;
  try
    Root.Add('v', 1);
    Root.Add('time', UtcNowIso);
    Root.Add('host', TJSONStringType(UTF8String(ComputerName)));
    Root.Add('event', EventNames[Event]);
    Root.Add('page', PageId);
    Root.Add('detail', TJSONStringType(UTF8String(Detail)));
    Root.Add('number', Number);
    Root.Add('at', At);
    TJSONData.CompressedJSON := True;
    Text := Root.AsJSON;
  finally
    Root.Free;
  end;
  Plain := nil;
  SetLength(Plain, Length(Text));
  if Length(Text) > 0 then
    Move(Text[1], Plain[0], Length(Text));

  Store := FVault.Store;
  OwnTransaction := not Store.InTransaction;
  if OwnTransaction then
    Store.BeginWrite;
  try
    // The seq is only known inside the transaction; the AAD needs it.
    Result := Store.LastSeqRow(stActivityLog) + 1;
    Store.InsertSeqRow(stActivityLog, Result,
      FVault.SealWith(vkObject, Aad(Result), Plain));
    if OwnTransaction then
      Store.Commit;
  except
    if OwnTransaction then
      Store.Rollback;
    raise;
  end;
end;

function TActivityLog.Decode(Seq: Int64; const Plain: TBytes): TActivityRecord;
var
  Text: TJSONStringType;
  Parsed, Item: TJSONData;
  Root: TJSONObject;

  procedure Bad;
  begin
    raise EActivityError.CreateFmt(SActivityCorrupt, [Seq]);
  end;

  function Str(const Name: string): string;
  begin
    Item := Root.Find(Name);
    if (Item = nil) or (Item.JSONType <> jtString) then
      Bad;
    Result := string(UTF8String(Item.AsString));
  end;

begin
  Result := Default(TActivityRecord);
  Result.Seq := Seq;
  Text := '';
  SetLength(Text, Length(Plain));
  if Length(Plain) > 0 then
    Move(Plain[0], Text[1], Length(Plain));
  try
    Parsed := GetJSON(Text);
  except
    Parsed := nil;
  end;
  if (Parsed = nil) or (Parsed.JSONType <> jtObject) then
  begin
    Parsed.Free;
    Bad;
  end;
  try
    Root := TJSONObject(Parsed);
    Result.Time := Str('time');
    Result.Host := Str('host');
    if not EventFromName(Str('event'), Result.Event) then
      Bad;
    Result.PageId := Str('page');
    Result.Detail := Str('detail');
    Item := Root.Find('number');
    if (Item = nil) or (Item.JSONType <> jtNumber) then
      Bad;
    Result.Number := Item.AsInt64;
    Result.At := Str('at');
  finally
    Parsed.Free;
  end;
end;

function TActivityLog.Query(const Filter: TActivityFilter): TActivityRecordArray;
var
  Rows: TSeqPayloadArray;
  Rec: TActivityRecord;
  Plain: TBytes;
  I, N: Integer;
begin
  Result := nil;
  N := 0;
  Rows := FVault.Store.LoadSeqRows(stActivityLog);
  for I := High(Rows) downto 0 do
  begin
    try
      Plain := FVault.OpenWith(vkObject, Aad(Rows[I].Seq), Rows[I].Payload);
    except
      on ECryptoAuthError do
        raise EActivityError.CreateFmt(SActivityCorrupt, [Rows[I].Seq]);
    end;
    Rec := Decode(Rows[I].Seq, Plain);
    if (Filter.Events <> []) and not (Rec.Event in Filter.Events) then
      Continue;
    if (Filter.PageId <> '') and (Rec.PageId <> Filter.PageId) then
      Continue;
    if (Filter.FromUtc <> '') and (Rec.Time < Filter.FromUtc) then
      Continue;
    if (Filter.ToUtc <> '') and (Rec.Time > Filter.ToUtc) then
      Continue;
    SetLength(Result, N + 1);
    Result[N] := Rec;
    Inc(N);
    if (Filter.Limit > 0) and (N >= Filter.Limit) then
      Break;
  end;
end;

function TActivityLog.PreviousOpen(out Rec: TActivityRecord): Boolean;
var
  Filter: TActivityFilter;
  Opens: TActivityRecordArray;
begin
  Filter := DefaultActivityFilter;
  Filter.Events := [aeOpen];
  Filter.Limit := 2;
  Opens := Query(Filter);
  Result := Length(Opens) = 2;
  if Result then
    Rec := Opens[1]
  else
    Rec := Default(TActivityRecord);
end;

function TActivityLog.Count: Integer;
begin
  Result := Length(FVault.Store.LoadSeqRows(stActivityLog));
end;

end.
