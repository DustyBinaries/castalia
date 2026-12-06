unit MagisterProject;

{ Project support for Magister: `new` (scaffold), `build` (compile with dcc32) and
  `serve` (build and run). Pure text, plus the registry lookup that finds Delphi 7.
  Line breaks are CRLF. }

interface

uses
  Classes, SysUtils, Registry, Windows, MagisterGenerators;

const
  ProjectFileName = 'magister.ini';
  { muses live in <project>/muses/<name>/ (muse.ini + the unit); Muses.pas is generated }
  MusesDir = 'muses';
  MuseManifestName = 'muse.ini';
  MusesUnitFileName = 'Muses.pas';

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

{ Full path of Delphi 7's dcc32.exe (from the registry, HKCU then HKLM), or '' when
  Delphi 7 is not installed. }
function FindDelphi7Compiler: string;

type
  TBuildSettings = record
    Compiler: string;        { dcc32 or a full path }
    ProjectFile: string;     { App.dpr }
    OutputDir: string;       { 'build' }
    UnitPaths: string;       { semicolon list }
    IncludePaths: string;    { semicolon list }
  end;

{ The dcc32 command line for ASettings. Paths are quoted; empty lists are left out. }
function BuildCommandLine(const ASettings: TBuildSettings): string;

{ Search paths for a build, read from the environment like the example Makefiles:
  %COMPONENTES%\Indy10 (or CASTALIA_INDY, a semicolon list that replaces it),
  json4delphi and the ACBr include folder. Entries that do not exist are skipped. }
function DefaultUnitPaths: string;
function DefaultIncludePaths: string;

implementation

const
  CRLF = #13#10;

  { units the starter program uses: the program may not share their names }
  UsedUnits: array[0..9] of string = ('sysutils', 'castaliastrings', 'castaliaconfig',
    'castaliahttp', 'castaliarouter', 'castaliaapp', 'castaliaroutelist', 'classes',
    'windows', 'muses');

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
    '    magister make:controller  add a controller' + CRLF +
    '    magister make:muse        add a muse (a plugin, see muses/) }' + CRLF +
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
    '  CastaliaRouteList,' + CRLF +
    '  Muses;                      { muses/Muses.pas is written by magister muse:* }' + CRLF +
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
    '      { installed muses add their services, routes and middleware }' + CRLF +
    '      LoadMuses(App, Config);' + CRLF +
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
    '; Read by `magister build` and `magister serve`. Castalia builds with Delphi 7.' + CRLF +
    '[project]' + CRLF +
    'app=' + AApp + CRLF +
    '; the Castalia src folder' + CRLF +
    'castalia=' + ACastaliaDir + CRLF +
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

function FindDelphi7Compiler: string;
const
  Keys: array[0..1] of string = ('Software\Borland\Delphi\7.0',
    'Software\Wow6432Node\Borland\Delphi\7.0');
var
  I, J: Integer;
  Root: string;
  Roots: array[0..1] of HKEY;
begin
  Result := '';
  Roots[0] := HKEY_CURRENT_USER;
  Roots[1] := HKEY_LOCAL_MACHINE;
  for J := 0 to 1 do
    for I := 0 to 1 do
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

function DefaultUnitPaths: string;
var
  Comp, Indy, Json: string;
begin
  Result := '';
  Comp := GetEnvironmentVariable('COMPONENTES');
  Indy := GetEnvironmentVariable('CASTALIA_INDY');
  if Indy <> '' then
    Result := Indy
  else if Comp <> '' then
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
