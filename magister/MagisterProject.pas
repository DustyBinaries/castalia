unit MagisterProject;

{ Project support for Magister: `new` (scaffold), `build` (compile with dcc32) and
  `serve` (build and run). Pure text and tables, plus the registry lookup that finds
  Delphi installs. Line breaks are CRLF. }

interface

uses
  Classes, SysUtils, Registry, Windows, MagisterGenerators;

const
  ProjectFileName = 'magister.ini';

{ The application name from what the user typed: a plain identifier, first letter
  upper-cased ('blog' gives 'Blog'). Raises EMagisterError for anything that is not a
  valid program name or that would clash with a unit the starter uses. }
function AppBaseName(const AInput: string): string;

{ <App>.dpr: console program with a home page, a greeting route and /health. }
function ProjectSource(const AApp: string): string;
{ <app>.ini: the application's own configuration (CastaliaConfig). }
function ProjectConfigSource(const AApp: string): string;
{ magister.ini: which program this folder builds and where the framework lives
  (ACastaliaDir as written, usually relative to the project folder). }
function ProjectFileSource(const AApp, ACastaliaDir: string): string;
function GitIgnoreSource: string;

{ Registry keys (under HKEY_CURRENT_USER and HKEY_LOCAL_MACHINE) that hold RootDir for
  a Delphi version label: '7', '2005', '2006', '2007', '2009', '2010', 'xe', 'xe2' ..
  'xe8', '10' (Seattle), '10.1', '10.2', '10.3', '10.4', '11', '12'; a leading 'd' is
  ignored ('d7'). Returns False for an unknown label. }
function DelphiRegistryKeys(const ALabel: string; AKeys: TStrings): Boolean;
{ True when the label's compiler needs unit scope names (-NS), i.e. XE2 and later. }
function DelphiNeedsUnitScopes(const ALabel: string): Boolean;
{ Full path of dcc32.exe for an installed version, or '' when not installed. }
function FindDelphiCompiler(const ALabel: string): string;

type
  TBuildSettings = record
    Compiler: string;        { dcc32 or a full path }
    ProjectFile: string;     { App.dpr }
    OutputDir: string;       { 'build' }
    UnitPaths: string;       { semicolon list }
    IncludePaths: string;    { semicolon list }
    UnitScopes: Boolean;
  end;

{ The dcc32 command line for ASettings. Paths are quoted; empty lists are left out. }
function BuildCommandLine(const ASettings: TBuildSettings): string;

{ Search paths for a build, read from the environment like the example Makefiles:
  %COMPONENTES%\Indy10 for Delphi 7 (or CASTALIA_INDY, a semicolon list that replaces
  it for any version), json4delphi and the ACBr include folder. Entries that do not
  exist are skipped. }
function DefaultUnitPaths(const ALabel: string): string;
function DefaultIncludePaths: string;

implementation

const
  CRLF = #13#10;

  { units the starter program uses: the program may not share their names }
  UsedUnits: array[0..8] of string = ('sysutils', 'castaliastrings', 'castaliaconfig',
    'castaliahttp', 'castaliarouter', 'castaliaapp', 'castaliaroutelist', 'classes',
    'windows');

function AppBaseName(const AInput: string): string;
var
  S: string;
  I: Integer;
begin
  S := Trim(AInput);
  if (S = '') or not IsValidIdentifier(S) then
    raise EMagisterError.Create('"' + AInput + '" is not a valid application name: use ' +
      'ASCII letters, digits and _, not starting with a digit (it becomes the program name)');
  Result := UpperCase(Copy(S, 1, 1)) + Copy(S, 2, MaxInt);
  for I := Low(UsedUnits) to High(UsedUnits) do
    if SameText(Result, UsedUnits[I]) then
      raise EMagisterError.Create('"' + Result + '" is the name of a unit the application ' +
        'uses; pick another name');
end;

function ProjectSource(const AApp: string): string;
var
  C, Cls: string;
begin
  C := LowerCase(AApp);
  Cls := 'T' + AApp + 'Pages';
  Result :=
    'program ' + AApp + ';' + CRLF +
    CRLF +
    '{ ' + AApp + ': a Castalia application.' + CRLF +
    CRLF +
    '    magister serve            build and run it (settings in ' + C + '.ini)' + CRLF +
    '    magister build            only compile' + CRLF +
    '    magister route:list       show the routes' + CRLF +
    '    magister make:controller  add a controller }' + CRLF +
    CRLF +
    '{$APPTYPE CONSOLE}' + CRLF +
    CRLF +
    'uses' + CRLF +
    '  SysUtils,' + CRLF +
    '  CastaliaStrings,' + CRLF +
    '  CastaliaConfig,' + CRLF +
    '  CastaliaHttp,' + CRLF +
    '  CastaliaRouter,' + CRLF +
    '  CastaliaApp,' + CRLF +
    '  CastaliaRouteList;' + CRLF +
    CRLF +
    'type' + CRLF +
    '  ' + Cls + ' = class' + CRLF +
    '  public' + CRLF +
    '    procedure Index(Req: TCastaliaRequest; Res: TCastaliaResponse);' + CRLF +
    '    procedure Greet(Req: TCastaliaRequest; Res: TCastaliaResponse);' + CRLF +
    '  end;' + CRLF +
    CRLF +
    'procedure ' + Cls + '.Index(Req: TCastaliaRequest; Res: TCastaliaResponse);' + CRLF +
    'begin' + CRLF +
    '  Res.Html(200, ''<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">'' +' + CRLF +
    '    ''<title>' + AApp + '</title></head><body><h1>' + AApp + ' is running</h1>'' +' + CRLF +
    '    ''<p>Try <a href="'' + Req.UrlFor(''hello'', [''name'', ''World'']) + ''">/hello/World</a> ' +
    'or <a href="/health">/health</a>.</p></body></html>'');' + CRLF +
    'end;' + CRLF +
    CRLF +
    'procedure ' + Cls + '.Greet(Req: TCastaliaRequest; Res: TCastaliaResponse);' + CRLF +
    'begin' + CRLF +
    '  Res.Text(200, ''Hello, '' + Req.Route(''name'') + ''!'');' + CRLF +
    'end;' + CRLF +
    CRLF +
    'var' + CRLF +
    '  Config: TCastaliaConfig;' + CRLF +
    '  App: TCastaliaApp;' + CRLF +
    '  Pages: ' + Cls + ';' + CRLF +
    '  Port: Integer;' + CRLF +
    'begin' + CRLF +
    '  Config := TCastaliaConfig.Create;' + CRLF +
    '  Pages := ' + Cls + '.Create;' + CRLF +
    '  try' + CRLF +
    '    { relative to the folder you run it from; CASTALIA_APP_PORT etc. override it }' + CRLF +
    '    Config.LoadFromFile(''' + C + '.ini'');' + CRLF +
    '    Port := Config.GetInt(''app.port'', 8080);' + CRLF +
    '    App := TCastaliaApp.Create(Port);' + CRLF +
    '    try' + CRLF +
    '      App.Debug := Config.GetBool(''app.debug'', False);' + CRLF +
    '      App.Router.Get(''/'', Pages.Index);' + CRLF +
    '      App.Router.Get(''/hello/:name(alpha)'', Pages.Greet).Named(''hello'');' + CRLF +
    '      App.Router.Get(''/health'', App.Health);' + CRLF +
    '      { `magister route:list` runs the program with -castalia-routes }' + CRLF +
    '      if RunRouteListCommand(App.Router) then Exit;' + CRLF +
    '      App.Start;' + CRLF +
    '      WriteLn(''' + AApp + ' on http://localhost:'', Port, ''  (press Enter to stop)'');' + CRLF +
    '      ReadLn;' + CRLF +
    '      App.Stop;' + CRLF +
    '    finally' + CRLF +
    '      App.Free;' + CRLF +
    '    end;' + CRLF +
    '  finally' + CRLF +
    '    Pages.Free;' + CRLF +
    '    Config.Free;' + CRLF +
    '  end;' + CRLF +
    'end.' + CRLF;
end;

function ProjectConfigSource(const AApp: string): string;
begin
  Result :=
    '; ' + AApp + ' configuration. Any key can be overridden by an environment' + CRLF +
    '; variable: app.port is CASTALIA_APP_PORT.' + CRLF +
    '[app]' + CRLF +
    'port=8080' + CRLF +
    'debug=false' + CRLF;
end;

function ProjectFileSource(const AApp, ACastaliaDir: string): string;
begin
  Result :=
    '; Read by `magister build` and `magister serve`.' + CRLF +
    '[project]' + CRLF +
    'app=' + AApp + CRLF +
    '; the Castalia src folder' + CRLF +
    'castalia=' + ACastaliaDir + CRLF +
    '; Delphi version to build with (7, 2007, 2010, xe2, 10.4, ...); empty = Delphi 7,' + CRLF +
    '; else dcc32 from PATH' + CRLF +
    'delphi=' + CRLF +
    CRLF +
    '[paths]' + CRLF +
    '; extra unit and include folders, separated by semicolons' + CRLF +
    'units=' + CRLF +
    'include=' + CRLF;
end;

function GitIgnoreSource: string;
begin
  Result := '*.dcu' + CRLF + '*.exe' + CRLF + '/build/' + CRLF + '/sessions/' + CRLF;
end;

type
  TVersionKey = record
    Name: string;
    Vendor: string;         { 'Borland', 'CodeGear', 'Embarcadero' }
    Kind: string;           { 'Delphi' or 'BDS' }
    Version: string;        { '7.0', '21.0' }
    Scopes: Boolean;
  end;

const
  Versions: array[0..20] of TVersionKey = (
    (Name: '7';    Vendor: 'Borland';     Kind: 'Delphi'; Version: '7.0';  Scopes: False),
    (Name: '2005'; Vendor: 'Borland';     Kind: 'BDS';    Version: '3.0';  Scopes: False),
    (Name: '2006'; Vendor: 'Borland';     Kind: 'BDS';    Version: '4.0';  Scopes: False),
    (Name: '2007'; Vendor: 'CodeGear';    Kind: 'BDS';    Version: '5.0';  Scopes: False),
    (Name: '2009'; Vendor: 'CodeGear';    Kind: 'BDS';    Version: '6.0';  Scopes: False),
    (Name: '2010'; Vendor: 'CodeGear';    Kind: 'BDS';    Version: '7.0';  Scopes: False),
    (Name: 'xe';   Vendor: 'Embarcadero'; Kind: 'BDS';    Version: '8.0';  Scopes: False),
    (Name: 'xe2';  Vendor: 'Embarcadero'; Kind: 'BDS';    Version: '9.0';  Scopes: True),
    (Name: 'xe3';  Vendor: 'Embarcadero'; Kind: 'BDS';    Version: '10.0'; Scopes: True),
    (Name: 'xe4';  Vendor: 'Embarcadero'; Kind: 'BDS';    Version: '11.0'; Scopes: True),
    (Name: 'xe5';  Vendor: 'Embarcadero'; Kind: 'BDS';    Version: '12.0'; Scopes: True),
    (Name: 'xe6';  Vendor: 'Embarcadero'; Kind: 'BDS';    Version: '14.0'; Scopes: True),
    (Name: 'xe7';  Vendor: 'Embarcadero'; Kind: 'BDS';    Version: '15.0'; Scopes: True),
    (Name: 'xe8';  Vendor: 'Embarcadero'; Kind: 'BDS';    Version: '16.0'; Scopes: True),
    (Name: '10';   Vendor: 'Embarcadero'; Kind: 'BDS';    Version: '17.0'; Scopes: True),
    (Name: '10.1'; Vendor: 'Embarcadero'; Kind: 'BDS';    Version: '18.0'; Scopes: True),
    (Name: '10.2'; Vendor: 'Embarcadero'; Kind: 'BDS';    Version: '19.0'; Scopes: True),
    (Name: '10.3'; Vendor: 'Embarcadero'; Kind: 'BDS';    Version: '20.0'; Scopes: True),
    (Name: '10.4'; Vendor: 'Embarcadero'; Kind: 'BDS';    Version: '21.0'; Scopes: True),
    (Name: '11';   Vendor: 'Embarcadero'; Kind: 'BDS';    Version: '22.0'; Scopes: True),
    (Name: '12';   Vendor: 'Embarcadero'; Kind: 'BDS';    Version: '23.0'; Scopes: True));

function LookupVersion(const ALabel: string): Integer;
var
  L: string;
  I: Integer;
begin
  L := LowerCase(Trim(ALabel));
  if (Length(L) > 1) and (L[1] = 'd') and (L[2] in ['0'..'9']) then L := Copy(L, 2, MaxInt);
  Result := -1;
  for I := Low(Versions) to High(Versions) do
    if (Versions[I].Vendor <> '') and (Versions[I].Name = L) then
    begin
      Result := I;
      Exit;
    end;
end;

function DelphiRegistryKeys(const ALabel: string; AKeys: TStrings): Boolean;
var
  I: Integer;
  Base: string;
begin
  I := LookupVersion(ALabel);
  Result := I >= 0;
  if not Result then Exit;
  Base := 'Software\' + Versions[I].Vendor + '\' + Versions[I].Kind + '\' + Versions[I].Version;
  AKeys.Add(Base);
  AKeys.Add('Software\Wow6432Node\' + Copy(Base, Length('Software\') + 1, MaxInt));
end;

function DelphiNeedsUnitScopes(const ALabel: string): Boolean;
var
  I: Integer;
begin
  I := LookupVersion(ALabel);
  Result := (I >= 0) and Versions[I].Scopes;
end;

function RootDirIn(ARoot: HKEY; const AKey: string): string;
var
  R: TRegistry;
begin
  Result := '';
  R := TRegistry.Create;
  try
    R.RootKey := ARoot;
    if R.OpenKeyReadOnly(AKey) then
    try
      if R.ValueExists('RootDir') then Result := R.ReadString('RootDir');
    finally
      R.CloseKey;
    end;
  finally
    R.Free;
  end;
end;

function FindDelphiCompiler(const ALabel: string): string;
var
  Keys: TStringList;
  I, J: Integer;
  Root: string;
  Roots: array[0..1] of HKEY;
begin
  Result := '';
  Keys := TStringList.Create;
  try
    if not DelphiRegistryKeys(ALabel, Keys) then Exit;
    Roots[0] := HKEY_CURRENT_USER;
    Roots[1] := HKEY_LOCAL_MACHINE;
    for J := 0 to 1 do
      for I := 0 to Keys.Count - 1 do
      begin
        Root := RootDirIn(Roots[J], Keys[I]);
        if Root = '' then Continue;
        Root := IncludeTrailingPathDelimiter(Root) + 'Bin\dcc32.exe';
        if FileExists(Root) then
        begin
          Result := Root;
          Exit;
        end;
      end;
  finally
    Keys.Free;
  end;
end;

function Quoted(const S: string): string;
begin
  Result := '"' + S + '"';
end;

function BuildCommandLine(const ASettings: TBuildSettings): string;
begin
  Result := Quoted(ASettings.Compiler) + ' -Q -N' + Quoted(ASettings.OutputDir) +
    ' -E' + Quoted(ASettings.OutputDir);
  if ASettings.UnitPaths <> '' then Result := Result + ' -U' + Quoted(ASettings.UnitPaths);
  if ASettings.IncludePaths <> '' then Result := Result + ' -I' + Quoted(ASettings.IncludePaths);
  if ASettings.UnitScopes then Result := Result + ' -NSSystem;System.Win;Winapi';
  Result := Result + ' ' + Quoted(ASettings.ProjectFile);
end;

procedure AddIfExists(var AList: string; const APath: string);
begin
  if DirectoryExists(APath) then
  begin
    if AList <> '' then AList := AList + ';';
    AList := AList + APath;
  end;
end;

function DefaultUnitPaths(const ALabel: string): string;
var
  Comp, Indy, Json: string;
begin
  Result := '';
  Comp := GetEnvironmentVariable('COMPONENTES');
  Indy := GetEnvironmentVariable('CASTALIA_INDY');
  if Indy <> '' then
    Result := Indy
  else if (Comp <> '') and (LookupVersion(ALabel) = 0) then
  begin
    Comp := IncludeTrailingPathDelimiter(Comp);
    AddIfExists(Result, Comp + 'Indy10\D7');
    AddIfExists(Result, Comp + 'Indy10\Lib\System');
    AddIfExists(Result, Comp + 'Indy10\Lib\Core');
    AddIfExists(Result, Comp + 'Indy10\Lib\Protocols');
  end;
  Comp := GetEnvironmentVariable('COMPONENTES');
  if Comp <> '' then
  begin
    Json := IncludeTrailingPathDelimiter(Comp) + 'ACBr\Fontes\Terceiros\json4delphi\src';
    AddIfExists(Result, Json);
  end;
end;

function DefaultIncludePaths: string;
var
  Comp: string;
begin
  Result := '';
  Comp := GetEnvironmentVariable('COMPONENTES');
  if Comp <> '' then
    AddIfExists(Result, IncludeTrailingPathDelimiter(Comp) + 'ACBr\Fontes\ACBrComum');
end;

end.
