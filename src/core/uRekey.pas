unit uRekey;

{ RF07 (decision L): a new master key re-encrypts the whole notebook.

  In one transaction:
  1. every object reachable from the history is re-sealed under the new
     keys; its id changes (HMAC with the new blob-id key);
  2. every tree is rewritten with the new ids;
  3. the chain is rebuilt in the same order with the same content: new
     tree ids, message ids and revert sources, new parent links and new
     hashes; HEAD moves to the new last hash;
  4. drafts (base commit remapped), the activity log and the search
     history are re-sealed;
  5. the vault replaces the key slots (only the ones kept).
  The vault switches to the new keys only after the commit. Any wrong
  password, or any error, changes nothing.

  Objects that no commit references (orphans) are dropped: nothing can
  reach them. Objects already missing (purged) stay missing. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uCrypto, uVault;

procedure RekeyNotebook(Vault: TVault; const Keep: TSlotPasswordArray;
  const Kdf: TKdfParams);

implementation

uses
  Classes, uBytes, uStore, uObjects, uNotebook, uRepo, uDrafts;

type
  { old id (hex) -> new id; the new payload is collected for writing. }
  TRekeyState = class
  private
    FOldHex: TStringList;       // sorted; Objects[] = index into FNewIds
    FNewIds: TBytesArray;
    FNewObjectIds: TBytesArray; // objects to write
    FNewPayloads: TBytesArray;
  public
    constructor Create;
    destructor Destroy; override;
    function Lookup(const OldId: TBytes; out NewId: TBytes): Boolean;
    procedure Remember(const OldId, NewId: TBytes);
    procedure AddObject(const Id, Payload: TBytes);
  end;

constructor TRekeyState.Create;
begin
  inherited Create;
  FOldHex := TStringList.Create;
  FOldHex.Sorted := True;
  FOldHex.Duplicates := dupError;
end;

destructor TRekeyState.Destroy;
begin
  FOldHex.Free;
  inherited Destroy;
end;

function TRekeyState.Lookup(const OldId: TBytes; out NewId: TBytes): Boolean;
var
  Index: Integer;
begin
  Result := FOldHex.Find(BytesToHex(OldId), Index);
  if Result then
    NewId := FNewIds[PtrInt(FOldHex.Objects[Index])]
  else
    NewId := nil;
end;

procedure TRekeyState.Remember(const OldId, NewId: TBytes);
begin
  SetLength(FNewIds, Length(FNewIds) + 1);
  FNewIds[High(FNewIds)] := NewId;
  FOldHex.AddObject(BytesToHex(OldId), TObject(PtrInt(High(FNewIds))));
end;

procedure TRekeyState.AddObject(const Id, Payload: TBytes);
begin
  SetLength(FNewObjectIds, Length(FNewObjectIds) + 1);
  FNewObjectIds[High(FNewObjectIds)] := Id;
  SetLength(FNewPayloads, Length(FNewPayloads) + 1);
  FNewPayloads[High(FNewPayloads)] := Payload;
end;

procedure RekeyNotebook(Vault: TVault; const Keep: TSlotPasswordArray;
  const Kdf: TKdfParams);
var
  Plan: TRekeyPlan;
  Store: TStore;
  Repo: TRepository;
  Objects: TObjectStore;
  Drafts: TDrafts;
  State: TRekeyState;
  CommitMap: TRekeyState;  // old commit hash -> new commit hash
  Seqs: TInt64Array;
  NewCommits: array of TCommitRecord;
  Rec: TCommitRecord;
  Info: TCommitInfo;
  Tree: TNotebookTree;
  Page: TPageEntry;
  PrevNewHash, Mapped: TBytes;
  TreesAdded: TStringList;
  DraftIds: TStringArray;
  Draft: TDraft;
  Rows: TSeqPayloadArray;
  Table: TSeqTable;
  I, J: Integer;

  { Re-seals one object under the new keys (once) and returns its new id.
    A missing object keeps its old id: it stays missing. }
  function Remap(Kind: TObjectKind; const OldId: TBytes): TBytes;
  var
    Plain: TBytes;
  begin
    if Length(OldId) = 0 then
      Exit(nil);
    if State.Lookup(OldId, Result) then
      Exit;
    try
      Plain := Objects.Get(Kind, OldId);
    except
      on EObjectMissing do
      begin
        State.Remember(OldId, OldId);
        Exit(OldId);
      end;
    end;
    Result := Vault.PlanMac(Plan, vkBlobId,
      ConcatBytes(AsciiBytes(ObjectKindName(Kind) + #0), Plain));
    State.AddObject(Result, Vault.PlanSeal(Plan, vkObject,
      ObjectAad(Kind, Result), EncodeEnvelope(Plain)));
    State.Remember(OldId, Result);
  end;

  function SealSeqRow(T: TSeqTable; Seq: Int64; const Payload: TBytes): TBytes;
  var
    Aad: TBytes;
  begin
    if T = stActivityLog then
      Aad := AsciiBytes('estrato/v1/activity/' + IntToStr(Seq))
    else
      Aad := AsciiBytes('estrato/v1/search/' + IntToStr(Seq));
    Result := Vault.PlanSeal(Plan, vkObject, Aad,
      Vault.OpenWith(vkObject, Aad, Payload));
  end;

begin
  Plan := Vault.PrepareRekey(Keep, Kdf);  // verifies all passwords first
  Store := Vault.Store;
  Repo := TRepository.Create(Vault);
  Objects := TObjectStore.Create(Vault);
  Drafts := TDrafts.Create(Vault, Repo);
  State := TRekeyState.Create;
  CommitMap := TRekeyState.Create;
  TreesAdded := TStringList.Create;
  TreesAdded.Sorted := True;
  try
    try
      // 1-3. Rebuild the chain in memory, reading with the old keys.
      Seqs := Store.CommitSeqs;
      NewCommits := nil;
      SetLength(NewCommits, Length(Seqs));
      PrevNewHash := nil;
      for I := 0 to High(Seqs) do
      begin
        Store.GetCommitBySeq(Seqs[I], Rec);
        Info := Repo.ReadCommit(Rec.Hash);

        Tree := TNotebookTree.FromJson(Objects.Get(okTree, Info.TreeId));
        try
          for J := 0 to Tree.Count - 1 do
          begin
            Page := Tree[J];
            Page.TitleId := Remap(okTitle, Page.TitleId);
            Page.ContentId := Remap(okContent, Page.ContentId);
            Tree.Update(Page);
          end;
          NewCommits[I].TreeId := Vault.PlanMac(Plan, vkBlobId,
            ConcatBytes(AsciiBytes(ObjectKindName(okTree) + #0), Tree.ToJson));
          // Same tree in several commits: store it once.
          if TreesAdded.IndexOf(BytesToHex(NewCommits[I].TreeId)) < 0 then
          begin
            State.AddObject(NewCommits[I].TreeId, Vault.PlanSeal(Plan, vkObject,
              ObjectAad(okTree, NewCommits[I].TreeId), EncodeEnvelope(Tree.ToJson)));
            TreesAdded.Add(BytesToHex(NewCommits[I].TreeId));
          end;
        finally
          Tree.Free;
        end;

        Info.MessageId := Remap(okMessage, Info.MessageId);
        if Info.Kind = ckReplace then
        begin
          Info.ReplaceFind := Remap(okMessage, Info.ReplaceFind);
          Info.ReplaceWith := Remap(okMessage, Info.ReplaceWith);
        end;
        // Sources are earlier commits, already mapped. (A separate variable:
        // an "out" argument must not alias the input.)
        if (Info.Kind in [ckRevert, ckRestoreNotebook]) and
          CommitMap.Lookup(Info.Source, Mapped) then
          Info.Source := Mapped;

        NewCommits[I].Seq := Rec.Seq;
        NewCommits[I].ParentHash := PrevNewHash;
        NewCommits[I].Payload := Vault.PlanSeal(Plan, vkObject,
          Repo.CommitAad(Rec.Seq, PrevNewHash, NewCommits[I].TreeId),
          Repo.EncodePayload(Info));
        NewCommits[I].Hash := Repo.ComputeHash(PrevNewHash, NewCommits[I].TreeId,
          NewCommits[I].Payload);
        CommitMap.Remember(Rec.Hash, NewCommits[I].Hash);
        PrevNewHash := NewCommits[I].Hash;
      end;

      // Everything below writes; one transaction.
      Store.BeginWrite;
      try
        Store.DeleteAllObjects;
        for I := 0 to High(State.FNewObjectIds) do
          Store.PutObject(State.FNewObjectIds[I], State.FNewPayloads[I]);
        Store.DeleteAllCommits;
        for I := 0 to High(NewCommits) do
          Store.InsertCommit(NewCommits[I]);
        if Length(NewCommits) > 0 then
          Store.SetRef(HeadRef, PrevNewHash);

        // 4. Drafts, activity log, search history.
        DraftIds := Store.DraftPageIds;
        for I := 0 to High(DraftIds) do
        begin
          Drafts.Load(DraftIds[I], Draft);
          if CommitMap.Lookup(Draft.BaseCommit, Mapped) then
            Draft.BaseCommit := Mapped;
          Store.PutDraft(DraftIds[I], Vault.PlanSeal(Plan, vkObject,
            Drafts.Aad(DraftIds[I]), EncodeEnvelope(Drafts.Encode(Draft))));
        end;
        for Table := Low(TSeqTable) to High(TSeqTable) do
        begin
          Rows := Store.LoadSeqRows(Table);
          for I := 0 to High(Rows) do
            Store.ReplaceSeqRow(Table, Rows[I].Seq,
              SealSeqRow(Table, Rows[I].Seq, Rows[I].Payload));
        end;

        // 5. Key slots.
        Vault.ApplyRekeySlots(Plan);
        Store.Commit;
      except
        Store.Rollback;
        raise;
      end;
    except
      WipeRekeyPlan(Plan);
      raise;
    end;
    // 6. Only now use the new keys.
    Vault.FinishRekey(Plan);
  finally
    TreesAdded.Free;
    CommitMap.Free;
    State.Free;
    Drafts.Free;
    Objects.Free;
    Repo.Free;
  end;
end;

end.
