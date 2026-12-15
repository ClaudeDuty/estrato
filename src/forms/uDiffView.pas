unit uDiffView;

{ The diff of two texts in a native list box (decision BY): the edit control
  cannot color text, so each line is an item drawn with a red background
  when removed and a green one when added, in the editor's font. Headers
  name the page when a commit changed several; notes explain an empty
  diff. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Controls, StdCtrls, Graphics, LCLType, uDiff;

type
  TDiffView = class(TListBox)
  private
    FMaxChars: Integer;
    procedure AddLine(const AText: string; AKind: Integer);
  protected
    procedure DrawItem(Index: Integer; ARect: TRect; State: TOwnerDrawState); override;
  public
    constructor Create(AOwner: TComponent); override;
    { The font of the texts (the editor's); sets the line height. }
    procedure UseFont(AFont: TFont);
    procedure ClearAll;
    procedure AddHeader(const AText: string);
    procedure AddNote(const AText: string);
    procedure AddDiff(const Diff: TDiffLines);
    { Call after adding: the horizontal scroll range. }
    procedure Finish;
  end;

implementation

const
  KindEqual = 0;
  KindRemoved = 1;
  KindAdded = 2;
  KindHeader = 3;
  KindNote = 4;
  RemovedColor = TColor($DCDCFF);  // light red (BGR)
  AddedColor = TColor($DCFFDC);    // light green
  HeaderColor = TColor($F0F0F0);

constructor TDiffView.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  Style := lbOwnerDrawFixed;
  ExtendedSelect := False;
end;

procedure TDiffView.UseFont(AFont: TFont);
var
  Measure: TBitmap;
begin
  Font.Assign(AFont);
  Measure := TBitmap.Create;
  try
    Measure.Canvas.Font.Assign(Font);
    ItemHeight := Measure.Canvas.TextHeight('Wg') + 2;
  finally
    Measure.Free;
  end;
end;

procedure TDiffView.ClearAll;
begin
  Items.Clear;
  FMaxChars := 0;
  ScrollWidth := 0;
end;

procedure TDiffView.AddLine(const AText: string; AKind: Integer);
var
  Line: string;
begin
  // Tabs as spaces: the list box does not expand them.
  Line := StringReplace(AText, #9, '    ', [rfReplaceAll]);
  Items.AddObject(Line, TObject(PtrInt(AKind)));
  if Length(Line) > FMaxChars then
    FMaxChars := Length(Line);
end;

procedure TDiffView.AddHeader(const AText: string);
begin
  AddLine(AText, KindHeader);
end;

procedure TDiffView.AddNote(const AText: string);
begin
  AddLine(AText, KindNote);
end;

procedure TDiffView.AddDiff(const Diff: TDiffLines);
var
  I: Integer;
begin
  Items.BeginUpdate;
  try
    for I := 0 to High(Diff) do
      case Diff[I].Op of
        doEqual: AddLine('  ' + Diff[I].Text, KindEqual);
        doDelete: AddLine('- ' + Diff[I].Text, KindRemoved);
        doInsert: AddLine('+ ' + Diff[I].Text, KindAdded);
      end;
  finally
    Items.EndUpdate;
  end;
end;

procedure TDiffView.Finish;
var
  Measure: TBitmap;
begin
  Measure := TBitmap.Create;
  try
    Measure.Canvas.Font.Assign(Font);
    ScrollWidth := Measure.Canvas.TextWidth('W') * (FMaxChars + 2);
  finally
    Measure.Free;
  end;
end;

procedure TDiffView.DrawItem(Index: Integer; ARect: TRect; State: TOwnerDrawState);
var
  Kind: Integer;
begin
  Kind := PtrInt(Items.Objects[Index]);
  if odSelected in State then
  begin
    Canvas.Brush.Color := clHighlight;
    Canvas.Font.Color := clHighlightText;
  end
  else
  begin
    case Kind of
      KindRemoved: Canvas.Brush.Color := RemovedColor;
      KindAdded: Canvas.Brush.Color := AddedColor;
      KindHeader: Canvas.Brush.Color := HeaderColor;
    else
      Canvas.Brush.Color := clWindow;
    end;
    if Kind = KindNote then
      Canvas.Font.Color := clGrayText
    else
      Canvas.Font.Color := clWindowText;
  end;
  if Kind = KindHeader then
    Canvas.Font.Style := [fsBold]
  else
    Canvas.Font.Style := [];
  Canvas.FillRect(ARect);
  Canvas.TextOut(ARect.Left + 2, ARect.Top + 1, Items[Index]);
end;

end.
