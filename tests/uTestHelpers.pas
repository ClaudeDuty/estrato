unit uTestHelpers;

{ Shared helpers for the test units. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uCrypto;

{ A unique, not yet existing path in the temp folder. }
function TempNotebookPath: string;
{ Deletes the file and any SQLite side file, ignoring errors. }
procedure DeleteNotebookFiles(const FileName: string);
{ Cheap Argon2id cost for tests that do not measure performance. }
function CheapKdf: TKdfParams;
{ True if the ASCII text appears anywhere in the file's raw bytes. }
function FileContainsAscii(const FileName, Text: string): Boolean;
function ReadFileBytes(const FileName: string): TBytes;
function BytesToAscii(const B: TBytes): string;
procedure CopyFileBytes(const Source, Dest: string);
{ tests\fixtures\ next to the bin\ folder of the running executable. }
function FixturesDir: string;

implementation

uses
  Classes;

function TempNotebookPath: string;
var
  G: TGUID;
begin
  CreateGUID(G);
  Result := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'estrato-test-' +
    LowerCase(Copy(GUIDToString(G), 2, 36)) + '.estrato';
end;

procedure DeleteNotebookFiles(const FileName: string);
var
  Search: TSearchRec;
  Dir: string;
begin
  DeleteFile(FileName);
  DeleteFile(FileName + '-journal');
  // Migration backups: <name>.v<N>-backup[-<M>]
  Dir := ExtractFilePath(FileName);
  if FindFirst(FileName + '.v*-backup*', faAnyFile, Search) = 0 then
  try
    repeat
      DeleteFile(Dir + Search.Name);
    until FindNext(Search) <> 0;
  finally
    FindClose(Search);
  end;
end;

function CheapKdf: TKdfParams;
begin
  Result := KdfParams(1024, 1, 1);
end;

function ReadFileBytes(const FileName: string): TBytes;
var
  Stream: TFileStream;
begin
  Result := nil;
  Stream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Result, Stream.Size);
    if Stream.Size > 0 then
      Stream.ReadBuffer(Result[0], Stream.Size);
  finally
    Stream.Free;
  end;
end;

procedure CopyFileBytes(const Source, Dest: string);
var
  Data: TBytes;
  Stream: TFileStream;
begin
  Data := ReadFileBytes(Source);
  Stream := TFileStream.Create(Dest, fmCreate);
  try
    if Length(Data) > 0 then
      Stream.WriteBuffer(Data[0], Length(Data));
  finally
    Stream.Free;
  end;
end;

function FixturesDir: string;
begin
  Result := ExpandFileName(ExtractFilePath(ParamStr(0)) + '..' + PathDelim +
    'tests' + PathDelim + 'fixtures' + PathDelim);
end;

function BytesToAscii(const B: TBytes): string;
begin
  Result := '';
  SetLength(Result, Length(B));
  if Length(B) > 0 then
    Move(B[0], Result[1], Length(B));
end;

function FileContainsAscii(const FileName, Text: string): Boolean;
var
  Data: TBytes;
  I, J: Integer;
begin
  Result := False;
  Data := ReadFileBytes(FileName);
  for I := 0 to Length(Data) - Length(Text) do
  begin
    J := 1;
    while (J <= Length(Text)) and (Data[I + J - 1] = Ord(Text[J])) do
      Inc(J);
    if J > Length(Text) then
      Exit(True);
  end;
end;

end.
