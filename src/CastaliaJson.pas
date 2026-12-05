unit CastaliaJson;

{$I Castalia.inc}

{ Thin layer over json4delphi (unit Jsons).
  Build requirements: %COMPONENTES%\ACBr\Fontes\Terceiros\json4delphi\src and the
  directory holding ACBr.inc (Jsons.pas includes it) on the search path.

  Convention: Castalia strings are UTF-8 bytes. json4delphi works per Char and
  escapes every Char > 127 as \u00XX, so non-ASCII text is converted here at the
  edges instead of being handed to Jsons.Encode/Decode as-is. }

interface

uses
  Classes, SysUtils, Contnrs, Jsons, CastaliaStrings;

// Returns AText as a quoted, escaped JSON string literal.
function JsonStr(const AText: TCString): TCString;

// Parses a FLAT JSON object (string/number/true/false/null values) into
// Name=Value pairs using json4delphi. Nested objects/arrays or malformed
// input return False; null becomes ''.
function JsonParseFlat(const AJson: TCString; Dest: TStrings): Boolean;

// Parses a JSON ARRAY whose elements are FLAT objects (same value rules as
// JsonParseFlat). Each element becomes a new TStringList of Name=Value pairs
// added to Items, which must be a TObjectList that owns its objects. Items is
// cleared first; any non-object element, nested value or malformed input
// returns False with Items empty. An empty array "[]" is valid (empty Items).
function JsonParseFlatArray(const AJson: TCString; Items: TObjectList): Boolean;

implementation

{$IFNDEF CASTALIA_MODERN}
function CodePointToUtf8(CP: Cardinal): TCString;
begin
  if CP < $80 then
    Result := Chr(Byte(CP))
  else if CP < $800 then
    Result := Chr(Byte($C0 or (CP shr 6))) +
              Chr(Byte($80 or (CP and $3F)))
  else if CP < $10000 then
    Result := Chr(Byte($E0 or (CP shr 12))) +
              Chr(Byte($80 or ((CP shr 6) and $3F))) +
              Chr(Byte($80 or (CP and $3F)))
  else
    Result := Chr(Byte($F0 or (CP shr 18))) +
              Chr(Byte($80 or ((CP shr 12) and $3F))) +
              Chr(Byte($80 or ((CP shr 6) and $3F))) +
              Chr(Byte($80 or (CP and $3F)));
end;

function HexAt(const S: TCString; P: Integer; out Value: Cardinal): Boolean;
var
  I: Integer;
  C: Char;
begin
  Result := False;
  Value := 0;
  if P + 3 > Length(S) then Exit;
  for I := 0 to 3 do
  begin
    C := S[P + I];
    Value := Value shl 4;
    case C of
      '0'..'9': Value := Value or Cardinal(Ord(C) - Ord('0'));
      'a'..'f': Value := Value or Cardinal(Ord(C) - Ord('a') + 10);
      'A'..'F': Value := Value or Cardinal(Ord(C) - Ord('A') + 10);
    else
      Exit;
    end;
  end;
  Result := True;
end;

{ Jsons.Decode turns \uXXXX into a single Char (lossy above $FF on D7).
  Rewrite escapes >= $80 (incl. surrogate pairs) to raw UTF-8 bytes beforehand;
  ASCII escapes (", \u000a, ...) are left for Jsons to decode. }
function NormalizeUnicodeEscapes(const S: TCString): TCString;
var
  I: Integer;
  CP, Low: Cardinal;
begin
  Result := '';
  I := 1;
  while I <= Length(S) do
  begin
    if S[I] <> '\' then
    begin
      Result := Result + S[I];
      Inc(I);
    end
    else if (I < Length(S)) and (S[I + 1] = 'u') and HexAt(S, I + 2, CP) and
            (CP >= $80) then
    begin
      Inc(I, 6);
      if (CP >= $D800) and (CP <= $DBFF) and (I + 1 <= Length(S)) and
         (S[I] = '\') and (S[I + 1] = 'u') and HexAt(S, I + 2, Low) and
         (Low >= $DC00) and (Low <= $DFFF) then
      begin
        CP := $10000 + ((CP - $D800) shl 10) + (Low - $DC00);
        Inc(I, 6);
      end;
      Result := Result + CodePointToUtf8(CP);
    end
    else
    begin
      { keep the escape pair intact so "\\u00e9" is not misread }
      Result := Result + S[I];
      if I < Length(S) then Result := Result + S[I + 1];
      Inc(I, 2);
    end;
  end;
end;
{$ENDIF}

function JsonStr(const AText: TCString): TCString;
  function U16(AUnit: Cardinal): TCString;
  begin
    Result := '\u' + LowerCase(IntToHex(AUnit, 4));
  end;

var
  V: TJsonValue;
  I, N, K: Integer;
  B: Byte;
  CP: Cardinal;
  S: TUtf8Bytes;
begin
  S := CStrToUtf8(AText);   { work on UTF-8 bytes on every compiler }
  { manual decode: D7's UTF8Decode rejects 4-byte sequences }
  V := TJsonValue.Create(nil);
  try
    Result := '"';
    I := 1;
    while I <= Length(S) do
    begin
      B := Byte(S[I]);
      if B < $80 then
      begin
        Result := Result + V.Encode(string(S[I]));          { json4delphi escaping }
        Inc(I);
        Continue;
      end;
      if (B and $E0) = $C0 then begin N := 1; CP := B and $1F; end
      else if (B and $F0) = $E0 then begin N := 2; CP := B and $0F; end
      else if (B and $F8) = $F0 then begin N := 3; CP := B and $07; end
      else begin N := -1; CP := B; end;
      if (N > 0) and (I + N <= Length(S)) then
      begin
        for K := 1 to N do
          if (Byte(S[I + K]) and $C0) = $80 then
            CP := (CP shl 6) or (Byte(S[I + K]) and $3F)
          else
          begin
            N := -1;
            Break;
          end;
      end
      else
        N := -1;
      if N < 0 then
      begin
        Result := Result + U16(B);   { invalid byte: keep as Latin-1 }
        Inc(I);
        Continue;
      end;
      Inc(I, N + 1);
      if CP >= $10000 then
      begin
        Dec(CP, $10000);
        Result := Result + U16($D800 + (CP shr 10)) + U16($DC00 + (CP and $3FF));
      end
      else
        Result := Result + U16(CP);
    end;
    Result := Result + '"';
  finally
    V.Free;
  end;
end;

{ Copies a parsed object's pairs into Dest; False (Dest cleared) if any value is
  an object or array. }
function FlatObjectToStrings(Obj: TJsonObject; Dest: TStrings): Boolean;
var
  I, Idx: Integer;
  Pair: TJsonPair;
begin
  Result := False;
  Dest.Clear;
  for I := 0 to Obj.Count - 1 do
  begin
    Pair := Obj.Items[I];
    if Pair.Value.ValueType in [jvObject, jvArray] then
    begin
      Dest.Clear;
      Exit;
    end;
    { Not Dest.Values[Name] := ...: assigning '' there DELETES the entry, which
      would make an empty string indistinguishable from a missing key. }
    Idx := Dest.IndexOfName(Pair.Name);
    if Idx >= 0 then
      Dest[Idx] := Pair.Name + '=' + Pair.Value.AsString   { duplicate key: last wins }
    else
      Dest.Add(Pair.Name + '=' + Pair.Value.AsString);     { null -> '' }
  end;
  Result := True;
end;

function PrepareInput(const AJson: TCString): TCString;
begin
{$IFDEF CASTALIA_MODERN}
  Result := AJson;   { UTF-16 build: Jsons decodes \uXXXX natively (unverified) }
{$ELSE}
  Result := NormalizeUnicodeEscapes(AJson);
{$ENDIF}
end;

function JsonParseFlat(const AJson: TCString; Dest: TStrings): Boolean;
var
  Obj: TJsonObject;
begin
  Dest.Clear;
  Result := False;
  Obj := TJsonObject.Create;
  try
    try
      Obj.Parse(PrepareInput(AJson));
    except
      on Exception do Exit;     { json4delphi raises on malformed input }
    end;
    Result := FlatObjectToStrings(Obj, Dest);
  finally
    Obj.Free;
  end;
end;

function JsonParseFlatArray(const AJson: TCString; Items: TObjectList): Boolean;
var
  J: TJson;
  I: Integer;
  Row: TStringList;
begin
  Items.Clear;
  Result := False;
  J := TJson.Create;
  try
    try
      J.Parse(PrepareInput(AJson));
    except
      on Exception do Exit;
    end;
    if J.StructType <> jsArray then Exit;
    for I := 0 to J.JsonArray.Count - 1 do
    begin
      if J.JsonArray[I].ValueType <> jvObject then
      begin
        Items.Clear;
        Exit;
      end;
      Row := TStringList.Create;
      Items.Add(Row);
      if not FlatObjectToStrings(J.JsonArray[I].AsObject, Row) then
      begin
        Items.Clear;
        Exit;
      end;
    end;
    Result := True;
  finally
    J.Free;
  end;
end;

end.
