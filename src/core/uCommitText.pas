unit uCommitText;

{ RF65: commit descriptions are stored as kind + parameters and put into
  words only when shown, in the current language. Titles come from the
  trees of the commit (and of its parent, for renames); a title that cannot
  be read shows as a placeholder. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uRepo;

{ e.g. 'Renamed "Ideas" to "Projects"'. Never raises for a missing title. }
function DescribeCommit(Repo: TRepository; const Info: TCommitInfo): string;
{ The commit time in local time, formatted for the current locale (RF63). }
function FormatCommitTime(const Info: TCommitInfo): string;
{ A UTC time (YYYY-MM-DDThh:mm:ssZ) in local time, for the current locale. }
function FormatUtcTime(const Utc: string): string;

implementation

uses
  DateUtils, uNotebook, uObjects;

resourcestring
  SCreated = 'Created "%s"';
  SEdited = 'Edited "%s"';
  SRenamed = 'Renamed "%s" to "%s"';
  SMovedTo = 'Moved "%s" to "%s"';
  SMovedToTop = 'Moved "%s" to the top level';
  SReordered = 'Changed the position of "%s"';
  SDeleted = 'Moved "%s" to the Trash';
  SDeletedWithSubpages = 'Moved "%s" and its subpages to the Trash';
  SRestored = 'Restored "%s" from the Trash';
  SReverted = 'Restored "%s" to the version of %s';
  SMissingTitle = '(title missing)';
  SRestoredNotebook = 'Restored the notebook to version #%d';
  SUnknownTitle = '(unknown page)';
  SReplacedOnePage = 'Replaced "%s" with "%s" in 1 page';
  SReplacedPages = 'Replaced "%s" with "%s" in %d pages';
  STermMissing = '(term missing)';

const
  TermLength = 40;  // longer terms are cut in the description

function FormatUtcTime(const Utc: string): string;
var
  Value: TDateTime;
begin
  if TryParseUtcIso(Utc, Value) then
    Result := DateTimeToStr(UniversalTimeToLocal(Value))
  else
    Result := Utc;
end;

function FormatCommitTime(const Info: TCommitInfo): string;
begin
  Result := FormatUtcTime(Info.Time);
end;

{ Title of PageId in the tree of CommitHash, or a placeholder. }
function TitleAt(Repo: TRepository; const CommitHash: TBytes;
  const PageId: string): string;
var
  Tree: TNotebookTree;
  Page: TPageEntry;
begin
  if Length(CommitHash) = 0 then
    Exit(SUnknownTitle);
  Tree := Repo.LoadTreeAt(CommitHash);
  try
    if not Tree.Find(PageId, Page) then
      Exit(SUnknownTitle);
    try
      Result := Repo.GetTitle(Page);
    except
      on EObjectMissing do
        Result := SMissingTitle;
    end;
  finally
    Tree.Free;
  end;
end;

{ A replace term, on one line and cut at TermLength characters. }
function ShortTerm(Repo: TRepository; const Id: TBytes): string;
var
  Term: UnicodeString;
  I: Integer;
begin
  try
    Term := UTF8Decode(Repo.GetTerm(Id));
  except
    on EObjectMissing do
      Exit(STermMissing);
  end;
  for I := 1 to Length(Term) do
    if (Term[I] = #13) or (Term[I] = #10) or (Term[I] = #9) then
      Term[I] := ' ';
  if Length(Term) > TermLength then
    Term := Copy(Term, 1, TermLength - 1) + UnicodeString(#$2026);
  Result := UTF8Encode(Term);
end;

function DescribeCommit(Repo: TRepository; const Info: TCommitInfo): string;
var
  Title: string;
begin
  Title := TitleAt(Repo, Info.Hash, Info.PageId);
  case Info.Kind of
    ckCreate:
      Result := Format(SCreated, [Title]);
    ckEdit:
      Result := Format(SEdited, [Title]);
    ckRename:
      Result := Format(SRenamed, [TitleAt(Repo, Info.ParentHash, Info.PageId), Title]);
    ckMove:
      if Info.ToParent = '' then
        Result := Format(SMovedToTop, [Title])
      else
        Result := Format(SMovedTo, [Title, TitleAt(Repo, Info.Hash, Info.ToParent)]);
    ckReorder:
      Result := Format(SReordered, [Title]);
    ckDelete:
      if Info.WithChildren then
        Result := Format(SDeletedWithSubpages, [Title])
      else
        Result := Format(SDeleted, [Title]);
    ckRestore:
      Result := Format(SRestored, [Title]);
    ckRevert:
      Result := Format(SReverted, [Title,
        FormatCommitTime(Repo.ReadCommit(Info.Source))]);
    ckRestoreNotebook:
      Result := Format(SRestoredNotebook, [Repo.ReadCommit(Info.Source).Seq]);
    ckReplace:
      if Length(Info.ReplacePages) = 1 then
        Result := Format(SReplacedOnePage, [ShortTerm(Repo, Info.ReplaceFind),
          ShortTerm(Repo, Info.ReplaceWith)])
      else
        Result := Format(SReplacedPages, [ShortTerm(Repo, Info.ReplaceFind),
          ShortTerm(Repo, Info.ReplaceWith), Length(Info.ReplacePages)]);
  else
    Result := '';
  end;
end;

end.
