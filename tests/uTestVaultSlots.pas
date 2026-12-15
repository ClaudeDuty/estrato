unit uTestVaultSlots;

{ Tests for key slot management in uVault: change password (RF04),
  add/remove slots (RF06), recovery key, rekey (RF07, vault part). }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpcunit, testregistry, uCrypto, uStore, uVault, uRekey, uTestHelpers;

type
  TVaultSlotsTest = class(TTestCase)
  private
    FPath: string;
    function Pw(const S: string): TBytes;
    function OpenVault(const S: string): TVault;
    procedure ExpectWrongPassword(const Attempt: string);
    procedure ExpectOpens(const Attempt: string);
    function Keep(SlotId: Integer; const S: string): TSlotPassword;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    // RF04
    procedure TestChangePassword;
    procedure TestChangePasswordWrongCurrentChangesNothing;
    procedure TestChangePasswordRejectsEmpty;
    // RF06
    procedure TestAddSlot;
    procedure TestAddSlotWrongAuthAddsNothing;
    procedure TestSlotsFull;
    procedure TestSlotNumberReused;
    procedure TestRemoveSlot;
    procedure TestRemoveOwnSlotAllowed;
    procedure TestCannotRemoveLastSlot;
    procedure TestRemoveWrongAuthOrMissingSlot;
    procedure TestManagementRequiresUnlocked;
    // Recovery key
    procedure TestRecoveryKeyFormat;
    procedure TestNormalizeRecoveryKey;
    procedure TestRecoveryKeyOpensNotebook;
    procedure TestRecoveryKeyCannotBeChanged;
    procedure TestRecoveryShapedPasswordStillWorks;
    // RF07
    procedure TestRekeyKeepsListedSlots;
    procedure TestRekeyWrongPasswordChangesNothing;
    procedure TestRekeyRejectsEmptyAndDuplicates;
    procedure TestRekeyKeepsRecoveryKey;
  end;

implementation

const
  Password = 'correct horse battery staple';
  Alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

function TVaultSlotsTest.Pw(const S: string): TBytes;
begin
  Result := AsciiBytes(S);
end;

function TVaultSlotsTest.OpenVault(const S: string): TVault;
begin
  Result := TVault.OpenNotebook(FPath, Pw(S));
end;

procedure TVaultSlotsTest.ExpectWrongPassword(const Attempt: string);
begin
  try
    TVault.OpenNotebook(FPath, Pw(Attempt)).Free;
    Fail('Opening with "' + Attempt + '" should fail');
  except
    on EVaultWrongPassword do
      ; // expected
  end;
end;

procedure TVaultSlotsTest.ExpectOpens(const Attempt: string);
begin
  TVault.OpenNotebook(FPath, Pw(Attempt)).Free;
end;

function TVaultSlotsTest.Keep(SlotId: Integer; const S: string): TSlotPassword;
begin
  Result.SlotId := SlotId;
  Result.Password := Pw(S);
end;

procedure TVaultSlotsTest.SetUp;
begin
  FPath := TempNotebookPath;
  TVault.CreateNotebook(FPath, Pw(Password), 'Personal', CheapKdf).Free;
end;

procedure TVaultSlotsTest.TearDown;
begin
  DeleteNotebookFiles(FPath);
end;

{ RF04 }

procedure TVaultSlotsTest.TestChangePassword;
var
  Vault: TVault;
  AAD, Sealed: TBytes;
begin
  AAD := AsciiBytes('estrato/v1/content/test');
  Vault := OpenVault(Password);
  try
    Sealed := Vault.SealWith(vkObject, AAD, AsciiBytes('kept across the change'));
    AssertEquals('Slot changed', 1, Vault.ChangePassword(Pw(Password), Pw('new password'), CheapKdf));
  finally
    Vault.Free;
  end;

  ExpectWrongPassword(Password);
  Vault := OpenVault('new password');
  try
    AssertEquals('Same slot', 1, Vault.CurrentSlotId);
    AssertEquals('Label kept', 'Personal', Vault.SlotLabel(1));
    AssertEquals('Master key unchanged: old data still opens',
      'kept across the change', BytesToAscii(Vault.OpenWith(vkObject, AAD, Sealed)));
  finally
    Vault.Free;
  end;
end;

procedure TVaultSlotsTest.TestChangePasswordWrongCurrentChangesNothing;
var
  Vault: TVault;
begin
  Vault := OpenVault(Password);
  try
    try
      Vault.ChangePassword(Pw('wrong'), Pw('new password'), CheapKdf);
      Fail('A wrong current password should be refused');
    except
      on EVaultWrongPassword do
        ; // expected
    end;
  finally
    Vault.Free;
  end;
  ExpectOpens(Password);
  ExpectWrongPassword('new password');
end;

procedure TVaultSlotsTest.TestChangePasswordRejectsEmpty;
var
  Vault: TVault;
begin
  Vault := OpenVault(Password);
  try
    try
      Vault.ChangePassword(Pw(Password), nil, CheapKdf);
      Fail('An empty new password should be refused');
    except
      on E: EVaultWrongPassword do
        Fail('Wrong exception: ' + E.ClassName);
      on EVaultError do
        ; // expected
    end;
  finally
    Vault.Free;
  end;
  ExpectOpens(Password);
end;

{ RF06 }

procedure TVaultSlotsTest.TestAddSlot;
var
  Vault: TVault;
begin
  Vault := OpenVault(Password);
  try
    AssertEquals('New slot number', 2,
      Vault.AddSlot(Pw(Password), Pw('phone password'), 'Phone', CheapKdf));
  finally
    Vault.Free;
  end;

  ExpectOpens(Password);
  Vault := OpenVault('phone password');
  try
    AssertEquals('Opened by slot 2', 2, Vault.CurrentSlotId);
    AssertEquals('Label of slot 2', 'Phone', Vault.SlotLabel(2));
    AssertEquals('Label of slot 1', 'Personal', Vault.SlotLabel(1));
    AssertEquals('Kind', SlotKindPassword, Vault.SlotKind(2));
  finally
    Vault.Free;
  end;
end;

procedure TVaultSlotsTest.TestAddSlotWrongAuthAddsNothing;
var
  Vault: TVault;
begin
  Vault := OpenVault(Password);
  try
    try
      Vault.AddSlot(Pw('wrong'), Pw('phone password'), 'Phone', CheapKdf);
      Fail('A wrong password should be refused');
    except
      on EVaultWrongPassword do
        ; // expected
    end;
    AssertEquals('Still one slot', 1, Length(Vault.SlotIds));
  finally
    Vault.Free;
  end;
  ExpectWrongPassword('phone password');
end;

procedure TVaultSlotsTest.TestSlotsFull;
var
  Vault: TVault;
  I: Integer;
begin
  Vault := OpenVault(Password);
  try
    for I := 2 to MaxKeySlots do
      AssertEquals('Slot number', I,
        Vault.AddSlot(Pw(Password), Pw('password ' + IntToStr(I)),
          'Slot ' + IntToStr(I), CheapKdf));
    try
      Vault.AddSlot(Pw(Password), Pw('one too many'), 'Extra', CheapKdf);
      Fail('A ninth slot should be refused');
    except
      on EVaultSlotsFull do
        ; // expected
    end;
    AssertEquals('Eight slots', MaxKeySlots, Length(Vault.SlotIds));
  finally
    Vault.Free;
  end;
  ExpectOpens('password 8');
end;

procedure TVaultSlotsTest.TestSlotNumberReused;
var
  Vault: TVault;
begin
  Vault := OpenVault(Password);
  try
    Vault.AddSlot(Pw(Password), Pw('second'), 'Second', CheapKdf);
    Vault.AddSlot(Pw(Password), Pw('third'), 'Third', CheapKdf);
    Vault.RemoveSlot(2, Pw(Password));
    AssertEquals('Lowest free number is reused', 2,
      Vault.AddSlot(Pw(Password), Pw('fourth'), 'Fourth', CheapKdf));
  finally
    Vault.Free;
  end;
end;

procedure TVaultSlotsTest.TestRemoveSlot;
var
  Vault: TVault;
begin
  Vault := OpenVault(Password);
  try
    Vault.AddSlot(Pw(Password), Pw('second'), 'Second', CheapKdf);
  finally
    Vault.Free;
  end;
  ExpectOpens('second');  // slot 2 is now the "last used" one

  Vault := OpenVault(Password);
  try
    Vault.RemoveSlot(2, Pw(Password));
    AssertEquals('One slot left', 1, Length(Vault.SlotIds));
  finally
    Vault.Free;
  end;
  ExpectWrongPassword('second');
  ExpectOpens(Password);
end;

procedure TVaultSlotsTest.TestRemoveOwnSlotAllowed;
var
  Vault: TVault;
begin
  Vault := OpenVault(Password);
  try
    Vault.AddSlot(Pw(Password), Pw('second'), 'Second', CheapKdf);
    // Decision F: the slot's own password may authorise its removal.
    Vault.RemoveSlot(1, Pw(Password));
  finally
    Vault.Free;
  end;
  ExpectWrongPassword(Password);
  ExpectOpens('second');
end;

procedure TVaultSlotsTest.TestCannotRemoveLastSlot;
var
  Vault: TVault;
begin
  Vault := OpenVault(Password);
  try
    try
      Vault.RemoveSlot(1, Pw(Password));
      Fail('The last slot must not be removable');
    except
      on EVaultLastSlot do
        ; // expected
    end;
  finally
    Vault.Free;
  end;
  ExpectOpens(Password);
end;

procedure TVaultSlotsTest.TestRemoveWrongAuthOrMissingSlot;
var
  Vault: TVault;
begin
  Vault := OpenVault(Password);
  try
    Vault.AddSlot(Pw(Password), Pw('second'), 'Second', CheapKdf);
    try
      Vault.RemoveSlot(2, Pw('wrong'));
      Fail('A wrong password should be refused');
    except
      on EVaultWrongPassword do
        ; // expected
    end;
    try
      Vault.RemoveSlot(5, Pw(Password));
      Fail('A missing slot should be reported');
    except
      on E: EVaultWrongPassword do
        Fail('Wrong exception: ' + E.ClassName);
      on EVaultError do
        ; // expected
    end;
    AssertEquals('Both slots still there', 2, Length(Vault.SlotIds));
  finally
    Vault.Free;
  end;
end;

procedure TVaultSlotsTest.TestManagementRequiresUnlocked;
var
  Vault: TVault;
  Key: TBytes;
begin
  Vault := OpenVault(Password);
  try
    Vault.Lock;
    try
      Vault.AddSlot(Pw(Password), Pw('second'), 'Second', CheapKdf);
      Fail('AddSlot on a locked vault');
    except
      on EVaultLocked do
        ; // expected
    end;
    try
      Vault.AddRecoveryKey(Pw(Password), CheapKdf, Key);
      Fail('AddRecoveryKey on a locked vault');
    except
      on EVaultLocked do
        ; // expected
    end;
    try
      Vault.ChangePassword(Pw(Password), Pw('x'), CheapKdf);
      Fail('ChangePassword on a locked vault');
    except
      on EVaultLocked do
        ; // expected
    end;
  finally
    Vault.Free;
  end;
end;

{ Recovery key }

procedure TVaultSlotsTest.TestRecoveryKeyFormat;
var
  Key1, Key2: TBytes;
  Text: string;
  I: Integer;
begin
  Key1 := GenerateRecoveryKey;
  Key2 := GenerateRecoveryKey;
  Text := BytesToAscii(Key1);
  AssertEquals('Length with separators', 39, Length(Text));
  for I := 1 to Length(Text) do
    if I mod 5 = 0 then
      AssertEquals('Separator at ' + IntToStr(I), '-', Text[I])
    else
      AssertTrue('Crockford character at ' + IntToStr(I), Pos(Text[I], Alphabet) > 0);
  AssertFalse('Two keys differ', Text = BytesToAscii(Key2));
end;

procedure TVaultSlotsTest.TestNormalizeRecoveryKey;
const
  Expected = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  Good: array[0..4] of string = (
    '0123-4567-89AB-CDEF-GHJK-MNPQ-RSTV-WXYZ',
    '0123456789abcdefghjkmnpqrstvwxyz',
    ' 0123 4567 89ab cdef ghjk mnpq rstv wxyz ',
    'O123-4567-89AB-CDEF-GHJK-MNPQ-RSTV-WXYZ',   // O read as 0
    '0l23-4567-89AB-CDEF-GHJK-MNPQ-RSTV-WXYZ');  // l read as 1
  Bad: array[0..4] of string = (
    '0123-4567-89AB-CDEF-GHJK-MNPQ-RSTV-WXY',    // too short
    '0123-4567-89AB-CDEF-GHJK-MNPQ-RSTV-WXYZ0',  // too long
    '0123-4567-89AB-CDEF-GHJK-MNPQ-RSTU-WXYZ',   // U is not in the alphabet
    'correct horse battery staple',
    '');
var
  I: Integer;
  Canonical: TBytes;
begin
  for I := Low(Good) to High(Good) do
  begin
    AssertTrue('Accepted: "' + Good[I] + '"',
      NormalizeRecoveryKey(Pw(Good[I]), Canonical));
    AssertEquals('Canonical form of "' + Good[I] + '"', Expected,
      BytesToAscii(Canonical));
  end;
  for I := Low(Bad) to High(Bad) do
    AssertFalse('Rejected: "' + Bad[I] + '"', NormalizeRecoveryKey(Pw(Bad[I]), Canonical));
end;

procedure TVaultSlotsTest.TestRecoveryKeyOpensNotebook;
var
  Vault: TVault;
  Key: TBytes;
  KeyText: string;
begin
  Vault := OpenVault(Password);
  try
    AssertEquals('Recovery slot number', 2,
      Vault.AddRecoveryKey(Pw(Password), CheapKdf, Key));
    AssertEquals('Kind', SlotKindRecovery, Vault.SlotKind(2));
    AssertEquals('Label', RecoveryKeyLabel, Vault.SlotLabel(2));
  finally
    Vault.Free;
  end;
  KeyText := BytesToAscii(Key);
  Wipe(Key);

  Vault := OpenVault(KeyText);
  try
    AssertEquals('Opened by the recovery slot', 2, Vault.CurrentSlotId);
  finally
    Vault.Free;
  end;
  // Typed without dashes, in lower case.
  ExpectOpens(LowerCase(StringReplace(KeyText, '-', '', [rfReplaceAll])));
  ExpectWrongPassword('0000-0000-0000-0000-0000-0000-0000-0000');
  ExpectOpens(Password);
end;

procedure TVaultSlotsTest.TestRecoveryKeyCannotBeChanged;
var
  Vault: TVault;
  Key: TBytes;
  KeyText: string;
begin
  Vault := OpenVault(Password);
  try
    Vault.AddRecoveryKey(Pw(Password), CheapKdf, Key);
  finally
    Vault.Free;
  end;
  KeyText := BytesToAscii(Key);

  Vault := OpenVault(KeyText);
  try
    try
      Vault.ChangePassword(Pw(KeyText), Pw('my own password'), CheapKdf);
      Fail('A recovery slot should not take a chosen password');
    except
      on E: EVaultWrongPassword do
        Fail('Wrong exception: ' + E.ClassName);
      on EVaultError do
        ; // expected
    end;
  finally
    Vault.Free;
  end;
  ExpectOpens(KeyText);
end;

procedure TVaultSlotsTest.TestRecoveryShapedPasswordStillWorks;
const
  Shaped = '0123-4567-89AB-CDEF-GHJK-MNPQ-RSTV-WXYZ';
begin
  DeleteNotebookFiles(FPath);
  TVault.CreateNotebook(FPath, Pw(Shaped), 'Odd', CheapKdf).Free;
  ExpectOpens(Shaped);
end;

{ RF07 }

procedure TVaultSlotsTest.TestRekeyKeepsListedSlots;
var
  Vault: TVault;
  AAD, OldSealed, NewSealed: TBytes;
  KeepList: TSlotPasswordArray;
  Ids: TSlotIdArray;
begin
  AAD := AsciiBytes('estrato/v1/content/test');
  Vault := OpenVault(Password);
  try
    Vault.AddSlot(Pw(Password), Pw('second'), 'Second', CheapKdf);
    Vault.AddSlot(Pw(Password), Pw('third'), 'Third', CheapKdf);
    OldSealed := Vault.SealWith(vkObject, AAD, AsciiBytes('old key'));

    KeepList := nil;
    SetLength(KeepList, 2);
    KeepList[0] := Keep(1, Password);
    KeepList[1] := Keep(3, 'third');
    RekeyNotebook(Vault, KeepList, CheapKdf);

    try
      Vault.OpenWith(vkObject, AAD, OldSealed);
      Fail('Data sealed before the rekey must not open with the new key');
    except
      on ECryptoAuthError do
        ; // expected (phase 2 will re-encrypt stored objects)
    end;
    NewSealed := Vault.SealWith(vkObject, AAD, AsciiBytes('new key'));
  finally
    Vault.Free;
  end;

  ExpectWrongPassword('second');
  ExpectOpens('third');
  Vault := OpenVault(Password);
  try
    Ids := Vault.SlotIds;
    AssertEquals('Two slots kept', 2, Length(Ids));
    AssertEquals('Slot 1 kept', 1, Ids[0]);
    AssertEquals('Slot 3 kept', 3, Ids[1]);
    AssertEquals('Label 1 kept', 'Personal', Vault.SlotLabel(1));
    AssertEquals('Label 3 kept', 'Third', Vault.SlotLabel(3));
    AssertEquals('New key persisted', 'new key',
      BytesToAscii(Vault.OpenWith(vkObject, AAD, NewSealed)));
  finally
    Vault.Free;
  end;
end;

procedure TVaultSlotsTest.TestRekeyWrongPasswordChangesNothing;
var
  Vault: TVault;
  AAD, Sealed: TBytes;
  KeepList: TSlotPasswordArray;
begin
  AAD := AsciiBytes('estrato/v1/content/test');
  Vault := OpenVault(Password);
  try
    Vault.AddSlot(Pw(Password), Pw('second'), 'Second', CheapKdf);
    Sealed := Vault.SealWith(vkObject, AAD, AsciiBytes('unchanged'));
    KeepList := nil;
    SetLength(KeepList, 2);
    KeepList[0] := Keep(1, Password);
    KeepList[1] := Keep(2, 'wrong');
    try
      RekeyNotebook(Vault, KeepList, CheapKdf);
      Fail('A wrong password in the list should abort the rekey');
    except
      on EVaultWrongPassword do
        ; // expected
    end;
    AssertEquals('Keys unchanged in memory', 'unchanged',
      BytesToAscii(Vault.OpenWith(vkObject, AAD, Sealed)));
  finally
    Vault.Free;
  end;
  ExpectOpens('second');
  Vault := OpenVault(Password);
  try
    AssertEquals('Keys unchanged on disk', 'unchanged',
      BytesToAscii(Vault.OpenWith(vkObject, AAD, Sealed)));
  finally
    Vault.Free;
  end;
end;

procedure TVaultSlotsTest.TestRekeyRejectsEmptyAndDuplicates;
var
  Vault: TVault;
  KeepList: TSlotPasswordArray;
begin
  Vault := OpenVault(Password);
  try
    KeepList := nil;
    try
      RekeyNotebook(Vault, KeepList, CheapKdf);
      Fail('An empty list should be refused');
    except
      on EVaultError do
        ; // expected
    end;
    SetLength(KeepList, 2);
    KeepList[0] := Keep(1, Password);
    KeepList[1] := Keep(1, Password);
    try
      RekeyNotebook(Vault, KeepList, CheapKdf);
      Fail('A duplicated slot should be refused');
    except
      on EVaultError do
        ; // expected
    end;
  finally
    Vault.Free;
  end;
  ExpectOpens(Password);
end;

procedure TVaultSlotsTest.TestRekeyKeepsRecoveryKey;
var
  Vault: TVault;
  Key: TBytes;
  KeyText: string;
  KeepList: TSlotPasswordArray;
begin
  Vault := OpenVault(Password);
  try
    Vault.AddRecoveryKey(Pw(Password), CheapKdf, Key);
    KeyText := BytesToAscii(Key);
    KeepList := nil;
    SetLength(KeepList, 2);
    KeepList[0] := Keep(1, Password);
    KeepList[1] := Keep(2, LowerCase(KeyText));  // any accepted spelling
    RekeyNotebook(Vault, KeepList, CheapKdf);
  finally
    Vault.Free;
  end;
  ExpectOpens(KeyText);
  ExpectOpens(Password);
end;

initialization
  RegisterTest(TVaultSlotsTest);

end.
