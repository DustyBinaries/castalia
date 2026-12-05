unit CastaliaConfig;

{$I Castalia.inc}

{ Configuration loader (ROADMAP phase 1).

  File format (INI-like):
      ; comment            # comment
      name=value          -> key "name"
      [database]
      host=localhost      -> key "database.host"

  Keys are case-insensitive. An environment variable overrides the file:
  key "database.host" is looked up as CASTALIA_DATABASE_HOST (non-alphanumeric
  characters become '_'). The prefix is configurable.

  Thread safety: load/Set during startup, then treat as read-only. Reads do
  not mutate, so concurrent Indy threads may call Get* freely. }

interface

uses
  Classes, SysUtils, CastaliaStrings;

type
  TCastaliaConfig = class
  private
    FValues: TStringList;      { lower-cased key=value }
    FEnvPrefix: TCString;
    function EnvName(const AKey: TCString): TCString;
    function Normalize(const AKey: TCString): TCString;
  public
    constructor Create;
    destructor Destroy; override;
    { Returns False if the file does not exist (config stays unchanged). }
    function LoadFromFile(const AFileName: TCString): Boolean;
    procedure LoadFromStrings(ALines: TStrings);
    procedure SetValue(const AKey, AValue: TCString);
    function Has(const AKey: TCString): Boolean;
    function Get(const AKey: TCString; const ADefault: TCString = ''): TCString;
    function GetInt(const AKey: TCString; ADefault: Integer = 0): Integer;
    function GetBool(const AKey: TCString; ADefault: Boolean = False): Boolean;
    property EnvPrefix: TCString read FEnvPrefix write FEnvPrefix;
  end;

implementation

constructor TCastaliaConfig.Create;
begin
  inherited Create;
  FValues := TStringList.Create;
  FEnvPrefix := 'CASTALIA_';
end;

destructor TCastaliaConfig.Destroy;
begin
  FValues.Free;
  inherited Destroy;
end;

function TCastaliaConfig.Normalize(const AKey: TCString): TCString;
begin
  Result := LowerCase(Trim(AKey));
end;

function TCastaliaConfig.EnvName(const AKey: TCString): TCString;
var
  I: Integer;
begin
  Result := UpperCase(Normalize(AKey));
  for I := 1 to Length(Result) do
    if not (Result[I] in ['A'..'Z', '0'..'9']) then
      Result[I] := '_';
  Result := FEnvPrefix + Result;
end;

procedure TCastaliaConfig.SetValue(const AKey, AValue: TCString);
begin
  FValues.Values[Normalize(AKey)] := AValue;
end;

procedure TCastaliaConfig.LoadFromStrings(ALines: TStrings);
var
  I, P: Integer;
  Line, Section: TCString;
begin
  Section := '';
  for I := 0 to ALines.Count - 1 do
  begin
    Line := Trim(ALines[I]);
    if (Line = '') or (Line[1] = ';') or (Line[1] = '#') then
      Continue;
    if (Line[1] = '[') and (Line[Length(Line)] = ']') then
    begin
      Section := Normalize(Copy(Line, 2, Length(Line) - 2));
      Continue;
    end;
    P := Pos('=', Line);
    if P < 2 then
      Continue;
    if Section <> '' then
      SetValue(Section + '.' + Trim(Copy(Line, 1, P - 1)), Trim(Copy(Line, P + 1, MaxInt)))
    else
      SetValue(Trim(Copy(Line, 1, P - 1)), Trim(Copy(Line, P + 1, MaxInt)));
  end;
end;

function TCastaliaConfig.LoadFromFile(const AFileName: TCString): Boolean;
var
  L: TStringList;
begin
  Result := FileExists(AFileName);
  if not Result then Exit;
  L := TStringList.Create;
  try
    L.LoadFromFile(AFileName);
    LoadFromStrings(L);
  finally
    L.Free;
  end;
end;

function TCastaliaConfig.Has(const AKey: TCString): Boolean;
begin
  Result := (GetEnvironmentVariable(EnvName(AKey)) <> '') or
            (FValues.IndexOfName(Normalize(AKey)) >= 0);
end;

function TCastaliaConfig.Get(const AKey, ADefault: TCString): TCString;
var
  I: Integer;
begin
  Result := GetEnvironmentVariable(EnvName(AKey));
  if Result <> '' then Exit;
  I := FValues.IndexOfName(Normalize(AKey));
  if I >= 0 then
    Result := FValues.ValueFromIndex[I]
  else
    Result := ADefault;
end;

function TCastaliaConfig.GetInt(const AKey: TCString; ADefault: Integer): Integer;
begin
  Result := StrToIntDef(Get(AKey), ADefault);
end;

function TCastaliaConfig.GetBool(const AKey: TCString; ADefault: Boolean): Boolean;
var
  V: TCString;
begin
  V := LowerCase(Get(AKey));
  if (V = '1') or (V = 'true') or (V = 'yes') or (V = 'on') then
    Result := True
  else if (V = '0') or (V = 'false') or (V = 'no') or (V = 'off') then
    Result := False
  else
    Result := ADefault;
end;

end.
