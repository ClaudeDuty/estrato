program make_fixture;

{ Creates tests/fixtures/v<N>-basic.estrato and its .txt companion, where N
  is the format version this build writes (decision AD: older fixtures
  stay exactly as they were generated; this code can no longer write them).

  Run once per format version, by hand, then commit both files. It never
  overwrites an existing fixture: fixtures must stay byte-identical so
  newer builds are always tested against what older builds wrote.

  The secrets below are test data and protect nothing. The content is
  fixed; tests/uTestFixtures.pas checks it. }

{$mode objfpc}{$H+}
{$codepage utf8}

uses
  SysUtils, Classes, uCrypto, uStore, uVault, uRepo, uSession, uSearch,
  uSearchHistory, uNotebookSearch, uNotebookReplace;

const
  Password1 = 'fixture-password-v3';
  Label1 = 'Personal';
  Password2 = 'fixture-second-v3';
  Label2 = 'Segunda senha ✓';  // non-ASCII on purpose: locks UTF-8 handling

function FixtureDir: string;
begin
  // The executable lives in bin\; fixtures in tests\fixtures\.
  Result := ExpandFileName(ExtractFilePath(ParamStr(0)) + '..' + PathDelim +
    'tests' + PathDelim + 'fixtures' + PathDelim);
end;

var
  FixtureName, NotebookPath, InfoPath: string;
  Session: TSession;
  Repo: TRepository;
  RecoveryKey: TBytes;
  RecoveryText: string;
  Info: TStringList;
  Cheap: TKdfParams;
  Home, Projects, Regex, Ideas, Old: string;
  RegexCreated, AntigaCreated: TBytes;
  Plan: TReplacePlan;
begin
  // Same string handling as the LCL application (LazUTF8 does this there).
  SetMultiByteConversionCodePage(CP_UTF8);
  SetMultiByteRTLFileSystemCodePage(CP_UTF8);

  FixtureName := Format('v%d-basic', [StoreFormatVersion]);
  NotebookPath := FixtureDir + FixtureName + '.estrato';
  InfoPath := FixtureDir + FixtureName + '.txt';
  if FileExists(NotebookPath) or FileExists(InfoPath) then
  begin
    WriteLn('Fixture already exists, nothing done: ', NotebookPath);
    ExitCode := 1;
    Exit;
  end;

  // Cheap Argon2id so the fixture test stays fast. The parameters are
  // stored in each slot, so this does not change the format.
  Cheap := KdfParams(1024, 1, 1);

  Session := TSession.CreateNew(NotebookPath, AsciiBytes(Password1), Label1, Cheap);
  try
    // Key slots: password, password with an accented label, recovery key.
    Session.AddSlot(AsciiBytes(Password1), AsciiBytes(Password2), Label2, Cheap);
    Session.AddRecoveryKey(AsciiBytes(Password1), Cheap, RecoveryKey);
    SetString(RecoveryText, PAnsiChar(@RecoveryKey[0]), Length(RecoveryKey));
    Wipe(RecoveryKey);

    // History: one commit of each kind (15 commits).
    Repo := Session.Repo;
    Home := Repo.CreatePage('', 'Início', 'Bem-vindo ao caderno de teste.');      // 1
    Projects := Repo.CreatePage('', 'Projetos', '');                               // 2
    Regex := Repo.CreatePage(Projects, 'Regex', 'v1 do regex');                    // 3
    RegexCreated := Repo.HeadHash;
    Repo.EditPage(Regex, 'v2 do regex: ação', 'Primeira revisão — ação');          // 4
    Ideas := Repo.CreatePage(Projects, 'Ideias', 'ideias');                        // 5
    Repo.CreatePage(Ideas, 'Sub-ideia', 'detalhe');                                // 6
    Repo.RenamePage(Ideas, 'Ideias soltas');                                       // 7
    Repo.MovePage(Regex, Home);                                                    // 8
    Repo.DeletePage(Ideas, True);                                                  // 9
    Repo.RestorePage(Ideas);                                                       // 10
    Old := Repo.CreatePage('', 'Antiga', 'para a Lixeira');                        // 11
    AntigaCreated := Repo.HeadHash;
    Repo.DeletePage(Old, True);                                                    // 12
    Repo.RevertPage(Regex, RegexCreated);                                          // 13
    // Format version 3: a replace in 3 pages ("caderno de teste" twice,
    // "ideias", "detalhe"), then the notebook as it was in commit 11,
    // which undoes the replace, brings Antiga back from the Trash and the
    // text of Regex before the revert.
    Plan := PlanReplace(Repo, Session.Drafts, 'de', 'DE', DefaultSearchOptions,
      nsWholeNotebook, '');
    ApplyReplace(Repo, Session.Drafts, Plan);                                      // 14
    Repo.RestoreNotebook(AntigaCreated);                                           // 15

    // Search history: cleared once (event search_cleared), then one term.
    Session.SearchHistory.Add(stkFind, 'regex');
    Session.ClearSearchHistory;
    Session.SearchHistory.Add(stkReplace, 'DE');

    // A draft and some activity.
    Session.BeginEdit(Home);
    Session.Drafts.Save(Home, 'Rascunho não commitado ✓');
    Session.EndEdit(Home, 'draft');
    Session.Lock(False);
    Session.Unlock(AsciiBytes(Password1));

    Info := TStringList.Create;
    try
      Info.Add('# Estrato test fixture ' + FixtureName +
        ' (format version ' + IntToStr(StoreFormatVersion) + ').');
      Info.Add('# Test data only: these secrets protect nothing.');
      Info.Add('# Content: see tests/make_fixture.lpr and tests/uTestFixtures.pas.');
      Info.Add('password_1=' + Password1);
      Info.Add('password_2=' + Password2);
      Info.Add('recovery_key=' + RecoveryText);
      Info.Add('notebook_id=' + Session.Vault.NotebookId);
      Info.Add('commit_count=' + IntToStr(Repo.CommitCount));
      Info.SaveToFile(InfoPath);
    finally
      Info.Free;
    end;
  finally
    Session.Free;
  end;

  WriteLn('Created ', NotebookPath);
  WriteLn('Created ', InfoPath);
end.
