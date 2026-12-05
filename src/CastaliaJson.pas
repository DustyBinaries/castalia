unit CastaliaJson;

{$I Castalia.inc}

interface

uses
  Classes, SysUtils;

// Returns S as a quoted, escaped JSON string literal (UTF-8 bytes pass through).
function JsonStr(const S: string): string;

// Parses a FLAT JSON object (string/number/true/false/null values) into
// Name=Value pairs. Nested objects/arrays are rejected (returns False);
// null becomes ''. Placeholder until the full Castalia JSON DOM lands.
function JsonParseFlat(const AJson: string; Dest: TStrings): Boolean;

implementation

function JsonStr(const S: string): string;
var
  I: Integer;
  C: Char;
begin
  Result := '"';
  for I := 1 to Length(S) do
  begin
    C := S[I];
    case C of
      '"':  Result := Result + '\"';
      '\':  Result := Result + '\\';
      #8:   Result := Result + '\b';
      #9:   Result := Result + '\t';
      #10:  Result := Result + '\n';
      #12:  Result := Result + '\f';
      #13:  Result := Result + '\r';
    else
      if C < #32 then
        Result := Result + '\u' + IntToHex(Ord(C), 4)
      else
        Result := Result + C;
    end;
  end;
  Result := Result + '"';
end;

function CodePointToUtf8(CP: Cardinal): string;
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

type
  TFlatParser = class
  private
    FSrc: string;
    FPos: Integer;
    procedure SkipWs;
    function Hex4(out Value: Cardinal): Boolean;
    function ParseString(out S: string): Boolean;
    function ParseBare(out S: string): Boolean;
  public
    constructor Create(const ASrc: string);
    function Run(Dest: TStrings): Boolean;
  end;

constructor TFlatParser.Create(const ASrc: string);
begin
  inherited Create;
  FSrc := ASrc;
  FPos := 1;
end;

procedure TFlatParser.SkipWs;
begin
  while (FPos <= Length(FSrc)) and (FSrc[FPos] in [#9, #10, #13, ' ']) do
    Inc(FPos);
end;

function TFlatParser.Hex4(out Value: Cardinal): Boolean;
var
  I: Integer;
  C: Char;
begin
  Result := False;
  Value := 0;
  if FPos + 3 > Length(FSrc) then Exit;
  for I := 0 to 3 do
  begin
    C := FSrc[FPos + I];
    Value := Value shl 4;
    case C of
      '0'..'9': Value := Value or Cardinal(Ord(C) - Ord('0'));
      'a'..'f': Value := Value or Cardinal(Ord(C) - Ord('a') + 10);
      'A'..'F': Value := Value or Cardinal(Ord(C) - Ord('A') + 10);
    else
      Exit;
    end;
  end;
  Inc(FPos, 4);
  Result := True;
end;

function TFlatParser.ParseString(out S: string): Boolean;
var
  C: Char;
  CP, Low: Cardinal;
begin
  Result := False;
  S := '';
  if (FPos > Length(FSrc)) or (FSrc[FPos] <> '"') then Exit;
  Inc(FPos);
  while FPos <= Length(FSrc) do
  begin
    C := FSrc[FPos];
    Inc(FPos);
    if C = '"' then
    begin
      Result := True;
      Exit;
    end;
    if C <> '\' then
    begin
      S := S + C;
      Continue;
    end;
    if FPos > Length(FSrc) then Exit;
    C := FSrc[FPos];
    Inc(FPos);
    case C of
      '"', '\', '/': S := S + C;
      'b': S := S + #8;
      'f': S := S + #12;
      'n': S := S + #10;
      'r': S := S + #13;
      't': S := S + #9;
      'u':
        begin
          if not Hex4(CP) then Exit;
          { surrogate pair -> one code point }
          if (CP >= $D800) and (CP <= $DBFF) and
             (FPos + 1 <= Length(FSrc)) and
             (FSrc[FPos] = '\') and (FSrc[FPos + 1] = 'u') then
          begin
            Inc(FPos, 2);
            if not Hex4(Low) then Exit;
            CP := $10000 + ((CP - $D800) shl 10) + (Low - $DC00);
          end;
          S := S + CodePointToUtf8(CP);
        end;
    else
      Exit;
    end;
  end;
end;

function TFlatParser.ParseBare(out S: string): Boolean;
var
  Start: Integer;
begin
  Start := FPos;
  while (FPos <= Length(FSrc)) and
        not (FSrc[FPos] in [',', '}', #9, #10, #13, ' ']) do
    Inc(FPos);
  S := Copy(FSrc, Start, FPos - Start);
  Result := (S <> '') and not (S[1] in ['{', '[']);
  if Result and (S = 'null') then S := '';
end;

function TFlatParser.Run(Dest: TStrings): Boolean;
var
  Key, Val: string;
begin
  Result := False;
  SkipWs;
  if (FPos > Length(FSrc)) or (FSrc[FPos] <> '{') then Exit;
  Inc(FPos);
  SkipWs;
  if (FPos <= Length(FSrc)) and (FSrc[FPos] = '}') then
  begin
    Result := True;
    Exit;
  end;
  while True do
  begin
    SkipWs;
    if not ParseString(Key) then Exit;
    SkipWs;
    if (FPos > Length(FSrc)) or (FSrc[FPos] <> ':') then Exit;
    Inc(FPos);
    SkipWs;
    if FPos > Length(FSrc) then Exit;
    if FSrc[FPos] = '"' then
    begin
      if not ParseString(Val) then Exit;
    end
    else if not ParseBare(Val) then
      Exit;
    Dest.Values[Key] := Val;
    SkipWs;
    if FPos > Length(FSrc) then Exit;
    if FSrc[FPos] = ',' then
      Inc(FPos)
    else if FSrc[FPos] = '}' then
    begin
      Result := True;
      Exit;
    end
    else
      Exit;
  end;
end;

function JsonParseFlat(const AJson: string; Dest: TStrings): Boolean;
var
  P: TFlatParser;
begin
  Dest.Clear;
  P := TFlatParser.Create(AJson);
  try
    Result := P.Run(Dest);
  finally
    P.Free;
  end;
end;

end.
