unit uTestNotebookTree;

{ Tests for uNotebook: the page tree and its strict JSON encoding. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpcunit, testregistry, uBytes, uNotebook, uTestHelpers;

type
  TNotebookTreeTest = class(TTestCase)
  published
    procedure TestEmptyTreeRoundTrip;
    procedure TestJsonRoundTrip;
    procedure TestCanonicalEncoding;
    procedure TestChildrenSorted;
    procedure TestAddRejectsDuplicateAndMissingParent;
    procedure TestIsAncestor;
    procedure TestCloneIsIndependent;
    procedure TestParserRejectsBadInput;
    procedure TestValidUuid;
  end;

implementation

const
  // Ids start with different letters: sorting and seeds depend on it.
  IdA = 'aaaaaaaa-1111-4111-8111-111111111111';
  IdB = 'bbbbbbbb-2222-4222-8222-222222222222';
  IdC = 'cccccccc-3333-4333-8333-333333333333';
  IdD = 'dddddddd-4444-4444-8444-444444444444';
  When = '2026-12-02T15:00:00Z';

function ObjId(Seed: Byte): TBytes;
begin
  Result := nil;
  SetLength(Result, 32);
  FillChar(Result[0], 32, Seed);
end;

function MakePage(const Id, Parent: string; Order: Integer): TPageEntry;
begin
  Result := Default(TPageEntry);
  Result.Id := Id;
  Result.ParentId := Parent;
  Result.SortOrder := Order;
  Result.TitleId := ObjId(Ord(Id[1]));
  Result.ContentId := ObjId(Ord(Id[1]) + 100);
  Result.Deleted := False;
  Result.CreatedAt := When;
  Result.ModifiedAt := When;
end;

function JsonText(const B: TBytes): string;
begin
  Result := BytesToAscii(B);
end;

function JsonBytes(const S: string): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(S));
  if Length(S) > 0 then
    Move(S[1], Result[0], Length(S));
end;

procedure TNotebookTreeTest.TestEmptyTreeRoundTrip;
var
  Tree, Back: TNotebookTree;
begin
  Tree := TNotebookTree.Create;
  try
    Back := TNotebookTree.FromJson(Tree.ToJson);
    try
      AssertEquals('No pages', 0, Back.Count);
    finally
      Back.Free;
    end;
  finally
    Tree.Free;
  end;
end;

procedure TNotebookTreeTest.TestJsonRoundTrip;
var
  Tree, Back: TNotebookTree;
  P, Q: TPageEntry;
begin
  Tree := TNotebookTree.Create;
  try
    Tree.Add(MakePage(IdA, '', 0));
    P := MakePage(IdB, IdA, 7);
    P.Deleted := True;
    P.ModifiedAt := '2026-12-03T08:30:00Z';
    Tree.Add(P);
    Back := TNotebookTree.FromJson(Tree.ToJson);
    try
      AssertEquals('Two pages', 2, Back.Count);
      AssertTrue('Page B found', Back.Find(IdB, Q));
      AssertEquals('parent', IdA, Q.ParentId);
      AssertEquals('order', 7, Q.SortOrder);
      AssertTrue('deleted', Q.Deleted);
      AssertEquals('created', When, Q.CreatedAt);
      AssertEquals('modified', '2026-12-03T08:30:00Z', Q.ModifiedAt);
      AssertTrue('title id', BytesEqual(P.TitleId, Q.TitleId));
      AssertTrue('content id', BytesEqual(P.ContentId, Q.ContentId));
      AssertEquals('Same bytes again', JsonText(Tree.ToJson), JsonText(Back.ToJson));
    finally
      Back.Free;
    end;
  finally
    Tree.Free;
  end;
end;

procedure TNotebookTreeTest.TestCanonicalEncoding;
var
  T1, T2: TNotebookTree;
begin
  T1 := TNotebookTree.Create;
  T2 := TNotebookTree.Create;
  try
    T1.Add(MakePage(IdA, '', 0));
    T1.Add(MakePage(IdC, IdA, 1));
    T1.Add(MakePage(IdB, IdA, 0));
    T2.Add(MakePage(IdA, '', 0));
    T2.Add(MakePage(IdB, IdA, 0));
    T2.Add(MakePage(IdC, IdA, 1));
    AssertEquals('Insertion order does not change the bytes',
      JsonText(T1.ToJson), JsonText(T2.ToJson));
    AssertTrue('Compact JSON (no spaces)', Pos(' ', JsonText(T1.ToJson)) = 0);
  finally
    T1.Free;
    T2.Free;
  end;
end;

procedure TNotebookTreeTest.TestChildrenSorted;
var
  Tree: TNotebookTree;
  Kids: TPageIndexArray;
  P: TPageEntry;
begin
  Tree := TNotebookTree.Create;
  try
    Tree.Add(MakePage(IdA, '', 0));
    Tree.Add(MakePage(IdB, IdA, 2));
    Tree.Add(MakePage(IdC, IdA, 0));
    P := MakePage(IdD, IdA, 1);
    P.Deleted := True;
    Tree.Add(P);

    Kids := Tree.Children(IdA, False);
    AssertEquals('Deleted child hidden', 2, Length(Kids));
    AssertEquals('First by order', IdC, Tree[Kids[0]].Id);
    AssertEquals('Second by order', IdB, Tree[Kids[1]].Id);

    Kids := Tree.Children(IdA, True);
    AssertEquals('Deleted child included', 3, Length(Kids));
    AssertEquals('Deleted child in its place', IdD, Tree[Kids[1]].Id);

    Kids := Tree.Children('', False);
    AssertEquals('One top-level page', 1, Length(Kids));
  finally
    Tree.Free;
  end;
end;

procedure TNotebookTreeTest.TestAddRejectsDuplicateAndMissingParent;
var
  Tree: TNotebookTree;
begin
  Tree := TNotebookTree.Create;
  try
    Tree.Add(MakePage(IdA, '', 0));
    try
      Tree.Add(MakePage(IdA, '', 1));
      Fail('Duplicate id');
    except
      on ETreeError do
        ; // expected
    end;
    try
      Tree.Add(MakePage(IdB, IdC, 0));
      Fail('Unknown parent');
    except
      on ETreeError do
        ; // expected
    end;
    try
      Tree.Update(MakePage(IdD, '', 0));
      Fail('Update of a missing page');
    except
      on ETreeError do
        ; // expected
    end;
  finally
    Tree.Free;
  end;
end;

procedure TNotebookTreeTest.TestIsAncestor;
var
  Tree: TNotebookTree;
begin
  Tree := TNotebookTree.Create;
  try
    Tree.Add(MakePage(IdA, '', 0));
    Tree.Add(MakePage(IdB, IdA, 0));
    Tree.Add(MakePage(IdC, IdB, 0));
    AssertTrue('Grandparent', Tree.IsAncestor(IdA, IdC));
    AssertTrue('Parent', Tree.IsAncestor(IdB, IdC));
    AssertFalse('Child is not an ancestor', Tree.IsAncestor(IdC, IdA));
    AssertFalse('Not its own ancestor', Tree.IsAncestor(IdA, IdA));
  finally
    Tree.Free;
  end;
end;

procedure TNotebookTreeTest.TestCloneIsIndependent;
var
  Tree, Copy1: TNotebookTree;
  P: TPageEntry;
begin
  Tree := TNotebookTree.Create;
  try
    Tree.Add(MakePage(IdA, '', 0));
    Copy1 := Tree.Clone;
    try
      P := MakePage(IdA, '', 5);
      Copy1.Update(P);
      AssertTrue('Original found', Tree.Find(IdA, P));
      AssertEquals('Original unchanged', 0, P.SortOrder);
    finally
      Copy1.Free;
    end;
  finally
    Tree.Free;
  end;
end;

procedure TNotebookTreeTest.TestParserRejectsBadInput;
var
  Tree: TNotebookTree;
  Good: string;
  Bad: array of string;
  I: Integer;

  procedure AddBad(const S: string);
  begin
    SetLength(Bad, Length(Bad) + 1);
    Bad[High(Bad)] := S;
  end;

  function Swap(const OldText, NewText: string): string;
  begin
    Result := StringReplace(Good, OldText, NewText, []);
    AssertTrue('Test setup: "' + OldText + '" found', Result <> Good);
  end;

begin
  Tree := TNotebookTree.Create;
  try
    Tree.Add(MakePage(IdA, '', 0));
    Tree.Add(MakePage(IdB, IdA, 1));
    Good := JsonText(Tree.ToJson);
  finally
    Tree.Free;
  end;
  // Sanity: the good text parses.
  TNotebookTree.FromJson(JsonBytes(Good)).Free;

  Bad := nil;
  AddBad('');
  AddBad('not json');
  AddBad('[]');
  AddBad(Swap('"v":1', '"v":2'));                       // unknown version
  AddBad(Swap('"v":1', '"v":1,"x":0'));                 // extra root key
  AddBad(Swap('"order":1', '"order":1.5'));             // order not integer
  AddBad(Swap('"deleted":false', '"deleted":0'));       // wrong type
  AddBad(Swap('"order":0,', ''));                       // missing key
  AddBad(Swap('"id":"' + IdA, '"id":"' + UpperCase(IdA)));  // upper-case id
  AddBad(Swap('"parent":"' + IdA, '"parent":"' + IdC));     // missing parent
  AddBad(Swap('"parent":"' + IdA, '"parent":"' + IdB));     // own parent
  AddBad(StringReplace(Good, BytesToHex(ObjId(Ord(IdA[1]))),
    BytesToHex(ObjId(Ord(IdA[1]))) + '00', []));       // id hex too long
  // A <-> B cycle: A's parent is B and B's parent is A.
  AddBad(Swap('"id":"' + IdA + '","parent":""',
    '"id":"' + IdA + '","parent":"' + IdB + '"'));

  for I := 0 to High(Bad) do
    try
      TNotebookTree.FromJson(JsonBytes(Bad[I])).Free;
      Fail('Should reject: ' + Bad[I]);
    except
      on ETreeError do
        ; // expected
    end;
end;

procedure TNotebookTreeTest.TestValidUuid;
begin
  AssertTrue('Valid', IsValidUuid(IdA));
  AssertFalse('Upper case', IsValidUuid(UpperCase(IdA)));
  AssertFalse('Braces', IsValidUuid('{' + IdA + '}'));
  AssertFalse('Short', IsValidUuid(Copy(IdA, 1, 35)));
  AssertFalse('Hyphen misplaced', IsValidUuid('aaaaaaaa1-111-4111-8111-111111111111'));
end;

initialization
  RegisterTest(TNotebookTreeTest);

end.
