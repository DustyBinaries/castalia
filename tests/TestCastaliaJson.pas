unit TestCastaliaJson;

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, TestFramework, CastaliaJson;

type
  TTestCastaliaJson = class(TTestCase)
  published
    procedure JsonStrPlain;
    procedure JsonStrEscapesQuotesAndBackslash;
    procedure JsonStrEscapesControlChars;
    procedure JsonStrUtf8ToUnicodeEscape;
    procedure ParseFlatBasic;
    procedure ParseFlatTypes;
    procedure ParseFlatUnicodeEscapeToUtf8;
    procedure ParseFlatRejectsNested;
    procedure ParseFlatRejectsMalformed;
    procedure ParseFlatRejectsEmpty;
  end;

implementation

function Parse(const J: string; out Ok: Boolean): TStringList;
begin
  Result := TStringList.Create;
  Ok := JsonParseFlat(J, Result);
end;

procedure TTestCastaliaJson.JsonStrPlain;
begin
  CheckEquals('"abc"', JsonStr('abc'));
  CheckEquals('""', JsonStr(''));
end;

procedure TTestCastaliaJson.JsonStrEscapesQuotesAndBackslash;
begin
  CheckEquals('"a\"b"', JsonStr('a"b'));
  CheckEquals('"a\\b"', JsonStr('a\b'));
end;

procedure TTestCastaliaJson.JsonStrEscapesControlChars;
begin
  CheckEquals('"a\nb"', JsonStr('a'#10'b'));
  CheckEquals('"a\tb"', JsonStr('a'#9'b'));
end;

procedure TTestCastaliaJson.JsonStrUtf8ToUnicodeEscape;
begin
  { UTF-8 bytes of e-acute (C3 A9) must become a single 4-hex-digit escape,
    not two mangled chars. Backslash is split from 'u' to keep the source plain. }
  CheckEquals('"' + '\' + 'u00e9"', JsonStr(#$C3#$A9));
  { 3-byte sequence: euro sign U+20AC }
  CheckEquals('"' + '\' + 'u20ac"', JsonStr(#$E2#$82#$AC));
end;

procedure TTestCastaliaJson.ParseFlatBasic;
var
  L: TStringList;
  Ok: Boolean;
begin
  L := Parse('{"name":"Ana","email":"ana@example.com"}', Ok);
  try
    Check(Ok, 'should parse');
    CheckEquals('Ana', L.Values['name']);
    CheckEquals('ana@example.com', L.Values['email']);
  finally
    L.Free;
  end;
end;

procedure TTestCastaliaJson.ParseFlatTypes;
var
  L: TStringList;
  Ok: Boolean;
begin
  L := Parse('{"n":42,"t":true,"f":false,"z":null}', Ok);
  try
    Check(Ok, 'should parse');
    CheckEquals('42', L.Values['n']);
    CheckEquals('true', LowerCase(L.Values['t']));
    CheckEquals('false', LowerCase(L.Values['f']));
    CheckEquals('', L.Values['z']);
  finally
    L.Free;
  end;
end;

procedure TTestCastaliaJson.ParseFlatUnicodeEscapeToUtf8;
var
  L: TStringList;
  Ok: Boolean;
begin
  L := Parse('{"name":"Jos' + '\' + 'u00e9"}', Ok);
  try
    Check(Ok, 'should parse');
    CheckEquals('Jos'#$C3#$A9, L.Values['name']);
  finally
    L.Free;
  end;
end;

procedure TTestCastaliaJson.ParseFlatRejectsNested;
var
  L: TStringList;
  Ok: Boolean;
begin
  L := Parse('{"a":{"b":1}}', Ok);
  try
    Check(not Ok, 'nested object');
  finally
    L.Free;
  end;
  L := Parse('{"a":[1,2]}', Ok);
  try
    Check(not Ok, 'array value');
  finally
    L.Free;
  end;
end;

procedure TTestCastaliaJson.ParseFlatRejectsMalformed;
var
  L: TStringList;
  Ok: Boolean;
begin
  L := Parse('{bad', Ok);
  try
    Check(not Ok);
  finally
    L.Free;
  end;
end;

procedure TTestCastaliaJson.ParseFlatRejectsEmpty;
var
  L: TStringList;
  Ok: Boolean;
begin
  L := Parse('', Ok);
  try
    Check(not Ok);
  finally
    L.Free;
  end;
end;

initialization
  RegisterTest(TTestCastaliaJson.Suite);

end.
