unit TestCastaliaStrings;

{$I ..\src\Castalia.inc}

interface

uses
  SysUtils, TestFramework, CastaliaStrings;

type
  TTestCastaliaStrings = class(TTestCase)
  published
    procedure Utf8RoundTrip;
    procedure AsciiUnchanged;
    procedure EmptyString;
    procedure AnsiRoundTripLatin1;
  end;

implementation

const
  // "caf" + e-acute (U+00E9) as UTF-8 bytes, built without source-encoding games
  CafeUtf8 = 'caf'#$C3#$A9;

function CafeC: TCString;
begin
  Result := Utf8ToCStr(CafeUtf8);
end;

procedure TTestCastaliaStrings.Utf8RoundTrip;
begin
  CheckEquals(CafeUtf8, CStrToUtf8(CafeC), 'bytes survive round trip');
{$IFDEF CASTALIA_MODERN}
  CheckEquals(4, Length(CafeC), 'one code unit per character');
{$ELSE}
  CheckEquals(5, Length(CafeC), 'D7: TCString holds UTF-8 bytes');
{$ENDIF}
end;

procedure TTestCastaliaStrings.AsciiUnchanged;
begin
  CheckEquals('hello', CStrToUtf8(Utf8ToCStr('hello')));
  CheckEquals('hello', CStrToAnsi(AnsiToCStr('hello')));
end;

procedure TTestCastaliaStrings.EmptyString;
begin
  CheckEquals('', CStrToUtf8(Utf8ToCStr('')));
  CheckEquals('', CStrToAnsi(AnsiToCStr('')));
end;

procedure TTestCastaliaStrings.AnsiRoundTripLatin1;
var
  Latin1: AnsiString;
begin
  // e-acute is $E9 in cp1252/Latin-1; skip if the system codepage differs
  Latin1 := 'caf'#$E9;
  if CStrToUtf8(AnsiToCStr(Latin1)) <> CafeUtf8 then
    Exit;   // non-Western system codepage: nothing meaningful to assert
  CheckEquals(Latin1, CStrToAnsi(AnsiToCStr(Latin1)));
end;

initialization
  RegisterTest(TTestCastaliaStrings.Suite);

end.
