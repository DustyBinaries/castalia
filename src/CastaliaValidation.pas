unit CastaliaValidation;

{$I Castalia.inc}

{ Rule-string validation (ROADMAP phase 6), in the style  'required|email|max:100'.

      V := TCastaliaValidator.Create;
      try
        V.Rule('title', 'required|max:200');
        V.Rule('email', 'required|email');
        V.Rule('age',   'integer|between:0,150');
        if not V.Validate(Input) then ... V.Errors holds  Field=message  lines
      finally
        V.Free;
      end;

  or in one call from a controller (see TCastaliaController.Validate):

      if not Validate('title=required|max:200;email=required|email') then Exit;

  Semantics
    - A field is "blank" when it is absent or only whitespace. A blank field fails
      only 'required'; every other rule is skipped for it (so optional fields are
      simply left without 'required').
    - Rules run left to right and stop at the first failure: each field reports at
      most ONE message, the format TCastaliaController.Invalid expects.
    - min, max and between compare the NUMBER when the field also has 'integer' or
      'numeric', otherwise the LENGTH in characters (not bytes: "caf" + e-acute is 4).
    - Messages do not repeat the field name ("is required", "must be at least 3
      characters"); override them with Message().
    - Everything is ASCII-aware only where stated (email, url, alpha, ...).
    - A malformed rule string (unknown rule, bad argument) raises EValidationError
      when the rule is added: it is a programming error, found at startup.

  Rules
    required            present and not blank
    integer             optional '-' and digits (up to 18)
    numeric             optional '-', digits and an optional '.digits'
    boolean             true/false/1/0/yes/no/on/off, any case
    email               a plain ASCII address: local@domain.tld (no IDN, no quotes)
    url                 http:// or https:// with a host and optional port
    date                yyyy-mm-dd, a real calendar date
    alpha alnum slug uuid hex   as the route constraints of the same name
    min:n max:n between:a,b     number or length, see above
    digits:n            exactly n digits
    in:a,b,c            one of the listed values (exact, case-sensitive)
    not_in:a,b,c        none of the listed values
    same:field          equal to another field of the input
    different:field     not equal to another field of the input

  There are no regular expressions on Delphi 7, so there is no 'regex' rule. }

interface

uses
  Classes, SysUtils, Contnrs, CastaliaStrings, CastaliaRouteConstraints;

type
  { A rule string that cannot be understood: a bug in the caller, not bad input. }
  EValidationError = class(Exception);

  TRuleKind = (rkRequired, rkInteger, rkNumeric, rkBoolean, rkEmail, rkUrl, rkDate,
    rkConstraint, rkMin, rkMax, rkBetween, rkDigits, rkIn, rkNotIn, rkSame,
    rkDifferent);

  TRuleSpec = class
  private
    FKind: TRuleKind;
    FName: string;
    FArg: string;
    FLo, FHi: Extended;
    FItems: TStringList;
    FConstraint: TRouteConstraint;
  public
    constructor Create(const AName, AArg: string);
    destructor Destroy; override;
    property Kind: TRuleKind read FKind;
    property Name: string read FName;
  end;

  TFieldRules = class
  private
    FField: TCString;
    FSpecs: TObjectList;
    FRequired: Boolean;
    FNumeric: Boolean;
  public
    constructor Create(const AField: TCString);
    destructor Destroy; override;
  end;

  TCastaliaValidator = class
  private
    FFields: TObjectList;
    FMessages: TStringList;
    FErrors: TStringList;
    FSource: TStrings;
    function FindField(const AField: TCString): TFieldRules;
    function MessageFor(const AField: TCString; ASpec: TRuleSpec;
      const ADefault: string): string;
    function SourceValue(const AField: TCString): TCString;
    { Returns '' when the value passes, otherwise the (default) message. }
    function Check(AFields: TFieldRules; ASpec: TRuleSpec; const AValue: TCString): string;
  public
    constructor Create;
    destructor Destroy; override;
    { Adds rules for a field ('required|max:200'); may be called more than once per
      field. Returns Self so calls chain. Raises EValidationError on a bad rule. }
    function Rule(const AField, ARules: TCString): TCastaliaValidator;
    { Replaces the message of a rule: Message('title', 'max', 'is too long'), or for
      every field: Message('', 'required', 'cannot be left empty'). A field-specific
      message wins. }
    procedure Message(const AField, ARule, AText: TCString);
    { Validates Name=Value lines (e.g. from JsonParseFlat). True when nothing failed. }
    function Validate(ASource: TStrings): Boolean;
    { One Field=message line per failed field, in rule order. Valid until the next
      Validate. }
    property Errors: TStringList read FErrors;
  end;

{ One-call form. ARules is  'field=rule|rule;field=rule|rule'  (fields separated by
  ';', so a rule argument cannot contain ';'). Failures are APPENDED to AErrors.
  Raises EValidationError on a malformed rule string. }
function ValidateFields(ASource: TStrings; const ARules: TCString;
  AErrors: TStrings): Boolean;

{ The building blocks, public so they can be reused and tested. }
function IsEmailAddress(const S: TCString): Boolean;
function IsHttpUrl(const S: TCString): Boolean;
function IsIsoDate(const S: TCString): Boolean;
{ Length in characters: UTF-8 sequences count once on Delphi 7. }
function CharLength(const S: TCString): Integer;

implementation

{ ---- helpers ---- }

function CharLength(const S: TCString): Integer;
{$IFNDEF CASTALIA_MODERN}
var
  I: Integer;
{$ENDIF}
begin
{$IFDEF CASTALIA_MODERN}
  Result := Length(S);
{$ELSE}
  Result := 0;
  for I := 1 to Length(S) do
    if (Ord(S[I]) and $C0) <> $80 then      { not a continuation byte }
      Inc(Result);
{$ENDIF}
end;

function IsDigitChar(C: Char): Boolean;
begin
  Result := C in ['0'..'9'];
end;

function IsAlnumChar(C: Char): Boolean;
begin
  Result := C in ['a'..'z', 'A'..'Z', '0'..'9'];
end;

{ [-]digits (at most 18, so it always fits Int64) }
function IsIntegerText(const S: string): Boolean;
var
  I, Start: Integer;
begin
  Result := False;
  Start := 1;
  if (S <> '') and (S[1] = '-') then Start := 2;
  if (Start > Length(S)) or (Length(S) - Start + 1 > 18) then Exit;
  for I := Start to Length(S) do
    if not IsDigitChar(S[I]) then Exit;
  Result := True;
end;

{ [-]digits[.digits]; Val always uses '.', whatever the locale }
function ParseNumber(const S: string; out AValue: Extended): Boolean;
var
  I, Start, Dot, Code: Integer;
begin
  Result := False;
  AValue := 0;
  Start := 1;
  if (S <> '') and (S[1] = '-') then Start := 2;
  if Start > Length(S) then Exit;
  Dot := 0;
  for I := Start to Length(S) do
    if S[I] = '.' then
    begin
      if (Dot <> 0) or (I = Start) or (I = Length(S)) then Exit;
      Dot := I;
    end
    else if not IsDigitChar(S[I]) then Exit;
  if Length(S) > 40 then Exit;
  Val(S, AValue, Code);
  Result := Code = 0;
end;

function IsBooleanText(const S: string): Boolean;
var
  V: string;
begin
  V := LowerCase(S);
  Result := (V = 'true') or (V = 'false') or (V = '1') or (V = '0') or
    (V = 'yes') or (V = 'no') or (V = 'on') or (V = 'off');
end;

function ValidDomain(const D: string; ARequireTld: Boolean): Boolean;
var
  Rest, Lbl: string;
  P, Labels, I: Integer;
begin
  Result := False;
  if (D = '') or (Length(D) > 253) then Exit;
  Rest := D;
  Labels := 0;
  repeat
    P := Pos('.', Rest);
    if P = 0 then Lbl := Rest else Lbl := Copy(Rest, 1, P - 1);
    if (Lbl = '') or (Length(Lbl) > 63) then Exit;
    if (Lbl[1] = '-') or (Lbl[Length(Lbl)] = '-') then Exit;
    for I := 1 to Length(Lbl) do
      if not (IsAlnumChar(Lbl[I]) or (Lbl[I] = '-')) then Exit;
    Inc(Labels);
    if P = 0 then Break;
    Delete(Rest, 1, P);
  until False;
  if ARequireTld then
  begin
    if Labels < 2 then Exit;
    if Length(Lbl) < 2 then Exit;                 { Lbl is the last label here }
    for I := 1 to Length(Lbl) do
      if not (Lbl[I] in ['a'..'z', 'A'..'Z']) then Exit;
  end;
  Result := True;
end;

function IsEmailAddress(const S: TCString): Boolean;
var
  At, I: Integer;
  Local, Domain: string;
begin
  Result := False;
  if (S = '') or (Length(S) > 254) then Exit;
  At := Pos('@', S);
  if At < 2 then Exit;
  Local := Copy(S, 1, At - 1);
  Domain := Copy(S, At + 1, MaxInt);
  if Pos('@', Domain) > 0 then Exit;
  if Length(Local) > 64 then Exit;
  if (Local[1] = '.') or (Local[Length(Local)] = '.') or (Pos('..', Local) > 0) then Exit;
  for I := 1 to Length(Local) do
    if not (IsAlnumChar(Local[I]) or
            (Local[I] in ['.', '!', '#', '$', '%', '&', '''', '*', '+', '/', '=',
                          '?', '^', '_', '`', '{', '|', '}', '~', '-'])) then Exit;
  Result := ValidDomain(Domain, True);
end;

function IsHttpUrl(const S: TCString): Boolean;
var
  Rest, Host, Port: string;
  P, I, N: Integer;
begin
  Result := False;
  if Length(S) > 2048 then Exit;
  for I := 1 to Length(S) do
    if (S[I] <= ' ') or (S[I] = #127) or (S[I] in ['"', '<', '>', '\', '^', '`', '{', '|', '}']) then
      Exit;
  if LowerCase(Copy(S, 1, 7)) = 'http://' then Rest := Copy(S, 8, MaxInt)
  else if LowerCase(Copy(S, 1, 8)) = 'https://' then Rest := Copy(S, 9, MaxInt)
  else Exit;
  P := 1;
  while (P <= Length(Rest)) and not (Rest[P] in ['/', '?', '#']) do Inc(P);
  Host := Copy(Rest, 1, P - 1);
  I := Pos(':', Host);
  if I > 0 then
  begin
    Port := Copy(Host, I + 1, MaxInt);
    Host := Copy(Host, 1, I - 1);
    if (Port = '') or (Length(Port) > 5) then Exit;
    for N := 1 to Length(Port) do
      if not IsDigitChar(Port[N]) then Exit;
    N := StrToInt(Port);
    if (N < 1) or (N > 65535) then Exit;
  end;
  Result := ValidDomain(Host, False);
end;

function IsIsoDate(const S: TCString): Boolean;
var
  Y, M, D, Max: Integer;
  I: Integer;
begin
  Result := False;
  if Length(S) <> 10 then Exit;
  for I := 1 to 10 do
    if (I = 5) or (I = 8) then
    begin
      if S[I] <> '-' then Exit;
    end
    else if not IsDigitChar(S[I]) then Exit;
  Y := StrToInt(Copy(S, 1, 4));
  M := StrToInt(Copy(S, 6, 2));
  D := StrToInt(Copy(S, 9, 2));
  if (Y < 1) or (M < 1) or (M > 12) or (D < 1) then Exit;
  case M of
    4, 6, 9, 11: Max := 30;
    2: if ((Y mod 4 = 0) and (Y mod 100 <> 0)) or (Y mod 400 = 0) then Max := 29 else Max := 28;
  else
    Max := 31;
  end;
  Result := D <= Max;
end;

{ ---- TRuleSpec ---- }

constructor TRuleSpec.Create(const AName, AArg: string);
var
  HasArg: Boolean;
  Rest: string;
  P: Integer;

  procedure NeedNumber(const AText: string; out AValue: Extended);
  begin
    if not ParseNumber(AText, AValue) then
      raise EValidationError.Create('Rule "' + FName + '": "' + AText + '" is not a number');
  end;

begin
  inherited Create;
  FItems := TStringList.Create;
  FName := LowerCase(AName);
  FArg := AArg;
  HasArg := AArg <> '';

  if FName = 'required' then FKind := rkRequired
  else if FName = 'integer' then FKind := rkInteger
  else if FName = 'numeric' then FKind := rkNumeric
  else if FName = 'boolean' then FKind := rkBoolean
  else if FName = 'email' then FKind := rkEmail
  else if FName = 'url' then FKind := rkUrl
  else if FName = 'date' then FKind := rkDate
  else if (FName = 'alpha') or (FName = 'alnum') or (FName = 'slug') or
          (FName = 'uuid') or (FName = 'hex') then
  begin
    FKind := rkConstraint;
    FConstraint := TRouteConstraint.Create(FName);
  end
  else if FName = 'min' then FKind := rkMin
  else if FName = 'max' then FKind := rkMax
  else if FName = 'between' then FKind := rkBetween
  else if FName = 'digits' then FKind := rkDigits
  else if FName = 'in' then FKind := rkIn
  else if FName = 'not_in' then FKind := rkNotIn
  else if FName = 'same' then FKind := rkSame
  else if FName = 'different' then FKind := rkDifferent
  else
    raise EValidationError.Create('Unknown validation rule "' + AName + '"');

  case FKind of
    rkMin, rkMax:
      begin
        if not HasArg then
          raise EValidationError.Create('Rule "' + FName + '" needs a number, e.g. ' + FName + ':3');
        NeedNumber(AArg, FLo);
      end;
    rkBetween:
      begin
        P := Pos(',', AArg);
        if P = 0 then
          raise EValidationError.Create('Rule "between" needs two numbers, e.g. between:1,10');
        FItems.Add(Copy(AArg, 1, P - 1));
        FItems.Add(Copy(AArg, P + 1, MaxInt));
        NeedNumber(FItems[0], FLo);
        NeedNumber(FItems[1], FHi);
        if FLo > FHi then
          raise EValidationError.Create('Rule "between": the first number is above the second');
      end;
    rkDigits:
      begin
        if not IsIntegerText(AArg) or (AArg[1] = '-') or (StrToInt(AArg) < 1) then
          raise EValidationError.Create('Rule "digits" needs a positive count, e.g. digits:4');
        FLo := StrToInt(AArg);
      end;
    rkIn, rkNotIn:
      begin
        Rest := AArg;
        repeat
          P := Pos(',', Rest);
          if P = 0 then
          begin
            FItems.Add(Rest);
            Break;
          end;
          FItems.Add(Copy(Rest, 1, P - 1));
          Delete(Rest, 1, P);
        until False;
        for P := 0 to FItems.Count - 1 do
          if FItems[P] = '' then
            raise EValidationError.Create('Rule "' + FName +
              '" needs a comma-separated list, e.g. ' + FName + ':a,b');
      end;
    rkSame, rkDifferent:
      if not HasArg then
        raise EValidationError.Create('Rule "' + FName + '" needs a field name, e.g. ' + FName + ':other');
  else
    if HasArg then
      raise EValidationError.Create('Rule "' + FName + '" takes no argument');
  end;
end;

destructor TRuleSpec.Destroy;
begin
  FItems.Free;
  FConstraint.Free;
  inherited Destroy;
end;

{ ---- TFieldRules ---- }

constructor TFieldRules.Create(const AField: TCString);
begin
  inherited Create;
  FField := AField;
  FSpecs := TObjectList.Create(True);
end;

destructor TFieldRules.Destroy;
begin
  FSpecs.Free;
  inherited Destroy;
end;

{ ---- TCastaliaValidator ---- }

constructor TCastaliaValidator.Create;
begin
  inherited Create;
  FFields := TObjectList.Create(True);
  FMessages := TStringList.Create;
  FErrors := TStringList.Create;
end;

destructor TCastaliaValidator.Destroy;
begin
  FErrors.Free;
  FMessages.Free;
  FFields.Free;
  inherited Destroy;
end;

function TCastaliaValidator.FindField(const AField: TCString): TFieldRules;
var
  I: Integer;
begin
  for I := 0 to FFields.Count - 1 do
    if TFieldRules(FFields[I]).FField = AField then
    begin
      Result := TFieldRules(FFields[I]);
      Exit;
    end;
  Result := nil;
end;

function TCastaliaValidator.Rule(const AField, ARules: TCString): TCastaliaValidator;
var
  F: TFieldRules;
  Specs: TObjectList;
  Rest, Item, Name, Arg: string;
  P, I: Integer;
  Spec: TRuleSpec;
begin
  Result := Self;
  if Trim(AField) = '' then
    raise EValidationError.Create('A validation rule needs a field name');
  if Trim(ARules) = '' then
    raise EValidationError.Create('No rules given for field "' + AField + '"');
  { parse everything first so a bad rule leaves the validator unchanged }
  Specs := TObjectList.Create(True);
  try
    Rest := ARules;
    repeat
      P := Pos('|', Rest);
      if P = 0 then Item := Rest else Item := Copy(Rest, 1, P - 1);
      Item := Trim(Item);
      if Item = '' then
        raise EValidationError.Create('Empty rule in "' + ARules + '" for field "' + AField + '"');
      Arg := '';
      Name := Item;
      if Pos(':', Item) > 0 then
      begin
        Name := Copy(Item, 1, Pos(':', Item) - 1);
        Arg := Copy(Item, Pos(':', Item) + 1, MaxInt);
      end;
      Specs.Add(TRuleSpec.Create(Name, Arg));
      if P = 0 then Break;
      Delete(Rest, 1, P);
    until False;

    F := FindField(AField);
    if F = nil then
    begin
      F := TFieldRules.Create(AField);
      FFields.Add(F);
    end;
    Specs.OwnsObjects := False;
    for I := 0 to Specs.Count - 1 do
    begin
      Spec := TRuleSpec(Specs[I]);
      F.FSpecs.Add(Spec);
      if Spec.Kind = rkRequired then F.FRequired := True;
      if Spec.Kind in [rkInteger, rkNumeric] then F.FNumeric := True;
    end;
  finally
    Specs.Free;
  end;
end;

procedure TCastaliaValidator.Message(const AField, ARule, AText: TCString);
var
  Key: string;
  I: Integer;
begin
  Key := LowerCase(ARule);
  if AField <> '' then Key := AField + '.' + Key;
  I := FMessages.IndexOfName(Key);
  if I >= 0 then FMessages.Delete(I);
  FMessages.Add(Key + '=' + AText);        { Values[] would drop an empty text }
end;

function TCastaliaValidator.MessageFor(const AField: TCString; ASpec: TRuleSpec;
  const ADefault: string): string;
var
  I: Integer;
begin
  I := FMessages.IndexOfName(AField + '.' + ASpec.FName);
  if I < 0 then I := FMessages.IndexOfName(ASpec.FName);
  if I >= 0 then
    Result := Copy(FMessages[I], Pos('=', FMessages[I]) + 1, MaxInt)
  else
    Result := ADefault;
end;

function TCastaliaValidator.SourceValue(const AField: TCString): TCString;
begin
  if FSource.IndexOfName(AField) >= 0 then
    Result := FSource.Values[AField]
  else
    Result := '';
end;

function TCastaliaValidator.Check(AFields: TFieldRules; ASpec: TRuleSpec;
  const AValue: TCString): string;
var
  N: Extended;
  Len, I: Integer;
  Found: Boolean;
  Unit_: string;

  function Bound(const AText: string): string;
  begin
    Result := AText + Unit_;
  end;

begin
  Result := '';
  if AFields.FNumeric then Unit_ := '' else Unit_ := ' characters';
  case ASpec.FKind of
    rkInteger:
      if not IsIntegerText(AValue) then Result := 'must be an integer';
    rkNumeric:
      if not ParseNumber(AValue, N) then Result := 'must be a number';
    rkBoolean:
      if not IsBooleanText(AValue) then Result := 'must be true or false';
    rkEmail:
      if not IsEmailAddress(AValue) then Result := 'must be a valid email address';
    rkUrl:
      if not IsHttpUrl(AValue) then Result := 'must be a valid http or https URL';
    rkDate:
      if not IsIsoDate(AValue) then Result := 'must be a date as yyyy-mm-dd';
    rkConstraint:
      if not ASpec.FConstraint.Accepts(AValue) then
      begin
        if ASpec.FName = 'alpha' then Result := 'may only contain letters'
        else if ASpec.FName = 'alnum' then Result := 'may only contain letters and digits'
        else if ASpec.FName = 'slug' then Result := 'must be a slug (lowercase letters, digits and hyphens)'
        else if ASpec.FName = 'uuid' then Result := 'must be a UUID'
        else Result := 'must be hexadecimal';
      end;
    rkMin, rkMax, rkBetween:
      begin
        if AFields.FNumeric then
        begin
          if not ParseNumber(AValue, N) then
          begin
            Result := 'must be a number';
            Exit;
          end;
        end
        else
          N := CharLength(AValue);
        case ASpec.FKind of
          rkMin:
            if N < ASpec.FLo then Result := 'must be at least ' + Bound(ASpec.FArg);
          rkMax:
            if N > ASpec.FLo then Result := 'must be at most ' + Bound(ASpec.FArg);
        else
          if (N < ASpec.FLo) or (N > ASpec.FHi) then
            Result := 'must be between ' + ASpec.FItems[0] + ' and ' + Bound(ASpec.FItems[1]);
        end;
      end;
    rkDigits:
      begin
        Len := Length(AValue);
        Found := Len = Trunc(ASpec.FLo);
        if Found then
          for I := 1 to Len do
            if not IsDigitChar(AValue[I]) then Found := False;
        if not Found then Result := 'must be exactly ' + ASpec.FArg + ' digits';
      end;
    rkIn, rkNotIn:
      begin
        Found := False;
        for I := 0 to ASpec.FItems.Count - 1 do
          if ASpec.FItems[I] = AValue then      { exact: IndexOf ignores case }
          begin
            Found := True;
            Break;
          end;
        if (ASpec.FKind = rkIn) and not Found then
          Result := 'must be one of: ' + ASpec.FArg
        else if (ASpec.FKind = rkNotIn) and Found then
          Result := 'must not be one of: ' + ASpec.FArg;
      end;
    rkSame:
      if SourceValue(ASpec.FArg) <> AValue then
        Result := 'must match ' + ASpec.FArg;
    rkDifferent:
      if SourceValue(ASpec.FArg) = AValue then
        Result := 'must be different from ' + ASpec.FArg;
  end;
end;

function TCastaliaValidator.Validate(ASource: TStrings): Boolean;
var
  I, J: Integer;
  F: TFieldRules;
  Spec: TRuleSpec;
  Value, Msg: string;
  Req: TRuleSpec;
begin
  FErrors.Clear;
  FSource := ASource;
  try
    for I := 0 to FFields.Count - 1 do
    begin
      F := TFieldRules(FFields[I]);
      Value := SourceValue(F.FField);
      if Trim(Value) = '' then
      begin
        if F.FRequired then
        begin
          Req := nil;
          for J := 0 to F.FSpecs.Count - 1 do
            if TRuleSpec(F.FSpecs[J]).FKind = rkRequired then
            begin
              Req := TRuleSpec(F.FSpecs[J]);
              Break;
            end;
          FErrors.Add(F.FField + '=' + MessageFor(F.FField, Req, 'is required'));
        end;
        Continue;
      end;
      for J := 0 to F.FSpecs.Count - 1 do
      begin
        Spec := TRuleSpec(F.FSpecs[J]);
        if Spec.FKind = rkRequired then Continue;
        Msg := Check(F, Spec, Value);
        if Msg <> '' then
        begin
          FErrors.Add(F.FField + '=' + MessageFor(F.FField, Spec, Msg));
          Break;                                 { one message per field }
        end;
      end;
    end;
  finally
    FSource := nil;
  end;
  Result := FErrors.Count = 0;
end;

{ ---- one-call form ---- }

function ValidateFields(ASource: TStrings; const ARules: TCString;
  AErrors: TStrings): Boolean;
var
  V: TCastaliaValidator;
  Rest, Seg: string;
  P, Eq: Integer;
begin
  V := TCastaliaValidator.Create;
  try
    Rest := ARules;
    repeat
      P := Pos(';', Rest);
      if P = 0 then Seg := Rest else Seg := Copy(Rest, 1, P - 1);
      Seg := Trim(Seg);
      if Seg <> '' then
      begin
        Eq := Pos('=', Seg);
        if Eq < 2 then
          raise EValidationError.Create('Expected field=rules in "' + Seg + '"');
        V.Rule(Trim(Copy(Seg, 1, Eq - 1)), Copy(Seg, Eq + 1, MaxInt));
      end;
      if P = 0 then Break;
      Delete(Rest, 1, P);
    until False;
    Result := V.Validate(ASource);
    if (AErrors <> nil) and not Result then
      AErrors.AddStrings(V.Errors);
  finally
    V.Free;
  end;
end;

end.
