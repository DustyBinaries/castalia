unit TestCastaliaJson;

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, Contnrs, TestFramework, CastaliaJson;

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
    procedure ParseFlatKeepsEmptyAndNullKeys;
    procedure JsonStrAstralPlane;
    procedure ParseFlatSurrogatePair;
    procedure AstralRoundTrip;
    procedure ParseFlatArrayBasic;
    procedure ParseFlatArrayEmpty;
    procedure ParseFlatArrayRejectsBadInput;
    procedure ParseFlatArrayUnicode;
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

procedure TTestCastaliaJson.ParseFlatKeepsEmptyAndNullKeys;
var
  L: TStringList;
  Ok: Boolean;
begin
  L := Parse('{"e":"","n":null,"s":"x","s":"y"}', Ok);
  try
    Check(Ok, 'should parse');
    Check(L.IndexOfName('e') >= 0, 'empty string key present');
    Check(L.IndexOfName('n') >= 0, 'null key present');
    Check(L.IndexOfName('missing') < 0);
    CheckEquals('', L.Values['e']);
    CheckEquals('y', L.Values['s'], 'duplicate key: last wins');
    CheckEquals(3, L.Count);
  finally
    L.Free;
  end;
end;

procedure TTestCastaliaJson.JsonStrAstralPlane;
begin
  { U+1F600 = F0 9F 98 80 -> surrogate pair D83D DE00 }
  CheckEquals('"' + #92 + 'ud83d' + #92 + 'ude00"', JsonStr(#$F0#$9F#$98#$80));
end;

procedure TTestCastaliaJson.ParseFlatSurrogatePair;
var
  L: TStringList;
  Ok: Boolean;
begin
  L := Parse('{"t":"' + #92 + 'ud83d' + #92 + 'ude00"}', Ok);
  try
    Check(Ok, 'should parse');
    CheckEquals(#$F0#$9F#$98#$80, L.Values['t']);
  finally
    L.Free;
  end;
end;

procedure TTestCastaliaJson.AstralRoundTrip;
var
  L: TStringList;
  Ok: Boolean;
begin
  L := Parse('{"t":' + JsonStr('x' + #$F0#$9F#$98#$80 + 'y') + '}', Ok);
  try
    Check(Ok, 'should parse');
    CheckEquals('x' + #$F0#$9F#$98#$80 + 'y', L.Values['t']);
  finally
    L.Free;
  end;
end;

procedure TTestCastaliaJson.ParseFlatArrayBasic;
var
  L: TObjectList;
begin
  L := TObjectList.Create(True);
  try
    Check(JsonParseFlatArray('[{"id":1,"title":"a"},{"id":2,"done":true}]', L));
    CheckEquals(2, L.Count);
    CheckEquals('1', TStringList(L[0]).Values['id']);
    CheckEquals('a', TStringList(L[0]).Values['title']);
    CheckEquals('2', TStringList(L[1]).Values['id']);
    CheckEquals('true', LowerCase(TStringList(L[1]).Values['done']));
  finally
    L.Free;
  end;
end;

procedure TTestCastaliaJson.ParseFlatArrayEmpty;
var
  L: TObjectList;
begin
  L := TObjectList.Create(True);
  try
    Check(JsonParseFlatArray('[]', L));
    CheckEquals(0, L.Count);
  finally
    L.Free;
  end;
end;

procedure TTestCastaliaJson.ParseFlatArrayRejectsBadInput;
var
  L: TObjectList;
  Bad: array[0..5] of string;
  I: Integer;
begin
  Bad[0] := '';
  Bad[1] := '{"a":1}';              { object, not array }
  Bad[2] := '[1,2]';                { elements must be objects }
  Bad[3] := '[{"a":{"b":1}}]';      { nested value }
  Bad[4] := '[{"a":1},';            { malformed }
  Bad[5] := '[{"a":1},{"b":[1]}]';  { nested in later element }
  L := TObjectList.Create(True);
  try
    for I := 0 to High(Bad) do
    begin
      CheckFalse(JsonParseFlatArray(Bad[I], L), 'case ' + IntToStr(I));
      CheckEquals(0, L.Count, 'cleared, case ' + IntToStr(I));
    end;
  finally
    L.Free;
  end;
end;

procedure TTestCastaliaJson.ParseFlatArrayUnicode;
var
  L: TObjectList;
begin
  L := TObjectList.Create(True);
  try
    Check(JsonParseFlatArray('[{"t":"caf' + '\' + 'u00e9"}]', L));
    CheckEquals('caf'#$C3#$A9, TStringList(L[0]).Values['t']);
  finally
    L.Free;
  end;
end;

initialization
  RegisterTest(TTestCastaliaJson.Suite);

end.
