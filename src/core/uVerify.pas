unit uVerify;

{ RF53: integrity check, run on request (decision X).

  Walks every commit in order and checks the sequence, the parent links,
  each hash and payload, that HEAD is the last commit, every tree and every
  object those trees reference (titles, text, messages), the drafts and the
  slot labels. Each object is checked once.

  The report holds structured issues (kind + parameters) so the interface
  can word them in the current language. Objects nobody references
  ("orphans") are counted for information; they are not an error. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uVault;

type
  TVerifyIssueKind = (
    viBrokenChain,      // Seq: a missing seq or a parent link that does not match
    viCorruptCommit,    // Seq: hash or payload does not verify
    viHeadMismatch,     // HEAD is not the last commit
    viMissingObject,    // Seq, Id: referenced object not in the file
    viCorruptObject,    // Seq, Id: object fails to decrypt or decode
    viCorruptTree,      // Seq, Id: tree decrypts but its structure is invalid
    viCorruptDraft,     // Id = page id
    viCorruptSlotLabel  // Seq = slot id
  );

  TVerifyIssue = record
    Kind: TVerifyIssueKind;
    Seq: Int64;   // commit seq (or slot id); 0 when not applicable
    Id: string;   // object id hex, or page id
  end;
  TVerifyIssueArray = array of TVerifyIssue;

  TVerifyReport = record
    Commits: Integer;   // commits checked
    Objects: Integer;   // distinct objects checked
    Drafts: Integer;
    Slots: Integer;
    Orphans: Integer;   // objects referenced by no commit (informational)
    Issues: TVerifyIssueArray;
  end;

function VerifyNotebook(Vault: TVault): TVerifyReport;
function VerifyOk(const Report: TVerifyReport): Boolean;

implementation

uses
  Classes, uCrypto, uBytes, uStore, uObjects, uNotebook, uRepo, uDrafts;

function VerifyOk(const Report: TVerifyReport): Boolean;
begin
  Result := Length(Report.Issues) = 0;
end;

procedure AddIssue(var Report: TVerifyReport; Kind: TVerifyIssueKind;
  Seq: Int64; const Id: string);
begin
  SetLength(Report.Issues, Length(Report.Issues) + 1);
  Report.Issues[High(Report.Issues)].Kind := Kind;
  Report.Issues[High(Report.Issues)].Seq := Seq;
  Report.Issues[High(Report.Issues)].Id := Id;
end;

function VerifyNotebook(Vault: TVault): TVerifyReport;
var
  Report: TVerifyReport;
  Repo: TRepository;
  Objects: TObjectStore;
  Drafts: TDrafts;
  Checked: TStringList;  // hex ids already checked (good or bad)
  Seqs: TInt64Array;
  Rec: TCommitRecord;
  Info: TCommitInfo;
  PrevHash, Head: TBytes;
  AllIds: TBytesArray;
  Tree: TNotebookTree;
  DraftIds: TStringArray;
  Draft: TDraft;
  SlotIds: TSlotIdArray;
  I, J: Integer;

  { Checks one object once; True if it is fine. }
  function CheckObject(Kind: TObjectKind; const Id: TBytes; Seq: Int64): Boolean;
  var
    Hex: string;
    Index: Integer;
  begin
    Result := True;
    if Length(Id) = 0 then
      Exit;
    Hex := BytesToHex(Id);
    if Checked.Find(Hex, Index) then
      Exit;
    Checked.Add(Hex);
    Inc(Report.Objects);
    try
      Objects.Get(Kind, Id);
    except
      on EObjectMissing do
      begin
        AddIssue(Report, viMissingObject, Seq, Hex);
        Result := False;
      end;
      on EObjectCorrupt do
      begin
        AddIssue(Report, viCorruptObject, Seq, Hex);
        Result := False;
      end;
    end;
  end;

begin
  Report := Default(TVerifyReport);
  Repo := TRepository.Create(Vault);
  Objects := TObjectStore.Create(Vault);
  Drafts := TDrafts.Create(Vault, Repo);
  Checked := TStringList.Create;
  try
    Checked.Sorted := True;
    Checked.Duplicates := dupIgnore;

    // 1. The chain, in order.
    Seqs := Vault.Store.CommitSeqs;
    PrevHash := nil;
    for I := 0 to High(Seqs) do
    begin
      Inc(Report.Commits);
      Vault.Store.GetCommitBySeq(Seqs[I], Rec);
      if (Seqs[I] <> I + 1) or not BytesEqual(Rec.ParentHash, PrevHash) then
        AddIssue(Report, viBrokenChain, Seqs[I], '');
      PrevHash := Rec.Hash;

      try
        Info := Repo.ReadCommit(Rec.Hash);
      except
        on ERepoError do
        begin
          AddIssue(Report, viCorruptCommit, Seqs[I], '');
          Continue;
        end;
      end;

      CheckObject(okMessage, Info.MessageId, Info.Seq);
      if Info.Kind = ckReplace then
      begin
        CheckObject(okMessage, Info.ReplaceFind, Info.Seq);
        CheckObject(okMessage, Info.ReplaceWith, Info.Seq);
      end;

      // The tree and everything it references.
      if Checked.IndexOf(BytesToHex(Info.TreeId)) >= 0 then
        Continue;
      if not CheckObject(okTree, Info.TreeId, Info.Seq) then
        Continue;
      try
        Tree := TNotebookTree.FromJson(Objects.Get(okTree, Info.TreeId));
      except
        on ETreeError do
        begin
          AddIssue(Report, viCorruptTree, Info.Seq, BytesToHex(Info.TreeId));
          Continue;
        end;
      end;
      try
        for J := 0 to Tree.Count - 1 do
        begin
          CheckObject(okTitle, Tree[J].TitleId, Info.Seq);
          CheckObject(okContent, Tree[J].ContentId, Info.Seq);
        end;
      finally
        Tree.Free;
      end;
    end;

    // 2. HEAD must be the last commit (or absent when there are none).
    if Vault.Store.GetRef(HeadRef, Head) then
    begin
      if not BytesEqual(Head, PrevHash) then
        AddIssue(Report, viHeadMismatch, 0, BytesToHex(Head));
    end
    else if Length(Seqs) > 0 then
      AddIssue(Report, viHeadMismatch, 0, '');

    // 3. Drafts.
    DraftIds := Vault.Store.DraftPageIds;
    for I := 0 to High(DraftIds) do
    begin
      Inc(Report.Drafts);
      try
        Drafts.Load(DraftIds[I], Draft);
      except
        on EDraftError do
          AddIssue(Report, viCorruptDraft, 0, DraftIds[I]);
      end;
    end;

    // 4. Slot labels (the slots themselves were proven by the unlock).
    SlotIds := Vault.SlotIds;
    for I := 0 to High(SlotIds) do
    begin
      Inc(Report.Slots);
      try
        Vault.SlotLabel(SlotIds[I]);
      except
        on ECryptoAuthError do
          AddIssue(Report, viCorruptSlotLabel, SlotIds[I], '');
      end;
    end;

    // 5. Orphans: in the file but referenced by nothing we walked.
    AllIds := Vault.Store.ObjectIds;
    for I := 0 to High(AllIds) do
      if Checked.IndexOf(BytesToHex(AllIds[I])) < 0 then
        Inc(Report.Orphans);
  finally
    Checked.Free;
    Drafts.Free;
    Objects.Free;
    Repo.Free;
  end;
  Result := Report;
end;

end.
