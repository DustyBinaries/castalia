unit CastaliaBinder;

{$I Castalia.inc}

{ Binds text values (route parameters, JSON fields, query values) into the
  PUBLISHED properties of an object, converting by RTTI. Delphi 7 has no
  attributes or method-parameter RTTI, so properties are the binding targets.

  Supported property types and accepted text:
    Integer, Byte, Word, subranges ...  optional '-' and digits, range-checked
                                        against the property's own range
    Int64                               same, 64 bit
    Boolean                             true/false/1/0/yes/no/on/off (any case)
    enumerations                        the value name, any case
    Double/Single/Extended/Currency     '.' as decimal separator, no thousands separator
    string (AnsiString/WideString)      stored as given (TCString)
  Anything else (sets, classes, variants...) is reported as unsupported.
  Read-only properties cannot be bound.

  Binding only ever touches the properties you name. Never bind a whole request
  into an object that has sensitive published properties (such as "IsAdmin"):
  BindFields takes an explicit allowlist for that reason. }

interface

uses
  Classes, SysUtils, TypInfo, CastaliaStrings;

type
  { Programming mistake (unknown property in an allowlist, ...), not bad input. }
  EBindError = class(Exception);

{ Sets ATarget.APropName from text. Returns False with a short message in
  AError (for example 'must be an integer') when the value is not acceptable.
  Raises EBindError if the property does not exist, is not published, or is not
  writable: that is a bug in the caller, not in the request. }
function SetPropertyFromText(ATarget: TObject; const APropName, AValue: TCString;
  out AError: TCString): Boolean;

{ True if ATarget has a published, writable property of a supported type with
  that name (case-insensitive). }
function CanBind(ATarget: TObject; const APropName: TCString): Boolean;

{ Binds from ASource (Name=Value lines, e.g. from JsonParseFlat) into ATarget,
  only for the comma-separated names in AAllowed that are PRESENT in ASource.
  Fields not in the allowlist are ignored. Each failure adds Name=message to
  AErrors (may be nil). Returns True when every present, allowed field bound.
  Raises EBindError if an allowed name is not a bindable property. }
function BindFields(ATarget: TObject; ASource: TStrings; const AAllowed: TCString;
  AErrors: TStrings): Boolean;

implementation

function FindProp(ATarget: TObject; const AName: TCString): PPropInfo;
begin
  Result := GetPropInfo(ATarget, AName);     { published only; case-insensitive }
end;

function IsIntegerText(const S: string): Boolean;
var
  I, Start: Integer;
begin
  Result := False;
  if S = '' then Exit;
  Start := 1;
  if S[1] = '-' then Start := 2;
  if (Start > Length(S)) or (Length(S) - Start + 1 > 19) then Exit;
  for I := Start to Length(S) do
    if not (S[I] in ['0'..'9']) then Exit;
  Result := True;
end;

function ParseBool(const S: string; out AValue: Boolean): Boolean;
var
  V: string;
begin
  Result := True;
  V := LowerCase(S);
  if (V = 'true') or (V = '1') or (V = 'yes') or (V = 'on') then
    AValue := True
  else if (V = 'false') or (V = '0') or (V = 'no') or (V = 'off') then
    AValue := False
  else
    Result := False;
end;

function ParseFloat(const S: string; out AValue: Extended): Boolean;
var
  FS: TFormatSettings;
  T: string;
begin
  T := Trim(S);
  Result := False;
  if T = '' then Exit;
  GetLocaleFormatSettings(0, FS);       { start from the invariant-ish defaults ... }
  FS.DecimalSeparator := '.';           { ... then force what we document }
  FS.ThousandSeparator := #0;
  Result := TextToFloat(PChar(T), AValue, fvExtended, FS);
end;

function EnumNames(ATypeInfo: PTypeInfo): string;
var
  TD: PTypeData;
  I: Integer;
begin
  TD := GetTypeData(ATypeInfo);
  Result := '';
  for I := TD^.MinValue to TD^.MaxValue do
  begin
    if Result <> '' then Result := Result + ', ';
    Result := Result + GetEnumName(ATypeInfo, I);
  end;
end;

function SetPropertyFromText(ATarget: TObject; const APropName, AValue: TCString;
  out AError: TCString): Boolean;
var
  P: PPropInfo;
  TD: PTypeData;
  TypeName: string;
  N: Int64;
  B: Boolean;
  F: Extended;
  E: Integer;
  Min64, Max64: Int64;
begin
  Result := False;
  AError := '';
  P := FindProp(ATarget, APropName);
  if P = nil then
    raise EBindError.Create(ATarget.ClassName + ' has no published property "' +
      APropName + '"');
  if P^.SetProc = nil then
    raise EBindError.Create(ATarget.ClassName + '.' + APropName + ' is read-only');

  case P^.PropType^^.Kind of
    tkInteger:
      begin
        if not IsIntegerText(AValue) then
        begin
          AError := 'must be an integer';
          Exit;
        end;
        N := StrToInt64(AValue);
        TD := GetTypeData(P^.PropType^);
        case TD^.OrdType of
          otSByte, otUByte, otSWord, otUWord, otSLong:
            begin
              Min64 := TD^.MinValue;
              Max64 := TD^.MaxValue;
            end;
        else  { otULong: MinValue/MaxValue do not fit a signed Longint }
          Min64 := 0;
          Max64 := High(Cardinal);
        end;
        if (N < Min64) or (N > Max64) then
        begin
          AError := 'must be between ' + IntToStr(Min64) + ' and ' + IntToStr(Max64);
          Exit;
        end;
        SetOrdProp(ATarget, P, Longint(N));
      end;

    tkInt64:
      begin
        if not IsIntegerText(AValue) then
        begin
          AError := 'must be an integer';
          Exit;
        end;
        Val(AValue, N, E);                    { range-checks against Int64 }
        if E <> 0 then
        begin
          AError := 'is out of range';
          Exit;
        end;
        SetInt64Prop(ATarget, P, N);
      end;

    tkEnumeration:
      begin
        TypeName := P^.PropType^^.Name;
        if (TypeName = 'Boolean') or (TypeName = 'ByteBool') or
           (TypeName = 'WordBool') or (TypeName = 'LongBool') then
        begin
          if not ParseBool(AValue, B) then
          begin
            AError := 'must be true or false';
            Exit;
          end;
          SetOrdProp(ATarget, P, Ord(B));
        end
        else
        begin
          N := GetEnumValue(P^.PropType^, AValue);
          if N < 0 then
          begin
            AError := 'must be one of: ' + EnumNames(P^.PropType^);
            Exit;
          end;
          SetOrdProp(ATarget, P, Longint(N));
        end;
      end;

    tkFloat:
      begin
        if not ParseFloat(AValue, F) then
        begin
          AError := 'must be a number';
          Exit;
        end;
        SetFloatProp(ATarget, P, F);
      end;

    tkString, tkLString:
      SetStrProp(ATarget, P, AValue);
{$IFDEF CASTALIA_MODERN}
    tkUString:
      SetStrProp(ATarget, P, AValue);
{$ENDIF}

    tkWString:
      SetWideStrProp(ATarget, P, UTF8Decode(AValue));
  else
    AError := 'has an unsupported type';
    Exit;
  end;
  Result := True;
end;

function CanBind(ATarget: TObject; const APropName: TCString): Boolean;
var
  P: PPropInfo;
begin
  P := FindProp(ATarget, APropName);
  Result := (P <> nil) and (P^.SetProc <> nil) and
    (P^.PropType^^.Kind in [tkInteger, tkInt64, tkEnumeration, tkFloat,
                            tkString, tkLString, tkWString
{$IFDEF CASTALIA_MODERN}, tkUString{$ENDIF}]);
end;

function BindFields(ATarget: TObject; ASource: TStrings; const AAllowed: TCString;
  AErrors: TStrings): Boolean;
var
  Names: TStringList;
  I: Integer;
  Name, Err: TCString;
begin
  Result := True;
  Names := TStringList.Create;
  try
    Names.CommaText := AAllowed;
    for I := 0 to Names.Count - 1 do
    begin
      Name := Trim(Names[I]);
      if Name = '' then Continue;
      if not CanBind(ATarget, Name) then
        raise EBindError.Create('Cannot bind "' + Name + '" on ' + ATarget.ClassName +
          ': not a published, writable property of a supported type');
      if ASource.IndexOfName(Name) < 0 then Continue;       { absent: leave as is }
      if not SetPropertyFromText(ATarget, Name, ASource.Values[Name], Err) then
      begin
        Result := False;
        if AErrors <> nil then AErrors.Add(Name + '=' + Err);
      end;
    end;
  finally
    Names.Free;
  end;
end;

end.
