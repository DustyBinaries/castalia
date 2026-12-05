unit CastaliaGlassBead;

{$I Castalia.inc}

(* Glass Bead: Castalia's template engine (ROADMAP phase 3), first slice.

  A template is parsed once into a tree (TGlassTemplate.Create) and can then be
  rendered any number of times, from any number of threads at once: the tree is
  never changed by rendering. No Pascal is compiled or evaluated at run time.

  Syntax
    {{ expr }}            output, HTML-escaped        {!! expr !!}   output, raw
    {{-- comment --}}     dropped
    @if(expr) @elseif(expr) @else @endif
    @foreach(list as item) ... @empty ... @endforeach     (inside: loop.index ...)
    @@                    a literal @        @{{   a literal {{
  Expressions: a.b.0.c paths, 'text' "text" 12 1.5 true false null, ! && || ( ),
  == != < > <= >=, and filters:  expr | upper | default('n/a').

  Data is a TGlassValue tree: scalars (Variant), lists, maps and objects (published
  properties are readable). See docs/glassbead.md. *)

interface

uses
  SysUtils, Classes, Contnrs, SyncObjs, Variants, TypInfo, CastaliaStrings;

type
  { Raised for a template that does not parse. Message reads
    'name (line N): what is wrong'. }
  EGlassError = class(Exception)
  private
    FTemplateName: string;
    FLine: Integer;
  public
    constructor CreateAt(const ATemplateName: string; ALine: Integer; const AMessage: string);
    property TemplateName: string read FTemplateName;
    property Line: Integer read FLine;
  end;

  TGlassKind = (gkNull, gkScalar, gkList, gkMap, gkObject);

  { One value of the data a template renders. Maps and lists own what you Put/Add
    into them; objects are only referenced (you keep owning them). }
  TGlassValue = class
  private
    FKind: TGlassKind;
    FScalar: Variant;
    FObject: TObject;
    FItems: TObjectList;     { list items, or map values }
    FKeys: TStringList;      { map keys, parallel to FItems; names ignore case }
    function GetCount: Integer;
  public
    constructor Create(AKind: TGlassKind = gkNull);
    constructor CreateScalar(const AValue: Variant);
    constructor CreateObject(AObject: TObject);
    destructor Destroy; override;

    property Kind: TGlassKind read FKind;
    property Scalar: Variant read FScalar;
    property AsObject: TObject read FObject;
    { items in a list, or members in a map }
    property Count: Integer read GetCount;
    function Item(AIndex: Integer): TGlassValue;
    { a map member, or nil }
    function Find(const AName: TCString): TGlassValue;
    { false for null, false, 0, '' and empty lists/maps }
    function Truthy: Boolean;
    (* what an echo prints: null and lists print nothing, true prints 1, false nothing *)
    function AsText: TCString;
    function TryNumber(out N: Double): Boolean;

    { Building. Put/Add take ownership of AValue and return it. Put on a name that
      exists replaces the old value. }
    function Put(const AName: TCString; AValue: TGlassValue): TGlassValue;
    function Add(AValue: TGlassValue): TGlassValue;
    procedure SetStr(const AName, AValue: TCString);
    procedure SetInt(const AName: TCString; AValue: Integer);
    procedure SetBool(const AName: TCString; AValue: Boolean);
    procedure SetFloat(const AName: TCString; AValue: Double);
    procedure SetObject(const AName: TCString; AObject: TObject);
    function NewMap(const AName: TCString): TGlassValue;
    function NewList(const AName: TCString): TGlassValue;
    procedure AddStr(const AValue: TCString);
    procedure AddInt(AValue: Integer);
    procedure AddObject(AObject: TObject);
    function AddMap: TGlassValue;
  end;

  TGlassEngine = class;

  { A parsed template. Create parses (raises EGlassError); Render is thread-safe. }
  TGlassTemplate = class
  private
    FRoot: TObject;
    FName: string;
    FExtends: TCString;       { view named by @extends, or '' }
    FExtendsLine: Integer;
  public
    { AName appears in error messages: a file name, or any label. }
    constructor Create(const ASource: TCString; const AName: string = 'template');
    destructor Destroy; override;
    { AName '' = the file's name. }
    class function FromFile(const AFileName: string; const AName: string = ''): TGlassTemplate;
    { AData is a map (or nil for no data). Not freed. @extends and @include need
      AEngine (a template rendered without one raises EGlassError for them). }
    function Render(AData: TGlassValue; AEngine: TGlassEngine = nil): TCString;
    property Name: string read FName;
  end;

  { Finds views by name in a folder: 'layouts.main' is <root>ayoutsmain.html.
    Parsed templates are cached; with AutoReload (the default) a changed file is parsed
    again on its next use. Thread-safe. Replaced templates are kept until the engine is
    freed (another thread may still be rendering one), so a development server that
    reloads often grows a little; set AutoReload to False in production. }
  TGlassEngine = class
  private
    FRoot: string;
    FExtension: string;
    FAutoReload: Boolean;
    FLock: TCriticalSection;
    FCache: TStringList;       { view name -> entry }
    FOld: TObjectList;         { replaced templates }
    function PathOf(const AName: TCString; out ARelative: string): string;
  public
    constructor Create(const ARoot: string; const AExtension: string = '.html');
    destructor Destroy; override;
    { nil when there is no such view (or the name is not valid); EGlassError when the
      file does not parse. }
    function Find(const AName: TCString): TGlassTemplate;
    { Like Find but raises EGlassError when the view is missing. }
    function Template(const AName: TCString): TGlassTemplate;
    function Render(const AName: TCString; AData: TGlassValue): TCString;
    procedure Flush;
    property AutoReload: Boolean read FAutoReload write FAutoReload;
  end;

{ One-shot: parse and render. }
function GlassRender(const ASource: TCString; AData: TGlassValue): TCString;

{ & < > " ' become entities. Works on UTF-8 bytes, so multi-byte text is untouched. }
function GlassEscape(const S: TCString): TCString;

implementation

uses
  Windows;

var
  GlassNull, GlassTrue, GlassFalse: TGlassValue;   { immutable, shared by all threads }
  GlassFS: TFormatSettings;                         { '.' decimal separator }

{ ---- small helpers ---- }

function IsIdStart(C: TCChar): Boolean;
begin
  Result := ((C >= 'a') and (C <= 'z')) or ((C >= 'A') and (C <= 'Z')) or (C = '_');
end;

function IsDigit(C: TCChar): Boolean;
begin
  Result := (C >= '0') and (C <= '9');
end;

function IsIdChar(C: TCChar): Boolean;
begin
  Result := IsIdStart(C) or IsDigit(C);
end;

function ParseNumber(const S: string; out N: Double): Boolean;
var
  I, Code: Integer;
  T: string;
begin
  T := Trim(S);
  Result := T <> '';
  if not Result then Exit;
  for I := 1 to Length(T) do
    if not (T[I] in ['0'..'9', '+', '-', '.', 'e', 'E']) then
    begin
      Result := False;
      Exit;
    end;
  Val(T, N, Code);              { locale independent: always '.' }
  Result := Code = 0;
end;

function GlassEscape(const S: TCString): TCString;
var
  I, J, Extra: Integer;
  C: TCChar;
  Rep: string;
begin
  Extra := 0;
  for I := 1 to Length(S) do
    case S[I] of
      '&': Inc(Extra, 4);
      '<', '>': Inc(Extra, 3);
      '"': Inc(Extra, 5);
      '''': Inc(Extra, 4);
    end;
  if Extra = 0 then
  begin
    Result := S;
    Exit;
  end;
  SetLength(Result, Length(S) + Extra);
  J := 1;
  for I := 1 to Length(S) do
  begin
    C := S[I];
    case C of
      '&': Rep := '&amp;';
      '<': Rep := '&lt;';
      '>': Rep := '&gt;';
      '"': Rep := '&quot;';
      '''': Rep := '&#39;';
    else
      Rep := '';
    end;
    if Rep = '' then
    begin
      Result[J] := C;
      Inc(J);
    end
    else
    begin
      Move(Rep[1], Result[J], Length(Rep) * SizeOf(TCChar));
      Inc(J, Length(Rep));
    end;
  end;
end;

{ number of characters in UTF-8 text }
function Utf8Length(const S: TCString): Integer;
var
  I: Integer;
begin
{$IFDEF CASTALIA_MODERN}
  Result := Length(S);
{$ELSE}
  Result := 0;
  for I := 1 to Length(S) do
    if (Ord(S[I]) and $C0) <> $80 then Inc(Result);
{$ENDIF}
end;

function AsciiUpper(const S: TCString): TCString;
var
  I: Integer;
begin
  Result := S;
  for I := 1 to Length(Result) do
    if (Result[I] >= 'a') and (Result[I] <= 'z') then
      Result[I] := TCChar(Ord(Result[I]) - 32);
end;

function AsciiLower(const S: TCString): TCString;
var
  I: Integer;
begin
  Result := S;
  for I := 1 to Length(Result) do
    if (Result[I] >= 'A') and (Result[I] <= 'Z') then
      Result[I] := TCChar(Ord(Result[I]) + 32);
end;

{ ---- EGlassError ---- }

constructor EGlassError.CreateAt(const ATemplateName: string; ALine: Integer;
  const AMessage: string);
begin
  inherited Create(ATemplateName + ' (line ' + IntToStr(ALine) + '): ' + AMessage);
  FTemplateName := ATemplateName;
  FLine := ALine;
end;

{ ---- TGlassValue ---- }

constructor TGlassValue.Create(AKind: TGlassKind);
begin
  inherited Create;
  FKind := AKind;
  FScalar := Null;
  if AKind in [gkList, gkMap] then FItems := TObjectList.Create(True);
  if AKind = gkMap then FKeys := TStringList.Create;
end;

constructor TGlassValue.CreateScalar(const AValue: Variant);
begin
  inherited Create;
  if VarIsNull(AValue) or VarIsEmpty(AValue) then
  begin
    FKind := gkNull;
    FScalar := Null;
  end
  else
  begin
    FKind := gkScalar;
    FScalar := AValue;
  end;
end;

constructor TGlassValue.CreateObject(AObject: TObject);
begin
  inherited Create;
  if AObject = nil then
    FKind := gkNull
  else
  begin
    FKind := gkObject;
    FObject := AObject;
  end;
  FScalar := Null;
end;

destructor TGlassValue.Destroy;
begin
  FItems.Free;
  FKeys.Free;
  inherited Destroy;
end;

function TGlassValue.GetCount: Integer;
begin
  if FItems <> nil then Result := FItems.Count else Result := 0;
end;

function TGlassValue.Item(AIndex: Integer): TGlassValue;
begin
  Result := TGlassValue(FItems[AIndex]);
end;

function TGlassValue.Find(const AName: TCString): TGlassValue;
var
  I: Integer;
begin
  Result := nil;
  if FKind <> gkMap then Exit;
  I := FKeys.IndexOf(AName);
  if I >= 0 then Result := TGlassValue(FItems[I]);
end;

function TGlassValue.Truthy: Boolean;
var
  N: Double;
begin
  case FKind of
    gkNull: Result := False;
    gkList, gkMap: Result := FItems.Count > 0;
    gkObject: Result := True;
  else
    if VarType(FScalar) = varBoolean then
      Result := FScalar
    else if VarIsStr(FScalar) then
      Result := VarToStr(FScalar) <> ''
    else if TryNumber(N) then
      Result := N <> 0
    else
      Result := True;
  end;
end;

function TGlassValue.TryNumber(out N: Double): Boolean;
begin
  Result := False;
  if FKind <> gkScalar then Exit;
  if VarType(FScalar) = varBoolean then Exit;
  if VarIsNumeric(FScalar) then
  begin
    N := FScalar;
    Result := True;
  end
  else if VarIsStr(FScalar) then
    Result := ParseNumber(VarToStr(FScalar), N);
end;

function TGlassValue.AsText: TCString;
begin
  Result := '';
  if FKind <> gkScalar then Exit;
  case VarType(FScalar) and varTypeMask of
    varBoolean: if FScalar then Result := '1';
    varSingle, varDouble, varCurrency:
      Result := FloatToStrF(FScalar, ffGeneral, 15, 0, GlassFS);
  else
    Result := TCString(VarToStr(FScalar));
  end;
end;

function TGlassValue.Put(const AName: TCString; AValue: TGlassValue): TGlassValue;
var
  I: Integer;
begin
  if FKind <> gkMap then
  begin
    AValue.Free;
    raise Exception.Create('TGlassValue.Put needs a map');
  end;
  I := FKeys.IndexOf(AName);
  if I >= 0 then
    FItems[I] := AValue          { frees the old value }
  else
  begin
    FKeys.Add(AName);
    FItems.Add(AValue);
  end;
  Result := AValue;
end;

function TGlassValue.Add(AValue: TGlassValue): TGlassValue;
begin
  if FKind <> gkList then
  begin
    AValue.Free;
    raise Exception.Create('TGlassValue.Add needs a list');
  end;
  FItems.Add(AValue);
  Result := AValue;
end;

procedure TGlassValue.SetStr(const AName, AValue: TCString);
begin
  Put(AName, TGlassValue.CreateScalar(AValue));
end;

procedure TGlassValue.SetInt(const AName: TCString; AValue: Integer);
begin
  Put(AName, TGlassValue.CreateScalar(AValue));
end;

procedure TGlassValue.SetBool(const AName: TCString; AValue: Boolean);
begin
  Put(AName, TGlassValue.CreateScalar(AValue));
end;

procedure TGlassValue.SetFloat(const AName: TCString; AValue: Double);
begin
  Put(AName, TGlassValue.CreateScalar(AValue));
end;

procedure TGlassValue.SetObject(const AName: TCString; AObject: TObject);
begin
  Put(AName, TGlassValue.CreateObject(AObject));
end;

function TGlassValue.NewMap(const AName: TCString): TGlassValue;
begin
  Result := Put(AName, TGlassValue.Create(gkMap));
end;

function TGlassValue.NewList(const AName: TCString): TGlassValue;
begin
  Result := Put(AName, TGlassValue.Create(gkList));
end;

procedure TGlassValue.AddStr(const AValue: TCString);
begin
  Add(TGlassValue.CreateScalar(AValue));
end;

procedure TGlassValue.AddInt(AValue: Integer);
begin
  Add(TGlassValue.CreateScalar(AValue));
end;

procedure TGlassValue.AddObject(AObject: TObject);
begin
  Add(TGlassValue.CreateObject(AObject));
end;

function TGlassValue.AddMap: TGlassValue;
begin
  Result := Add(TGlassValue.Create(gkMap));
end;

{ ---- run state (one per Render call) ---- }

type
  { a @foreach level: the loop variable (referenced, not owned) and its loop map }
  TGScope = class
  public
    VarName: TCString;
    Value: TGlassValue;
    Loop: TGlassValue;
    destructor Destroy; override;
  end;

  TGRun = class
  private
    FRoot: TGlassValue;
    FScopes: TObjectList;
    FArena: TObjectList;     { owns every value computed during this render }
    FBuf: TCString;
    FLen: Integer;
    FEngine: TGlassEngine;
    FDepth: Integer;
    FCollecting: Integer;    { >0: only gathering @section blocks, output is dropped }
    FCurName: string;
    FSections: TStringList;  { name -> TGNodeList (not owned) }
  public
    constructor Create(ARoot: TGlassValue);
    destructor Destroy; override;
    function Own(AValue: TGlassValue): TGlassValue;
    function Scalar(const AValue: Variant): TGlassValue;
    function Bool(AValue: Boolean): TGlassValue;
    function Lookup(const AName: TCString): TGlassValue;
    function Member(AValue: TGlassValue; const AName: TCString): TGlassValue;
    function IterCount(AValue: TGlassValue): Integer;
    function IterItem(AValue: TGlassValue; AIndex: Integer): TGlassValue;
    procedure Write(const S: TCString);
    function Output: TCString;
    function FindSection(const AName: TCString): TObject;
    procedure DefineSection(const AName: TCString; ABody: TObject);
    function LoadView(const AName: TCString; ALine: Integer): TGlassTemplate;
    property Scopes: TObjectList read FScopes;
  end;

destructor TGScope.Destroy;
begin
  Loop.Free;
  inherited Destroy;
end;

constructor TGRun.Create(ARoot: TGlassValue);
begin
  inherited Create;
  FRoot := ARoot;
  FScopes := TObjectList.Create(True);
  FArena := TObjectList.Create(True);
  FSections := TStringList.Create;
  FCurName := 'template';
end;

destructor TGRun.Destroy;
begin
  FSections.Free;
  FScopes.Free;
  FArena.Free;
  inherited Destroy;
end;

function TGRun.Own(AValue: TGlassValue): TGlassValue;
begin
  FArena.Add(AValue);
  Result := AValue;
end;

function TGRun.Scalar(const AValue: Variant): TGlassValue;
begin
  Result := Own(TGlassValue.CreateScalar(AValue));
end;

function TGRun.Bool(AValue: Boolean): TGlassValue;
begin
  if AValue then Result := GlassTrue else Result := GlassFalse;
end;

function TGRun.Lookup(const AName: TCString): TGlassValue;
var
  I: Integer;
  S: TGScope;
begin
  for I := FScopes.Count - 1 downto 0 do
  begin
    S := TGScope(FScopes[I]);
    if SameText(AName, S.VarName) then
    begin
      Result := S.Value;
      Exit;
    end;
    if SameText(AName, 'loop') then
    begin
      Result := S.Loop;
      Exit;
    end;
  end;
  Result := nil;
  if FRoot <> nil then Result := FRoot.Find(AName);
  if Result = nil then Result := GlassNull;
end;

function TGRun.Member(AValue: TGlassValue; const AName: TCString): TGlassValue;
var
  PI: PPropInfo;
  N: Integer;
  O: TObject;
begin
  Result := nil;
  case AValue.Kind of
    gkMap: Result := AValue.Find(AName);
    gkList:
      begin
        N := StrToIntDef(AName, -1);
        if (N >= 0) and (N < AValue.Count) then Result := AValue.Item(N);
      end;
    gkObject:
      begin
        PI := GetPropInfo(AValue.AsObject, AName);
        if PI <> nil then
          case PI.PropType^.Kind of
            tkClass:
              begin
                O := GetObjectProp(AValue.AsObject, PI);
                Result := Own(TGlassValue.CreateObject(O));
              end;
            tkEnumeration:
              if PI.PropType^ = TypeInfo(Boolean) then
                Result := Scalar(GetOrdProp(AValue.AsObject, PI) <> 0)
              else
                Result := Scalar(GetEnumProp(AValue.AsObject, PI));
            tkInteger, tkChar, tkWChar, tkFloat, tkInt64, tkString, tkLString,
            tkWString, tkVariant{$IFDEF CASTALIA_MODERN}, tkUString{$ENDIF}:
              Result := Scalar(GetPropValue(AValue.AsObject, AName, False));
          end;
      end;
  end;
  if Result = nil then Result := GlassNull;
end;

function TGRun.IterCount(AValue: TGlassValue): Integer;
begin
  Result := 0;
  case AValue.Kind of
    gkList, gkMap: Result := AValue.Count;
    gkObject:
      if AValue.AsObject is TStrings then Result := TStrings(AValue.AsObject).Count
      else if AValue.AsObject is TObjectList then Result := TObjectList(AValue.AsObject).Count;
  end;
end;

function TGRun.IterItem(AValue: TGlassValue; AIndex: Integer): TGlassValue;
begin
  case AValue.Kind of
    gkList, gkMap: Result := AValue.Item(AIndex);
    gkObject:
      if AValue.AsObject is TStrings then
        Result := Scalar(TStrings(AValue.AsObject)[AIndex])
      else
        Result := Own(TGlassValue.CreateObject(TObjectList(AValue.AsObject)[AIndex]));
  else
    Result := GlassNull;
  end;
end;

procedure TGRun.Write(const S: TCString);
var
  Need, NewSize: Integer;
begin
  if (S = '') or (FCollecting > 0) then Exit;
  Need := FLen + Length(S);
  if Need > Length(FBuf) then
  begin
    NewSize := Length(FBuf) * 2;
    if NewSize < Need then NewSize := Need;
    if NewSize < 256 then NewSize := 256;
    SetLength(FBuf, NewSize);
  end;
  Move(S[1], FBuf[FLen + 1], Length(S) * SizeOf(TCChar));
  FLen := Need;
end;

function TGRun.Output: TCString;
begin
  Result := Copy(FBuf, 1, FLen);
end;

function TGRun.FindSection(const AName: TCString): TObject;
var
  I: Integer;
begin
  I := FSections.IndexOf(AName);
  if I >= 0 then Result := FSections.Objects[I] else Result := nil;
end;

procedure TGRun.DefineSection(const AName: TCString; ABody: TObject);
begin
  if FSections.IndexOf(AName) < 0 then      { the child defined it first: it wins }
    FSections.AddObject(AName, ABody);
end;

function TGRun.LoadView(const AName: TCString; ALine: Integer): TGlassTemplate;
begin
  if FEngine = nil then
    raise EGlassError.CreateAt(FCurName, ALine,
      '@extends and @include need a TGlassEngine: render through TGlassEngine.Render');
  Result := FEngine.Find(AName);
  if Result = nil then
    raise EGlassError.CreateAt(FCurName, ALine, 'View "' + AName + '" not found');
end;

{ ---- expressions ---- }

type
  TGExpr = class
  public
    function Eval(R: TGRun): TGlassValue; virtual; abstract;
  end;

  TGLiteral = class(TGExpr)
  private
    FValue: TGlassValue;
  public
    constructor Create(AValue: TGlassValue);
    destructor Destroy; override;
    function Eval(R: TGRun): TGlassValue; override;
  end;

  TGPath = class(TGExpr)
  private
    FParts: TStringList;
  public
    constructor Create(AParts: TStringList);       { takes ownership }
    destructor Destroy; override;
    function Eval(R: TGRun): TGlassValue; override;
  end;

  TGNot = class(TGExpr)
  private
    FOperand: TGExpr;
  public
    constructor Create(AOperand: TGExpr);
    destructor Destroy; override;
    function Eval(R: TGRun): TGlassValue; override;
  end;

  TGBinary = class(TGExpr)
  private
    FOp: string;
    FLeft, FRight: TGExpr;
    function Compare(R: TGRun; A, B: TGlassValue): Boolean;
  public
    constructor Create(const AOp: string; ALeft, ARight: TGExpr);
    destructor Destroy; override;
    function Eval(R: TGRun): TGlassValue; override;
  end;

  TGFilter = class(TGExpr)
  private
    FInput: TGExpr;
    FName: string;
    FArgs: TObjectList;
  public
    constructor Create(AInput: TGExpr; const AName: string; AArgs: TObjectList);
    destructor Destroy; override;
    function Eval(R: TGRun): TGlassValue; override;
  end;

const
  FilterNames = ',upper,lower,trim,length,default,';

constructor TGLiteral.Create(AValue: TGlassValue);
begin
  inherited Create;
  FValue := AValue;
end;

destructor TGLiteral.Destroy;
begin
  FValue.Free;
  inherited Destroy;
end;

function TGLiteral.Eval(R: TGRun): TGlassValue;
begin
  Result := FValue;
end;

constructor TGPath.Create(AParts: TStringList);
begin
  inherited Create;
  FParts := AParts;
end;

destructor TGPath.Destroy;
begin
  FParts.Free;
  inherited Destroy;
end;

function TGPath.Eval(R: TGRun): TGlassValue;
var
  I: Integer;
begin
  Result := R.Lookup(FParts[0]);
  for I := 1 to FParts.Count - 1 do
    Result := R.Member(Result, FParts[I]);
end;

constructor TGNot.Create(AOperand: TGExpr);
begin
  inherited Create;
  FOperand := AOperand;
end;

destructor TGNot.Destroy;
begin
  FOperand.Free;
  inherited Destroy;
end;

function TGNot.Eval(R: TGRun): TGlassValue;
begin
  Result := R.Bool(not FOperand.Eval(R).Truthy);
end;

constructor TGBinary.Create(const AOp: string; ALeft, ARight: TGExpr);
begin
  inherited Create;
  FOp := AOp;
  FLeft := ALeft;
  FRight := ARight;
end;

destructor TGBinary.Destroy;
begin
  FLeft.Free;
  FRight.Free;
  inherited Destroy;
end;

function TGBinary.Compare(R: TGRun; A, B: TGlassValue): Boolean;
var
  NA, NB: Double;
  Cmp: Integer;
  Equality: Boolean;
begin
  Equality := (FOp = '==') or (FOp = '!=');
  if Equality and (((A.Kind = gkScalar) and (VarType(A.Scalar) = varBoolean)) or
                   ((B.Kind = gkScalar) and (VarType(B.Scalar) = varBoolean))) then
  begin
    Result := (A.Truthy = B.Truthy) = (FOp = '==');
    Exit;
  end;
  { numbers compare as numbers only when one side really is a number }
  if A.TryNumber(NA) and B.TryNumber(NB) and
     (VarIsNumeric(A.Scalar) or VarIsNumeric(B.Scalar)) then
  begin
    if NA < NB then Cmp := -1 else if NA > NB then Cmp := 1 else Cmp := 0;
  end
  else
    Cmp := CompareStr(A.AsText, B.AsText);
  if FOp = '==' then Result := Cmp = 0
  else if FOp = '!=' then Result := Cmp <> 0
  else if FOp = '<' then Result := Cmp < 0
  else if FOp = '>' then Result := Cmp > 0
  else if FOp = '<=' then Result := Cmp <= 0
  else Result := Cmp >= 0;
end;

function TGBinary.Eval(R: TGRun): TGlassValue;
begin
  if FOp = '&&' then
    Result := R.Bool(FLeft.Eval(R).Truthy and FRight.Eval(R).Truthy)
  else if FOp = '||' then
    Result := R.Bool(FLeft.Eval(R).Truthy or FRight.Eval(R).Truthy)
  else
    Result := R.Bool(Compare(R, FLeft.Eval(R), FRight.Eval(R)));
end;

constructor TGFilter.Create(AInput: TGExpr; const AName: string; AArgs: TObjectList);
begin
  inherited Create;
  FInput := AInput;
  FName := LowerCase(AName);
  FArgs := AArgs;
end;

destructor TGFilter.Destroy;
begin
  FInput.Free;
  FArgs.Free;
  inherited Destroy;
end;

function TGFilter.Eval(R: TGRun): TGlassValue;
var
  V: TGlassValue;
begin
  V := FInput.Eval(R);
  if FName = 'upper' then
    Result := R.Scalar(AsciiUpper(V.AsText))
  else if FName = 'lower' then
    Result := R.Scalar(AsciiLower(V.AsText))
  else if FName = 'trim' then
    Result := R.Scalar(Trim(V.AsText))
  else if FName = 'length' then
  begin
    if V.Kind in [gkList, gkMap, gkObject] then
      Result := R.Scalar(R.IterCount(V))
    else
      Result := R.Scalar(Utf8Length(V.AsText));
  end
  else if FName = 'default' then
  begin
    if V.Truthy then Result := V
    else Result := TGExpr(FArgs[0]).Eval(R);
  end
  else
    Result := GlassNull;
end;

{ ---- nodes ---- }

procedure RenderTemplate(R: TGRun; T: TGlassTemplate); forward;

type
  TGNode = class
  public
    Line: Integer;
    procedure Render(R: TGRun); virtual; abstract;
  end;

  TGNodeList = class(TObjectList)
  public
    constructor Create;
    procedure RenderAll(R: TGRun);
  end;

  TGText = class(TGNode)
  private
    FText: TCString;
  public
    constructor Create(const AText: TCString);
    procedure Render(R: TGRun); override;
  end;

  TGEcho = class(TGNode)
  private
    FExpr: TGExpr;
    FRaw: Boolean;
  public
    constructor Create(AExpr: TGExpr; ARaw: Boolean);
    destructor Destroy; override;
    procedure Render(R: TGRun); override;
  end;

  TGIf = class(TGNode)
  private
    FConds: TObjectList;      { of TGExpr }
    FBodies: TObjectList;     { of TGNodeList, one per condition }
    FElse: TGNodeList;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Render(R: TGRun); override;
  end;

  TGInclude = class(TGNode)
  private
    FView: TCString;
  public
    constructor Create(const AView: TCString);
    procedure Render(R: TGRun); override;
  end;

  TGYield = class(TGNode)
  private
    FSection: TCString;
    FDefault: TGExpr;
  public
    constructor Create(const ASection: TCString; ADefault: TGExpr);
    destructor Destroy; override;
    procedure Render(R: TGRun); override;
  end;

  { A named block. In a template that extends another it is only collected; anywhere
    else it prints the child's version when there is one, else its own body. }
  TGSection = class(TGNode)
  private
    FSection: TCString;
    FBody: TGNodeList;
  public
    constructor Create(const ASection: TCString; ABody: TGNodeList);
    destructor Destroy; override;
    procedure Render(R: TGRun); override;
  end;

  TGForeach = class(TGNode)
  private
    FList: TGExpr;
    FVarName: TCString;
    FBody: TGNodeList;
    FEmpty: TGNodeList;
  public
    destructor Destroy; override;
    procedure Render(R: TGRun); override;
  end;

constructor TGNodeList.Create;
begin
  inherited Create(True);
end;

procedure TGNodeList.RenderAll(R: TGRun);
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    TGNode(Items[I]).Render(R);
end;

constructor TGText.Create(const AText: TCString);
begin
  inherited Create;
  FText := AText;
end;

procedure TGText.Render(R: TGRun);
begin
  R.Write(FText);
end;

constructor TGEcho.Create(AExpr: TGExpr; ARaw: Boolean);
begin
  inherited Create;
  FExpr := AExpr;
  FRaw := ARaw;
end;

destructor TGEcho.Destroy;
begin
  FExpr.Free;
  inherited Destroy;
end;

procedure TGEcho.Render(R: TGRun);
var
  S: TCString;
begin
  S := FExpr.Eval(R).AsText;
  if not FRaw then S := GlassEscape(S);
  R.Write(S);
end;

constructor TGIf.Create;
begin
  inherited Create;
  FConds := TObjectList.Create(True);
  FBodies := TObjectList.Create(True);
end;

destructor TGIf.Destroy;
begin
  FConds.Free;
  FBodies.Free;
  FElse.Free;
  inherited Destroy;
end;

procedure TGIf.Render(R: TGRun);
var
  I: Integer;
begin
  for I := 0 to FConds.Count - 1 do
    if TGExpr(FConds[I]).Eval(R).Truthy then
    begin
      TGNodeList(FBodies[I]).RenderAll(R);
      Exit;
    end;
  if FElse <> nil then FElse.RenderAll(R);
end;

destructor TGForeach.Destroy;
begin
  FList.Free;
  FBody.Free;
  FEmpty.Free;
  inherited Destroy;
end;

constructor TGInclude.Create(const AView: TCString);
begin
  inherited Create;
  FView := AView;
end;

procedure TGInclude.Render(R: TGRun);
begin
  RenderTemplate(R, R.LoadView(FView, Line));
end;

constructor TGYield.Create(const ASection: TCString; ADefault: TGExpr);
begin
  inherited Create;
  FSection := ASection;
  FDefault := ADefault;
end;

destructor TGYield.Destroy;
begin
  FDefault.Free;
  inherited Destroy;
end;

procedure TGYield.Render(R: TGRun);
var
  Body: TObject;
begin
  Body := R.FindSection(FSection);
  if Body <> nil then
    TGNodeList(Body).RenderAll(R)
  else if FDefault <> nil then
    R.Write(GlassEscape(FDefault.Eval(R).AsText));
end;

constructor TGSection.Create(const ASection: TCString; ABody: TGNodeList);
begin
  inherited Create;
  FSection := ASection;
  FBody := ABody;
end;

destructor TGSection.Destroy;
begin
  FBody.Free;
  inherited Destroy;
end;

procedure TGSection.Render(R: TGRun);
var
  Mine: TObject;
begin
  if R.FCollecting > 0 then
    R.DefineSection(FSection, FBody)
  else
  begin
    Mine := R.FindSection(FSection);
    if Mine <> nil then TGNodeList(Mine).RenderAll(R) else FBody.RenderAll(R);
  end;
end;

procedure TGForeach.Render(R: TGRun);
var
  V: TGlassValue;
  N, I: Integer;
  Scope: TGScope;
begin
  V := FList.Eval(R);
  N := R.IterCount(V);
  if N = 0 then
  begin
    if FEmpty <> nil then FEmpty.RenderAll(R);
    Exit;
  end;
  Scope := TGScope.Create;
  Scope.VarName := FVarName;
  Scope.Loop := TGlassValue.Create(gkMap);
  R.Scopes.Add(Scope);              { the run frees it, also if rendering raises }
  try
    for I := 0 to N - 1 do
    begin
      Scope.Value := R.IterItem(V, I);
      Scope.Loop.SetInt('index', I + 1);
      Scope.Loop.SetInt('index0', I);
      Scope.Loop.SetInt('count', N);
      Scope.Loop.SetBool('first', I = 0);
      Scope.Loop.SetBool('last', I = N - 1);
      FBody.RenderAll(R);
    end;
  finally
    R.Scopes.Delete(R.Scopes.Count - 1);
  end;
end;

{ ---- parser ---- }

type
  TGParser = class
  private
    FSrc: TCString;
    FName: string;
    FPos: Integer;
    FLen: Integer;
    FLineAt: Integer;         { cache: line number of position FLineAtPos }
    FLineAtPos: Integer;
    FNesting: Integer;        { blocks open around the current position }
    FDirEnd: Integer;         { position right after the last directive read }
    FExtends: TCString;
    FExtendsLine: Integer;
    function StaticName(const ADirective: string; const AText: TCString;
      ALine: Integer): TCString;
    procedure SplitArgs(const AText: TCString; out AFirst, ARest: TCString);
    function ParseSection(ALine: Integer; const AArgs: TCString): TGNode;
    function LineAt(APos: Integer): Integer;
    procedure Fail(ALine: Integer; const AMsg: string);
    function ParseExpr(const AText: TCString; ALine: Integer): TGExpr;
    function ReadArgs(const ADirective: string; ADirLine: Integer): TCString;
    function ParseNodes(const AStops: string; out AHit, AHitArgs: string;
      out AHitLine: Integer; const AOpen: string; AOpenLine: Integer): TGNodeList;
    function ParseIf(ALine: Integer; const AArgs: TCString): TGNode;
    function ParseForeach(ALine: Integer; const AArgs: TCString): TGNode;
  public
    constructor Create(const ASrc: TCString; const AName: string);
    function Parse: TGNodeList;
    property Extends: TCString read FExtends;
    property ExtendsLine: Integer read FExtendsLine;
  end;

  { one expression, recursive descent }
  TGExprParser = class
  private
    FOwner: TGParser;
    FS: TCString;
    FP: Integer;
    FLine: Integer;
    procedure Fail(const AMsg: string);
    procedure SkipWs;
    function Looking(const AText: string): Boolean;
    function ParseFilters: TGExpr;
    function ParseOr: TGExpr;
    function ParseAnd: TGExpr;
    function ParseCompare: TGExpr;
    function ParseUnary: TGExpr;
    function ParsePrimary: TGExpr;
    function ParseString: TGExpr;
    function ParseNumberLiteral: TGExpr;
    function ParseIdent: string;
  public
    constructor Create(AOwner: TGParser; const AText: TCString; ALine: Integer);
    function ParseAll: TGExpr;
  end;

constructor TGExprParser.Create(AOwner: TGParser; const AText: TCString; ALine: Integer);
begin
  inherited Create;
  FOwner := AOwner;
  FS := AText;
  FP := 1;
  FLine := ALine;
end;

procedure TGExprParser.Fail(const AMsg: string);
begin
  FOwner.Fail(FLine, AMsg);
end;

procedure TGExprParser.SkipWs;
begin
  while (FP <= Length(FS)) and (FS[FP] <= ' ') do Inc(FP);
end;

function TGExprParser.Looking(const AText: string): Boolean;
begin
  Result := Copy(FS, FP, Length(AText)) = AText;
end;

function TGExprParser.ParseAll: TGExpr;
begin
  SkipWs;
  if FP > Length(FS) then Fail('Empty expression');
  Result := ParseFilters;
  try
    SkipWs;
    if FP <= Length(FS) then Fail('Unexpected "' + FS[FP] + '" in expression');
  except
    Result.Free;
    raise;
  end;
end;

function TGExprParser.ParseIdent: string;
var
  Start: Integer;
begin
  Start := FP;
  while (FP <= Length(FS)) and IsIdChar(FS[FP]) do Inc(FP);
  Result := Copy(FS, Start, FP - Start);
end;

function TGExprParser.ParseFilters: TGExpr;
var
  Name: string;
  Args: TObjectList;
  Need: Integer;
begin
  Result := ParseOr;
  try
    while True do
    begin
      SkipWs;
      if not ((FP <= Length(FS)) and (FS[FP] = '|') and not Looking('||')) then Break;
      Inc(FP);
      SkipWs;
      if (FP > Length(FS)) or not IsIdStart(FS[FP]) then Fail('A filter name must follow "|"');
      Name := LowerCase(ParseIdent);
      if Pos(',' + Name + ',', FilterNames) = 0 then Fail('Unknown filter "' + Name + '"');
      Args := TObjectList.Create(True);
      try
        SkipWs;
        if (FP <= Length(FS)) and (FS[FP] = '(') then
        begin
          Inc(FP);
          SkipWs;
          if (FP <= Length(FS)) and (FS[FP] <> ')') then
            while True do
            begin
              Args.Add(ParseOr);
              SkipWs;
              if (FP <= Length(FS)) and (FS[FP] = ',') then Inc(FP) else Break;
            end;
          SkipWs;
          if (FP > Length(FS)) or (FS[FP] <> ')') then Fail('Missing ")" after filter arguments');
          Inc(FP);
        end;
        if Name = 'default' then Need := 1 else Need := 0;
        if Args.Count <> Need then
          Fail('Filter "' + Name + '" takes ' + IntToStr(Need) + ' argument(s)');
      except
        Args.Free;
        raise;
      end;
      Result := TGFilter.Create(Result, Name, Args);
    end;
  except
    Result.Free;
    raise;
  end;
end;

function TGExprParser.ParseOr: TGExpr;
var
  Right: TGExpr;
begin
  Result := ParseAnd;
  try
    while True do
    begin
      SkipWs;
      if not Looking('||') then Break;
      Inc(FP, 2);
      Right := ParseAnd;
      Result := TGBinary.Create('||', Result, Right);
    end;
  except
    Result.Free;
    raise;
  end;
end;

function TGExprParser.ParseAnd: TGExpr;
var
  Right: TGExpr;
begin
  Result := ParseCompare;
  try
    while True do
    begin
      SkipWs;
      if not Looking('&&') then Break;
      Inc(FP, 2);
      Right := ParseCompare;
      Result := TGBinary.Create('&&', Result, Right);
    end;
  except
    Result.Free;
    raise;
  end;
end;

function TGExprParser.ParseCompare: TGExpr;
var
  Op: string;
  Right: TGExpr;
begin
  Result := ParseUnary;
  try
    SkipWs;
    Op := '';
    if Looking('==') or Looking('!=') or Looking('<=') or Looking('>=') then
      Op := Copy(FS, FP, 2)
    else if Looking('<') or Looking('>') then
      Op := Copy(FS, FP, 1)
    else if Looking('=') then
      Fail('Use "==" to compare');
    if Op <> '' then
    begin
      Inc(FP, Length(Op));
      Right := ParseUnary;
      Result := TGBinary.Create(Op, Result, Right);
    end;
  except
    Result.Free;
    raise;
  end;
end;

function TGExprParser.ParseUnary: TGExpr;
begin
  SkipWs;
  if Looking('!') and not Looking('!=') then
  begin
    Inc(FP);
    Result := TGNot.Create(ParseUnary);
  end
  else
    Result := ParsePrimary;
end;

function TGExprParser.ParseString: TGExpr;
var
  Quote: TCChar;
  Text: TCString;
begin
  Quote := FS[FP];
  Inc(FP);
  Text := '';
  while True do
  begin
    if FP > Length(FS) then Fail('Unterminated string');
    if FS[FP] = Quote then Break;
    if (FS[FP] = '\') and (FP < Length(FS)) then Inc(FP);   { \' \" \\ }
    Text := Text + FS[FP];
    Inc(FP);
  end;
  Inc(FP);
  Result := TGLiteral.Create(TGlassValue.CreateScalar(Text));
end;

function TGExprParser.ParseNumberLiteral: TGExpr;
var
  Start, Code: Integer;
  Text: string;
  D: Double;
  I: Integer;
begin
  Start := FP;
  if FS[FP] = '-' then Inc(FP);
  while (FP <= Length(FS)) and (IsDigit(FS[FP]) or (FS[FP] = '.')) do Inc(FP);
  Text := Copy(FS, Start, FP - Start);
  if Pos('.', Text) > 0 then
  begin
    Val(Text, D, Code);
    if Code <> 0 then Fail('Bad number "' + Text + '"');
    Result := TGLiteral.Create(TGlassValue.CreateScalar(D));
  end
  else
  begin
    Val(Text, I, Code);
    if Code <> 0 then Fail('Bad number "' + Text + '"');
    Result := TGLiteral.Create(TGlassValue.CreateScalar(I));
  end;
end;

function TGExprParser.ParsePrimary: TGExpr;
var
  Word: string;
  Parts: TStringList;
begin
  SkipWs;
  if FP > Length(FS) then Fail('The expression ends too early');
  if FS[FP] = '(' then
  begin
    Inc(FP);
    Result := ParseFilters;
    SkipWs;
    if (FP > Length(FS)) or (FS[FP] <> ')') then
    begin
      Result.Free;
      Fail('Missing ")"');
    end;
    Inc(FP);
  end
  else if (FS[FP] = '''') or (FS[FP] = '"') then
    Result := ParseString
  else if IsDigit(FS[FP]) or ((FS[FP] = '-') and (FP < Length(FS)) and IsDigit(FS[FP + 1])) then
    Result := ParseNumberLiteral
  else if IsIdStart(FS[FP]) then
  begin
    Word := ParseIdent;
    if Word = 'true' then
      Result := TGLiteral.Create(TGlassValue.CreateScalar(True))
    else if Word = 'false' then
      Result := TGLiteral.Create(TGlassValue.CreateScalar(False))
    else if Word = 'null' then
      Result := TGLiteral.Create(TGlassValue.Create(gkNull))
    else
    begin
      Parts := TStringList.Create;
      try
        Parts.Add(Word);
        while (FP < Length(FS)) and (FS[FP] = '.') and IsIdChar(FS[FP + 1]) do
        begin
          Inc(FP);
          Parts.Add(ParseIdent);
        end;
      except
        Parts.Free;
        raise;
      end;
      Result := TGPath.Create(Parts);
    end;
  end
  else
    Fail('Unexpected "' + FS[FP] + '" in expression');
end;

constructor TGParser.Create(const ASrc: TCString; const AName: string);
begin
  inherited Create;
  FSrc := ASrc;
  FName := AName;
  FLen := Length(ASrc);
  FPos := 1;
  FLineAt := 1;
  FLineAtPos := 1;
end;

function TGParser.LineAt(APos: Integer): Integer;
var
  I: Integer;
begin
  if APos < FLineAtPos then
  begin
    FLineAtPos := 1;
    FLineAt := 1;
  end;
  for I := FLineAtPos to APos - 1 do
    if FSrc[I] = #10 then Inc(FLineAt);
  FLineAtPos := APos;
  Result := FLineAt;
end;

procedure TGParser.Fail(ALine: Integer; const AMsg: string);
begin
  raise EGlassError.CreateAt(FName, ALine, AMsg);
end;

function TGParser.ParseExpr(const AText: TCString; ALine: Integer): TGExpr;
var
  P: TGExprParser;
begin
  P := TGExprParser.Create(Self, AText, ALine);
  try
    Result := P.ParseAll;
  finally
    P.Free;
  end;
end;

{ After "@name": the text inside "( ... )" (parentheses balanced, quotes respected),
  and FPos moves past ")". '' when there is no "(" (FPos is then left alone). }
function TGParser.ReadArgs(const ADirective: string; ADirLine: Integer): TCString;
var
  P, Depth, Start: Integer;
  Quote: TCChar;
begin
  Result := '';
  P := FPos;
  while (P <= FLen) and ((FSrc[P] = ' ') or (FSrc[P] = #9)) do Inc(P);
  if (P > FLen) or (FSrc[P] <> '(') then Exit;
  Start := P + 1;
  Depth := 1;
  Inc(P);
  while (P <= FLen) and (Depth > 0) do
  begin
    case FSrc[P] of
      '(': Inc(Depth);
      ')': Dec(Depth);
      '''', '"':
        begin
          Quote := FSrc[P];
          Inc(P);
          while (P <= FLen) and (FSrc[P] <> Quote) do
          begin
            if (FSrc[P] = '\') then Inc(P);
            Inc(P);
          end;
        end;
    end;
    Inc(P);
  end;
  if Depth > 0 then Fail(ADirLine, 'Missing ")" after @' + ADirective);
  Result := Copy(FSrc, Start, P - 1 - Start);
  FPos := P;
end;

{ A quoted literal (the view or section name) -> its text. }
function TGParser.StaticName(const ADirective: string; const AText: TCString;
  ALine: Integer): TCString;
var
  E: TGExpr;
begin
  E := ParseExpr(AText, ALine);
  try
    if not ((E is TGLiteral) and (TGLiteral(E).FValue.Kind = gkScalar) and
            VarIsStr(TGLiteral(E).FValue.Scalar)) then
      Fail(ALine, '@' + ADirective + ' needs a quoted name, e.g. @' + ADirective + '(''layouts.main'')');
    Result := TGLiteral(E).FValue.AsText;
    if Result = '' then Fail(ALine, '@' + ADirective + ' needs a name');
  finally
    E.Free;
  end;
end;

{ "a, b" -> a and b, splitting at the first comma outside quotes and parentheses. }
procedure TGParser.SplitArgs(const AText: TCString; out AFirst, ARest: TCString);
var
  I, Depth: Integer;
  Quote: TCChar;
begin
  Depth := 0;
  I := 1;
  while I <= Length(AText) do
  begin
    case AText[I] of
      '(': Inc(Depth);
      ')': Dec(Depth);
      '''', '"':
        begin
          Quote := AText[I];
          Inc(I);
          while (I <= Length(AText)) and (AText[I] <> Quote) do
          begin
            if AText[I] = '\' then Inc(I);
            Inc(I);
          end;
        end;
      ',':
        if Depth = 0 then
        begin
          AFirst := Copy(AText, 1, I - 1);
          ARest := Copy(AText, I + 1, MaxInt);
          Exit;
        end;
    end;
    Inc(I);
  end;
  AFirst := AText;
  ARest := '';
end;

{ A section: name, then a body up to the end marker, or a second argument with no end marker. }
function TGParser.ParseSection(ALine: Integer; const AArgs: TCString): TGNode;
var
  First, Rest: TCString;
  Name: TCString;
  Body: TGNodeList;
  Echo: TGNode;
  Hit, HitArgs: string;
  HitLine: Integer;
begin
  SplitArgs(AArgs, First, Rest);
  Name := StaticName('section', First, ALine);
  if Trim(Rest) <> '' then
  begin
    Body := TGNodeList.Create;
    try
      Echo := TGEcho.Create(ParseExpr(Rest, ALine), False);
      Echo.Line := ALine;
      Body.Add(Echo);
    except
      Body.Free;
      raise;
    end;
  end
  else
  begin
    Inc(FNesting);
    try
      Body := ParseNodes('endsection', Hit, HitArgs, HitLine, 'endsection for the @section', ALine);
    finally
      Dec(FNesting);
    end;
  end;
  Result := TGSection.Create(Name, Body);
  Result.Line := ALine;
end;

function TGParser.Parse: TGNodeList;
var
  Hit, HitArgs: string;
  HitLine: Integer;
begin
  Result := ParseNodes('', Hit, HitArgs, HitLine, '', 0);
end;

function TGParser.ParseNodes(const AStops: string; out AHit, AHitArgs: string;
  out AHitLine: Integer; const AOpen: string; AOpenLine: Integer): TGNodeList;
var
  TextStart, P, E, Line, Q: Integer;
  Ident: string;
  Args: TCString;
  Quote: TCChar;
  Node: TGNode;
  FirstArg, RestArg: TCString;
  DefaultExpr: TGExpr;

  procedure Flush(UpTo: Integer);
  var
    T: TGText;
  begin
    if UpTo > TextStart then
    begin
      T := TGText.Create(Copy(FSrc, TextStart, UpTo - TextStart));
      T.Line := LineAt(TextStart);
      Result.Add(T);
    end;
  end;

  procedure AddLiteral(const AText: TCString; ALine: Integer);
  var
    T: TGText;
  begin
    T := TGText.Create(AText);
    T.Line := ALine;
    Result.Add(T);
  end;

  { index of the closing marker, skipping quoted strings; 0 if missing }
  function FindClose(AFrom: Integer; const AMarker: string): Integer;
  begin
    Result := AFrom;
    while Result <= FLen do
    begin
      if Copy(FSrc, Result, Length(AMarker)) = AMarker then Exit;
      if (FSrc[Result] = '''') or (FSrc[Result] = '"') then
      begin
        Quote := FSrc[Result];
        Inc(Result);
        while (Result <= FLen) and (FSrc[Result] <> Quote) do
        begin
          if FSrc[Result] = '\' then Inc(Result);
          Inc(Result);
        end;
      end;
      Inc(Result);
    end;
    Result := 0;
  end;

begin
  AHit := '';
  AHitArgs := '';
  AHitLine := 0;
  Result := TGNodeList.Create;
  try
    TextStart := FPos;
    while FPos <= FLen do
    begin
      P := FPos;
      if (FSrc[P] = '{') and (Copy(FSrc, P, 4) = '{{--') then
      begin
        Flush(P);
        Line := LineAt(P);
        E := Pos('--}}', Copy(FSrc, P + 4, MaxInt));
        if E = 0 then Fail(Line, 'Unterminated comment: missing "--}}"');
        FPos := P + 4 + E - 1 + 4;
        TextStart := FPos;
      end
      else if (FSrc[P] = '{') and (Copy(FSrc, P, 2) = '{{') then
      begin
        Flush(P);
        Line := LineAt(P);
        E := FindClose(P + 2, '}}');
        if E = 0 then Fail(Line, 'Unterminated "{{": missing "}}"');
        Node := TGEcho.Create(ParseExpr(Copy(FSrc, P + 2, E - P - 2), Line), False);
        Node.Line := Line;
        Result.Add(Node);
        FPos := E + 2;
        TextStart := FPos;
      end
      else if (FSrc[P] = '{') and (Copy(FSrc, P, 3) = '{!!') then
      begin
        Flush(P);
        Line := LineAt(P);
        E := FindClose(P + 3, '!!}');
        if E = 0 then Fail(Line, 'Unterminated "{!!": missing "!!}"');
        Node := TGEcho.Create(ParseExpr(Copy(FSrc, P + 3, E - P - 3), Line), True);
        Node.Line := Line;
        Result.Add(Node);
        FPos := E + 3;
        TextStart := FPos;
      end
      else if FSrc[P] = '@' then
      begin
        if (P < FLen) and (FSrc[P + 1] = '@') then
        begin
          Flush(P);
          AddLiteral('@', LineAt(P));
          FPos := P + 2;
          TextStart := FPos;
        end
        else if Copy(FSrc, P, 3) = '@{{' then
        begin
          Flush(P);
          AddLiteral('{{', LineAt(P));
          FPos := P + 3;
          TextStart := FPos;
        end
        else
        begin
          Q := P + 1;
          while (Q <= FLen) and IsIdStart(FSrc[Q]) do Inc(Q);
          Ident := LowerCase(Copy(FSrc, P + 1, Q - P - 1));
          { Right after a word character it is an address (user@host), not a directive,
            except for a closing/branch word the open block is waiting for ("x@endif"),
            unless it continues like an address ("a@else.org"). }
          if (P > 1) and (P <> FDirEnd) and IsIdChar(FSrc[P - 1]) and
             not ((Pos(',' + Ident + ',', ',' + AStops + ',') > 0) and
                  ((Q > FLen) or ((FSrc[Q] <> '.') and (FSrc[Q] <> '-')))) then
            Ident := '';
          if (Ident = 'if') or (Ident = 'elseif') or (Ident = 'else') or (Ident = 'endif') or
             (Ident = 'foreach') or (Ident = 'empty') or (Ident = 'endforeach') or
             (Ident = 'extends') or (Ident = 'section') or (Ident = 'endsection') or
             (Ident = 'yield') or (Ident = 'include') then
          begin
            Flush(P);
            Line := LineAt(P);
            FPos := Q;
            Args := '';
            if (Ident = 'if') or (Ident = 'elseif') or (Ident = 'foreach') or (Ident = 'extends') or
               (Ident = 'section') or (Ident = 'yield') or (Ident = 'include') then
            begin
              Args := ReadArgs(Ident, Line);
              if FPos = Q then Fail(Line, '@' + Ident + ' needs "(...)"');
            end;
            FDirEnd := FPos;
            if Pos(',' + Ident + ',', ',' + AStops + ',') > 0 then
            begin
              AHit := Ident;
              AHitArgs := Args;
              AHitLine := Line;
              Exit;
            end;
            if Ident = 'if' then
              Result.Add(ParseIf(Line, Args))
            else if Ident = 'foreach' then
              Result.Add(ParseForeach(Line, Args))
            else if Ident = 'section' then
              Result.Add(ParseSection(Line, Args))
            else if Ident = 'include' then
            begin
              Node := TGInclude.Create(StaticName('include', Args, Line));
              Node.Line := Line;
              Result.Add(Node);
            end
            else if Ident = 'yield' then
            begin
              SplitArgs(Args, FirstArg, RestArg);
              if Trim(RestArg) = '' then DefaultExpr := nil
              else DefaultExpr := ParseExpr(RestArg, Line);
              Node := TGYield.Create(StaticName('yield', FirstArg, Line), DefaultExpr);
              Node.Line := Line;
              Result.Add(Node);
            end
            else if Ident = 'extends' then
            begin
              if FNesting > 0 then Fail(Line, '@extends must be at the top level, not inside a block');
              if FExtends <> '' then Fail(Line, 'A template can extend only one layout');
              FExtends := StaticName('extends', Args, Line);
              FExtendsLine := Line;
            end
            else
              Fail(Line, 'Unexpected @' + Ident);
            FDirEnd := FPos;
            TextStart := FPos;
          end
          else
            Inc(FPos);                             { "@something": plain text }
        end;
      end
      else
        Inc(FPos);
    end;
    Flush(FPos);
    if AStops <> '' then
      Fail(AOpenLine, 'Missing @' + AOpen);
  except
    Result.Free;
    raise;
  end;
end;

function TGParser.ParseIf(ALine: Integer; const AArgs: TCString): TGNode;
var
  N: TGIf;
  Hit, HitArgs: string;
  HitLine: Integer;
  Cond: TCString;
  CondLine: Integer;
begin
  N := TGIf.Create;
  Inc(FNesting);
  try
    N.Line := ALine;
    Cond := AArgs;
    CondLine := ALine;
    while True do
    begin
      N.FConds.Add(ParseExpr(Cond, CondLine));
      N.FBodies.Add(ParseNodes('elseif,else,endif', Hit, HitArgs, HitLine, 'endif for the @if', ALine));
      if Hit = 'elseif' then
      begin
        Cond := HitArgs;
        CondLine := HitLine;
      end
      else
      begin
        if Hit = 'else' then
          N.FElse := ParseNodes('endif', Hit, HitArgs, HitLine, 'endif for the @if', ALine);
        Break;
      end;
    end;
  except
    Dec(FNesting);
    N.Free;
    raise;
  end;
  Dec(FNesting);
  Result := N;
end;

function TGParser.ParseForeach(ALine: Integer; const AArgs: TCString): TGNode;
var
  N: TGForeach;
  I, AsPos, Depth: Integer;
  Quote: TCChar;
  ListText, VarName: TCString;
  Hit, HitArgs: string;
  HitLine: Integer;
begin
  { split "expr as name" at the last top-level " as " }
  AsPos := 0;
  Depth := 0;
  I := 1;
  while I <= Length(AArgs) do
  begin
    case AArgs[I] of
      '(': Inc(Depth);
      ')': Dec(Depth);
      '''', '"':
        begin
          Quote := AArgs[I];
          Inc(I);
          while (I <= Length(AArgs)) and (AArgs[I] <> Quote) do
          begin
            if AArgs[I] = '\' then Inc(I);
            Inc(I);
          end;
        end;
    else
      if (Depth = 0) and (AArgs[I] <= ' ') and (Copy(AArgs, I + 1, 2) = 'as') and
         (I + 3 <= Length(AArgs)) and (AArgs[I + 3] <= ' ') then
        AsPos := I;
    end;
    Inc(I);
  end;
  if AsPos = 0 then Fail(ALine, '@foreach needs "(list as item)"');
  ListText := Copy(AArgs, 1, AsPos - 1);
  VarName := Trim(Copy(AArgs, AsPos + 3, MaxInt));
  if VarName = '' then Fail(ALine, '@foreach needs a name after "as"');
  for I := 1 to Length(VarName) do
    if not IsIdChar(VarName[I]) then
      Fail(ALine, '"' + VarName + '" is not a valid loop variable name');
  if IsDigit(VarName[1]) then Fail(ALine, '"' + VarName + '" is not a valid loop variable name');
  N := TGForeach.Create;
  Inc(FNesting);
  try
    N.Line := ALine;
    N.FVarName := VarName;
    N.FList := ParseExpr(ListText, ALine);
    N.FBody := ParseNodes('empty,endforeach', Hit, HitArgs, HitLine, 'endforeach for the @foreach', ALine);
    if Hit = 'empty' then
      N.FEmpty := ParseNodes('endforeach', Hit, HitArgs, HitLine, 'endforeach for the @foreach', ALine);
  except
    Dec(FNesting);
    N.Free;
    raise;
  end;
  Dec(FNesting);
  Result := N;
end;

{ ---- TGlassTemplate ---- }

constructor TGlassTemplate.Create(const ASource: TCString; const AName: string);
var
  P: TGParser;
begin
  inherited Create;
  FName := AName;
  P := TGParser.Create(ASource, AName);
  try
    FRoot := P.Parse;
    FExtends := P.Extends;
    FExtendsLine := P.ExtendsLine;
  finally
    P.Free;
  end;
end;

destructor TGlassTemplate.Destroy;
begin
  FRoot.Free;
  inherited Destroy;
end;

class function TGlassTemplate.FromFile(const AFileName: string;
  const AName: string): TGlassTemplate;
var
  FS: TFileStream;
  Raw: TUtf8Bytes;
begin
  FS := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Raw, FS.Size);
    if FS.Size > 0 then FS.ReadBuffer(Raw[1], FS.Size);
  finally
    FS.Free;
  end;
  if Copy(Raw, 1, 3) = #$EF#$BB#$BF then Delete(Raw, 1, 3);     { UTF-8 BOM }
  if AName = '' then
    Result := TGlassTemplate.Create(Utf8ToCStr(Raw), ExtractFileName(AFileName))
  else
    Result := TGlassTemplate.Create(Utf8ToCStr(Raw), AName);
end;

function TGlassTemplate.Render(AData: TGlassValue; AEngine: TGlassEngine): TCString;
var
  R: TGRun;
begin
  R := TGRun.Create(AData);
  try
    R.FEngine := AEngine;
    RenderTemplate(R, Self);
    Result := R.Output;
  finally
    R.Free;
  end;
end;

const
  MaxViewDepth = 32;

{ Renders T into R: a plain template prints; one that extends a layout first collects
  its sections (printing nothing), then renders the layout, whose yield lines pull them. }
procedure RenderTemplate(R: TGRun; T: TGlassTemplate);
var
  Saved: string;
  Parent: TGlassTemplate;
begin
  if R.FDepth >= MaxViewDepth then
    raise EGlassError.CreateAt(T.FName, 0,
      'Layouts and includes are nested too deep (does a view include itself?)');
  Inc(R.FDepth);
  Saved := R.FCurName;
  R.FCurName := T.FName;
  try
    if T.FExtends <> '' then
    begin
      Inc(R.FCollecting);
      try
        TGNodeList(T.FRoot).RenderAll(R);
      finally
        Dec(R.FCollecting);
      end;
      Parent := R.LoadView(T.FExtends, T.FExtendsLine);
      RenderTemplate(R, Parent);
    end
    else
      TGNodeList(T.FRoot).RenderAll(R);
  finally
    R.FCurName := Saved;
    Dec(R.FDepth);
  end;
end;

{ ---- TGlassEngine ---- }

type
  TGCacheEntry = class
  public
    Template: TGlassTemplate;
    FileAge: Integer;
    destructor Destroy; override;
  end;

destructor TGCacheEntry.Destroy;
begin
  Template.Free;
  inherited Destroy;
end;

constructor TGlassEngine.Create(const ARoot: string; const AExtension: string);
begin
  inherited Create;
  FRoot := IncludeTrailingPathDelimiter(ExpandFileName(ARoot));
  FExtension := AExtension;
  FAutoReload := True;
  FLock := TCriticalSection.Create;
  FCache := TStringList.Create;
  FOld := TObjectList.Create(True);
end;

destructor TGlassEngine.Destroy;
var
  I: Integer;
begin
  for I := 0 to FCache.Count - 1 do FCache.Objects[I].Free;
  FCache.Free;
  FOld.Free;
  FLock.Free;
  inherited Destroy;
end;

{ view name -> file path. Names are dotted words (letters, digits, _ and -): no
  slashes, no "..", so a name can never leave the root folder. '' when not valid. }
function TGlassEngine.PathOf(const AName: TCString; out ARelative: string): string;
var
  I: Integer;
  Seg: string;
begin
  Result := '';
  ARelative := '';
  if AName = '' then Exit;
  Seg := '';
  for I := 1 to Length(AName) + 1 do
    if (I > Length(AName)) or (AName[I] = '.') then
    begin
      if Seg = '' then Exit;
      if ARelative <> '' then ARelative := ARelative + '/';
      ARelative := ARelative + Seg;
      Seg := '';
    end
    else if IsIdChar(AName[I]) or (AName[I] = '-') then
      Seg := Seg + AName[I]
    else
    begin
      ARelative := '';
      Exit;
    end;
  ARelative := ARelative + FExtension;
  Result := FRoot + StringReplace(ARelative, '/', '\', [rfReplaceAll]);
end;

function TGlassEngine.Find(const AName: TCString): TGlassTemplate;
var
  Path, Rel: string;
  I, Age: Integer;
  Entry: TGCacheEntry;
begin
  Result := nil;
  Path := PathOf(AName, Rel);
  if Path = '' then Exit;
  FLock.Enter;
  try
    I := FCache.IndexOf(AName);
    if I >= 0 then
    begin
      Entry := TGCacheEntry(FCache.Objects[I]);
      if not FAutoReload then
      begin
        Result := Entry.Template;
        Exit;
      end;
      Age := FileAge(Path);
      if Age = Entry.FileAge then
      begin
        Result := Entry.Template;
        Exit;
      end;
      { changed (or gone): drop it from the cache but keep the object alive }
      FOld.Add(Entry.Template);
      Entry.Template := nil;
      Entry.Free;
      FCache.Delete(I);
    end;
    Age := FileAge(Path);
    if Age < 0 then Exit;
    Result := TGlassTemplate.FromFile(Path, Rel);      { EGlassError if it does not parse }
    Entry := TGCacheEntry.Create;
    Entry.Template := Result;
    Entry.FileAge := Age;
    FCache.AddObject(AName, Entry);
  finally
    FLock.Leave;
  end;
end;

function TGlassEngine.Template(const AName: TCString): TGlassTemplate;
begin
  Result := Find(AName);
  if Result = nil then
    raise EGlassError.CreateAt(AName, 0, 'View "' + AName + '" not found');
end;

function TGlassEngine.Render(const AName: TCString; AData: TGlassValue): TCString;
begin
  Result := Template(AName).Render(AData, Self);
end;

procedure TGlassEngine.Flush;
var
  I: Integer;
  Entry: TGCacheEntry;
begin
  FLock.Enter;
  try
    for I := 0 to FCache.Count - 1 do
    begin
      Entry := TGCacheEntry(FCache.Objects[I]);
      FOld.Add(Entry.Template);
      Entry.Template := nil;
      Entry.Free;
    end;
    FCache.Clear;
  finally
    FLock.Leave;
  end;
end;

function GlassRender(const ASource: TCString; AData: TGlassValue): TCString;
var
  T: TGlassTemplate;
begin
  T := TGlassTemplate.Create(ASource);
  try
    Result := T.Render(AData);
  finally
    T.Free;
  end;
end;

initialization
  GetLocaleFormatSettings(LOCALE_USER_DEFAULT, GlassFS);
  GlassFS.DecimalSeparator := '.';
  GlassNull := TGlassValue.Create(gkNull);
  GlassTrue := TGlassValue.CreateScalar(True);
  GlassFalse := TGlassValue.CreateScalar(False);

finalization
  GlassNull.Free;
  GlassTrue.Free;
  GlassFalse.Free;

end.
