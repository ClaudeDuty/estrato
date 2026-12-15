program estrato_tests;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads, cwstring,
  {$ENDIF}
  Classes, consoletestrunner,
  uTestCrypto,
  uTestStore,
  uTestVault,
  uTestVaultSlots,
  uTestFixtures,
  uTestMigration,
  uTestObjects,
  uTestNotebookTree,
  uTestRepo,
  uTestHistory,
  uTestDrafts,
  uTestVerify,
  uTestActivity,
  uTestRekey,
  uTestUiSupport,
  uTestSearch,
  uTestDiff,
  uTestFormatV3,
  uTestRestoreNotebook,
  uTestReplace,
  uTestBackup;

type
  TEstratoTestRunner = class(TTestRunner)
  end;

var
  App: TEstratoTestRunner;

begin
  // Same string handling as the LCL application (LazUTF8 does this there).
  SetMultiByteConversionCodePage(CP_UTF8);
  SetMultiByteRTLFileSystemCodePage(CP_UTF8);
  DefaultRunAllTests := True;
  DefaultFormat := fPlain;
  App := TEstratoTestRunner.Create(nil);
  try
    App.Initialize;
    App.Title := 'Estrato tests';
    App.Run;
  finally
    App.Free;
  end;
end.
