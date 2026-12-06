unit MagisterCommands;

{ Magister commands. Each command takes its arguments (without the command name)
  and appends what it wants to say to AOut; it returns the process exit code
  (0 ok, 1 failure, 2 usage error). Nothing here writes to the console, so tests can
  drive it; Magister.dpr prints AOut. }

interface

uses
  Classes, SysUtils, Windows, IniFiles, CastaliaVersion, MagisterGenerators, MagisterProject;

{ Dispatches AArgs[0] ('route:list', 'make:controller', 'help', ...). }
function RunCommand(AArgs, AOut: TStrings): Integer;

{ make:controller <Name> [--resource] [--dir=<folder>] [--force]
  Writes <folder>\<Name>Controller.pas (default folder: the current directory). }
function CmdMakeController(AArgs, AOut: TStrings): Integer;

{ make:middleware <Name> [--dir=<folder>] [--force]
  Writes <folder>\<Name>Middleware.pas: a plain class with a Handle method that
  matches TMiddlewareProc, ready for Router.Use(Obj.Handle). }
function CmdMakeMiddleware(AArgs, AOut: TStrings): Integer;

{ make:model <Name> [--fields=name:string,age:int,...] [--dir=<folder>] [--force]
  Writes <folder>\<Name>Model.pas: class T<Name> (a TCastaliaModel) with published
  properties; an Id: Integer key is added when --fields lacks one. }
function CmdMakeModel(AArgs, AOut: TStrings): Integer;

{ make:migration <name> [--dir=<folder>] [--force]
  Writes <folder>\<Name>Migration.pas: a TMigration with the date-stamped name, Up and
  Down stubs (see CastaliaMigrate). 'create_posts_table' and 'CreatePostsTable' are the
  same name. }
function CmdMakeMigration(AArgs, AOut: TStrings): Integer;

{ make:seeder <Name> [--dir=<folder>] [--force]
  Writes <folder>\<Name>Seeder.pas: a TSeeder stub (see CastaliaSeed). }
function CmdMakeSeeder(AArgs, AOut: TStrings): Integer;

{ db:seed [--class=Name] [app.exe]: runs the app with -castalia-seed[=Name] (the app
  must call RunSeedCommand, see CastaliaSeed) and shows what it prints. }
function CmdDbSeed(AArgs, AOut: TStrings): Integer;

{ migrate | migrate:rollback [--steps=N] | migrate:status, each with an optional
  <app.exe>: run the app with -castalia-migrate, -castalia-migrate-rollback[=N] or
  -castalia-migrate-status (see CastaliaMigrate; the app must call
  RunMigrationCommand) and show what it prints. The exit code is the app's. }
function CmdMigrate(AArgs, AOut: TStrings): Integer;
function CmdMigrateRollback(AArgs, AOut: TStrings): Integer;
function CmdMigrateStatus(AArgs, AOut: TStrings): Integer;

{ new <App> [--dir=<parent folder>] [--castalia=<src folder>] [--force]
  Creates <parent>\<App> with <App>.dpr (a console app with a home page, a greeting
  route and /health), <app>.ini, magister.ini and .gitignore. The Castalia src folder
  defaults to the one next to this program (or CASTALIA_HOME\src) and is stored
  relative to the new folder. Existing files are never overwritten without --force. }
function CmdNew(AArgs, AOut: TStrings): Integer;

{ build [--dcc=<path to dcc32.exe>]
  Compiles the project in the current directory (magister.ini names it) into .\build.
  The compiler is --dcc, else Delphi 7 (found in the registry), else dcc32 from PATH. }
function CmdBuild(AArgs, AOut: TStrings): Integer;

{ serve [--port=N] [--no-build] [--dcc=..]
  Builds (unless --no-build), then runs the program in the current directory and waits
  until it exits. Unlike the other commands it writes to the console while it runs.
  --port sets CASTALIA_APP_PORT for the program. }
function CmdServe(AArgs, AOut: TStrings): Integer;

{ route:list [<app.exe>]
  Runs the app with -castalia-routes (see CastaliaRouteList) in the current
  directory and shows its route table. Without an argument it uses the only .exe in
  .\build, if there is exactly one. }
function CmdRouteList(AArgs, AOut: TStrings): Integer;

{ Runs ACmdLine in the current directory and returns its stdout+stderr in AOutput
  and its exit code. Raises EMagisterError if the process cannot be started. }
function RunCaptured(const ACmdLine: string; AOutput: TStrings): Cardinal;

{ The table part of an app's output: everything from the line that starts with
  'METHOD ' on. Returns False (AOut untouched) when there is no such line. }
function ExtractRouteTable(AOutput, ATable: TStrings): Boolean;

implementation

type
  TUnitKind = (ukController, ukMiddleware, ukModel, ukMigration, ukSeeder);

const
  CRLF = #13#10;

procedure Usage(AOut: TStrings);
begin
  AOut.Add('Magister ' + CastaliaRelease + ' - the Castalia command line');
  AOut.Add('');
  AOut.Add('Usage: magister <command> [arguments]');
  AOut.Add('');
  AOut.Add('Commands:');
  AOut.Add('  new <App> [--dir=<folder>] [--castalia=<src>] [--force]   scaffold a project');
  AOut.Add('  build [--dcc=<dcc32.exe>]                                 compile the project here (Delphi 7)');
  AOut.Add('  serve [--port=N] [--no-build]                             build and run it');
  AOut.Add('  route:list [app.exe]            list the routes an app registers');
  AOut.Add('  make:controller <Name> [options]  generate a controller unit');
  AOut.Add('      --resource, -r   Index/Show/Store/Update/Delete instead of just Index');
  AOut.Add('      --dir=<folder>   where to write it (default: current directory)');
  AOut.Add('      --force          overwrite an existing file');
  AOut.Add('  make:middleware <Name> [options]  generate a middleware unit (--dir, --force)');
  AOut.Add('  make:model <Name> [options]       generate a model unit (--fields=name:string,age:int, --dir, --force)');
  AOut.Add('  make:migration <name> [options]   generate a migration unit (--dir, --force)');
  AOut.Add('  make:seeder <Name> [options]      generate a seeder unit (--dir, --force)');
  AOut.Add('  make:muse <Name> [--force]        generate a muse under muses/ and update Muses.pas');
  AOut.Add('  muse:install <folder> [--force]   copy a muse (folder with muse.ini) into muses/');
  AOut.Add('  muse:remove <name>                delete a muse');
  AOut.Add('  muse:list                         list the installed muses');
  AOut.Add('  muse:sync                         rewrite muses/Muses.pas from muses/*/muse.ini');
  AOut.Add('  db:seed [--class=Name] [app.exe]  run the app''s seeders (all, or one)');
  AOut.Add('  migrate [app.exe]               apply pending migrations (the app runs them)');
  AOut.Add('  migrate:rollback [--steps=N] [app.exe]   undo the last N batches (default 1)');
  AOut.Add('  migrate:status [app.exe]        list migrations, applied or pending');
  AOut.Add('  help                            this text');
end;

function IsFlag(const S: string): Boolean;
begin
  Result := (Length(S) > 1) and (S[1] = '-');
end;

function SplitFlag(const S: string; out AName, AValue: string): Boolean;
var
  P: Integer;
begin
  Result := IsFlag(S);
  if not Result then Exit;
  AName := S;
  AValue := '';
  P := Pos('=', S);
  if P > 0 then
  begin
    AName := Copy(S, 1, P - 1);
    AValue := Copy(S, P + 1, MaxInt);
  end;
  AName := LowerCase(AName);
end;

procedure WriteTextFile(const AFileName, AText: string);
var
  F: TFileStream;
begin
  F := TFileStream.Create(AFileName, fmCreate);
  try
    if AText <> '' then F.WriteBuffer(AText[1], Length(AText));
  finally
    F.Free;
  end;
end;

{ Shared by make:controller, make:middleware and make:model. }
function MakeUnit(const ACmd: string; AKind: TUnitKind; AArgs, AOut: TStrings): Integer;
var
  I: Integer;
  Name, Flag, Value, Dir, Base, FileName, Kind, UnitName, Source, Hint, FieldSpec: string;
  Fields: TStringList;
  Resource, Force: Boolean;
  Lines: TStringList;
begin
  Result := 2;
  case AKind of
    ukMiddleware: Kind := 'middleware';
    ukModel: Kind := 'model';
    ukMigration: Kind := 'migration';
    ukSeeder: Kind := 'seeder';
  else
    Kind := 'controller';
  end;
  FieldSpec := '';
  Name := '';
  Dir := '';
  Resource := False;
  Force := False;
  for I := 0 to AArgs.Count - 1 do
    if SplitFlag(AArgs[I], Flag, Value) then
    begin
      if ((Flag = '--resource') or (Flag = '-r')) and (AKind = ukController) then Resource := True
      else if (Flag = '--fields') and (Value <> '') and (AKind = ukModel) then FieldSpec := Value
      else if Flag = '--force' then Force := True
      else if (Flag = '--dir') and (Value <> '') then Dir := Value
      else
      begin
        AOut.Add(ACmd + ': unknown or incomplete option "' + AArgs[I] + '"');
        Exit;
      end;
    end
    else if Name = '' then Name := AArgs[I]
    else
    begin
      AOut.Add(ACmd + ': unexpected argument "' + AArgs[I] + '"');
      Exit;
    end;
  if Name = '' then
  begin
    AOut.Add(ACmd + ': a ' + Kind + ' name is required, e.g. magister ' + ACmd + ' User');
    Exit;
  end;

  Result := 1;
  try
    case AKind of
      ukMiddleware: Base := MiddlewareBaseName(Name);
      ukModel: Base := ModelBaseName(Name);
      ukMigration: Base := MigrationBaseName(Name);
      ukSeeder: Base := SeederBaseName(Name);
    else
      Base := ControllerBaseName(Name);
    end;
    if AKind = ukMigration then
      Source := MigrationSource(Base, FormatDateTime('yyyy_mm_dd_hhnnss', Now));
    if AKind = ukModel then
    begin
      Fields := TStringList.Create;
      try
        ParseModelFields(FieldSpec, Fields);
        Source := ModelSource(Base, Fields);
      finally
        Fields.Free;
      end;
    end;
  except
    on E: EMagisterError do
    begin
      AOut.Add(ACmd + ': ' + E.Message);
      Exit;
    end;
  end;
  case AKind of
    ukMiddleware:
      begin
        UnitName := MiddlewareUnitName(Base);
        Source := MiddlewareSource(Base);
        Hint := 'Add ' + UnitName + ' to the program''s uses clause and register it:' + CRLF +
          MiddlewareRegistration(Base);
      end;
    ukMigration:
      begin
        UnitName := MigrationUnitName(Base);
        Hint := 'Add ' + UnitName + ' to the uses clause and register it with the others:' + CRLF +
          MigrationRegistration(Base) + CRLF +
          'then run it with: magister migrate';
      end;
    ukSeeder:
      begin
        UnitName := SeederUnitName(Base);
        Source := SeederSource(Base);
        Hint := 'Add ' + UnitName + ' to the uses clause and register it with the others:' + CRLF +
          SeederRegistration(Base) + CRLF +
          'then run it with: magister db:seed --class=' + SeederUnitName(Base);
      end;
    ukModel:
      begin
        UnitName := ModelUnitName(Base);
        Hint := 'Add ' + UnitName + ' to the uses clause where you need ' +
          ModelClassName(Base) + '. In a controller, fill it from the request with' + CRLF +
          '  Bind(Model, ''field,names'')';
      end;
  else
    UnitName := ControllerUnitName(Base);
    Source := ControllerSource(Base, Resource);
    Hint := 'Add ' + UnitName + ' to the program''s uses clause and register it:' + CRLF +
      ControllerRegistration(Base, Resource);
  end;
  if Dir = '' then Dir := GetCurrentDir;
  FileName := IncludeTrailingPathDelimiter(ExpandFileName(Dir)) + UnitName + '.pas';
  if FileExists(FileName) and not Force then
  begin
    AOut.Add(ACmd + ': ' + FileName + ' already exists (use --force to overwrite).');
    Exit;
  end;
  if not ForceDirectories(ExtractFilePath(FileName)) then
  begin
    AOut.Add(ACmd + ': cannot create folder ' + ExtractFilePath(FileName));
    Exit;
  end;
  try
    WriteTextFile(FileName, Source);
  except
    on E: Exception do
    begin
      AOut.Add(ACmd + ': cannot write ' + FileName + ': ' + E.Message);
      Exit;
    end;
  end;

  AOut.Add('Created ' + FileName);
  AOut.Add('');
  Lines := TStringList.Create;
  try
    Lines.Text := Hint;
    for I := 0 to Lines.Count - 1 do
      if (I = 0) or (Pos('  ', Lines[I]) = 1) then AOut.Add(Lines[I])
      else AOut.Add('  ' + Lines[I]);
  finally
    Lines.Free;
  end;
  Result := 0;
end;

function CmdMakeController(AArgs, AOut: TStrings): Integer;
begin
  Result := MakeUnit('make:controller', ukController, AArgs, AOut);
end;

function CmdMakeMiddleware(AArgs, AOut: TStrings): Integer;
begin
  Result := MakeUnit('make:middleware', ukMiddleware, AArgs, AOut);
end;

function CmdMakeModel(AArgs, AOut: TStrings): Integer;
begin
  Result := MakeUnit('make:model', ukModel, AArgs, AOut);
end;

function RunCaptured(const ACmdLine: string; AOutput: TStrings): Cardinal;
var
  SA: TSecurityAttributes;
  ReadPipe, WritePipe: THandle;
  SI: TStartupInfo;
  PI: TProcessInformation;
  Cmd: string;
  Buf: array[0..4095] of Char;
  N: Cardinal;
  Text, Chunk: string;
begin
  AOutput.Clear;
  FillChar(SA, SizeOf(SA), 0);
  SA.nLength := SizeOf(SA);
  SA.bInheritHandle := True;
  if not CreatePipe(ReadPipe, WritePipe, @SA, 0) then
    raise EMagisterError.Create('cannot create a pipe: ' + SysErrorMessage(GetLastError));
  try
    { the read end must not be inherited, or the child keeps the pipe open }
    SetHandleInformation(ReadPipe, HANDLE_FLAG_INHERIT, 0);
    FillChar(SI, SizeOf(SI), 0);
    SI.cb := SizeOf(SI);
    SI.dwFlags := STARTF_USESTDHANDLES;
    SI.hStdInput := GetStdHandle(STD_INPUT_HANDLE);
    SI.hStdOutput := WritePipe;
    SI.hStdError := WritePipe;
    Cmd := ACmdLine;
    UniqueString(Cmd);
    if not CreateProcess(nil, PChar(Cmd), nil, nil, True, 0, nil, nil, SI, PI) then
      raise EMagisterError.Create('cannot start ' + ACmdLine + ': ' +
        SysErrorMessage(GetLastError));
    CloseHandle(WritePipe);     { so ReadFile sees EOF when the child exits }
    WritePipe := 0;
    try
      Text := '';
      while ReadFile(ReadPipe, Buf, SizeOf(Buf), N, nil) and (N > 0) do
      begin
        SetLength(Chunk, N);
        Move(Buf, Chunk[1], N);
        Text := Text + Chunk;
      end;
      WaitForSingleObject(PI.hProcess, INFINITE);
      Result := 0;
      GetExitCodeProcess(PI.hProcess, Result);
    finally
      CloseHandle(PI.hThread);
      CloseHandle(PI.hProcess);
    end;
    AOutput.Text := Text;
  finally
    if WritePipe <> 0 then CloseHandle(WritePipe);
    CloseHandle(ReadPipe);
  end;
end;

function ExtractRouteTable(AOutput, ATable: TStrings): Boolean;
var
  I: Integer;
begin
  Result := False;
  I := 0;
  while (I < AOutput.Count) and (Copy(AOutput[I], 1, 7) <> 'METHOD ') do Inc(I);
  if I >= AOutput.Count then Exit;
  ATable.Clear;
  while I < AOutput.Count do
  begin
    ATable.Add(AOutput[I]);
    Inc(I);
  end;
  Result := True;
end;

function FindAppExe(const ACmd: string; AOut: TStrings): string;
var
  SR: TSearchRec;
  Dir: string;
  Count: Integer;
begin
  Result := '';
  Count := 0;
  Dir := IncludeTrailingPathDelimiter(GetCurrentDir) + 'build\';
  if FindFirst(Dir + '*.exe', faAnyFile, SR) = 0 then
  try
    repeat
      Inc(Count);
      Result := Dir + SR.Name;
    until FindNext(SR) <> 0;
  finally
    SysUtils.FindClose(SR);
  end;
  if Count <> 1 then
  begin
    Result := '';
    if Count = 0 then
      AOut.Add(ACmd + ': no app given and no .exe in ' + Dir)
    else
      AOut.Add(ACmd + ': several .exe files in ' + Dir + '; name the app: magister ' + ACmd + ' <app.exe>');
  end;
end;

{ ---- new / build / serve ---- }

function FindCastaliaSrc: string;
var
  Dir, Cand: string;
  I: Integer;
begin
  Result := '';
  Cand := GetEnvironmentVariable('CASTALIA_HOME');
  if Cand <> '' then
  begin
    Cand := IncludeTrailingPathDelimiter(Cand) + 'src';
    if FileExists(Cand + '\Castalia.inc') then
    begin
      Result := Cand;
      Exit;
    end;
  end;
  Dir := ExtractFilePath(ParamStr(0));
  for I := 0 to 4 do
  begin
    Cand := Dir + 'src';
    if FileExists(Cand + '\Castalia.inc') then
    begin
      Result := ExpandFileName(Cand);
      Exit;
    end;
    Dir := IncludeTrailingPathDelimiter(ExpandFileName(Dir + '..'));
  end;
end;

function CmdNew(AArgs, AOut: TStrings): Integer;
var
  I, N: Integer;
  Name, Flag, Value, Parent, Src, App, Folder, Rel: string;
  Force: Boolean;
  Names, Texts: array[0..4] of string;
begin
  Result := 2;
  Name := '';
  Parent := '';
  Src := '';
  Force := False;
  for I := 0 to AArgs.Count - 1 do
    if SplitFlag(AArgs[I], Flag, Value) then
    begin
      if (Flag = '--dir') and (Value <> '') then Parent := Value
      else if (Flag = '--castalia') and (Value <> '') then Src := Value
      else if (Flag = '--force') and (Value = '') then Force := True
      else
      begin
        AOut.Add('new: unknown or incomplete option "' + AArgs[I] + '"');
        Exit;
      end;
    end
    else if Name = '' then Name := AArgs[I]
    else
    begin
      AOut.Add('new: unexpected argument "' + AArgs[I] + '"');
      Exit;
    end;
  if Name = '' then
  begin
    AOut.Add('Usage: magister new <App> [--dir=<folder>] [--castalia=<src folder>] [--force]');
    Exit;
  end;
  try
    App := AppBaseName(Name);
  except
    on E: EMagisterError do
    begin
      AOut.Add('new: ' + E.Message);
      Exit;
    end;
  end;

  Result := 1;
  if Src = '' then Src := FindCastaliaSrc else Src := ExpandFileName(Src);
  Src := ExcludeTrailingPathDelimiter(Src);
  if (Src = '') or not FileExists(Src + '\Castalia.inc') then
  begin
    AOut.Add('new: cannot find the Castalia src folder (the one holding Castalia.inc).');
    AOut.Add('Pass --castalia=<folder> or set CASTALIA_HOME to the Castalia checkout.');
    Exit;
  end;

  if Parent = '' then Parent := '.';
  Folder := IncludeTrailingPathDelimiter(ExpandFileName(Parent)) + Trim(Name);
  { relative keeps a checkout portable between machines, but not when it climbs far }
  Rel := ExcludeTrailingPathDelimiter(ExtractRelativePath(Folder + '\x', Src + '\'));
  if Pos('..\..\..\..\', Rel) > 0 then Rel := Src;

  Names[0] := App + '.dpr';        Texts[0] := ProjectSource(App);
  Names[1] := LowerCase(App) + '.ini'; Texts[1] := ProjectConfigSource(App);
  Names[2] := ProjectFileName;     Texts[2] := ProjectFileSource(App, Rel);
  Names[3] := '.gitignore';        Texts[3] := GitIgnoreSource;
  Names[4] := MusesDir + PathDelim + MusesUnitFileName;
  Texts[4] := MusesUnitSource(nil, nil);

  if not Force then
    for N := 0 to 4 do
      if FileExists(Folder + '\' + Names[N]) then
      begin
        AOut.Add('new: ' + Folder + '\' + Names[N] + ' already exists (use --force to overwrite).');
        Exit;
      end;
  if not ForceDirectories(Folder) then
  begin
    AOut.Add('new: cannot create ' + Folder);
    Exit;
  end;
  ForceDirectories(Folder + PathDelim + MusesDir);
  for N := 0 to 4 do
  begin
    WriteTextFile(Folder + '\' + Names[N], Texts[N]);
    AOut.Add('created ' + Folder + '\' + Names[N]);
  end;
  AOut.Add('');
  AOut.Add('Next:');
  AOut.Add('  cd ' + Folder);
  AOut.Add('  magister serve');
  Result := 0;
end;

type
  TProjectInfo = record
    App: string;
    CastaliaDir: string;
    ExtraUnits: string;
    ExtraInclude: string;
  end;

function ReadProject(const ACmd: string; AOut: TStrings; var AInfo: TProjectInfo): Boolean;
var
  Ini: TIniFile;
  FileName: string;
begin
  Result := False;
  FileName := ExpandFileName(ProjectFileName);
  if not FileExists(FileName) then
  begin
    AOut.Add(ACmd + ': no ' + ProjectFileName + ' in ' + GetCurrentDir +
      ' (run it from a project made by "magister new").');
    Exit;
  end;
  Ini := TIniFile.Create(FileName);
  try
    AInfo.App := Trim(Ini.ReadString('project', 'app', ''));
    AInfo.CastaliaDir := Trim(Ini.ReadString('project', 'castalia', ''));
    AInfo.ExtraUnits := Trim(Ini.ReadString('paths', 'units', ''));
    AInfo.ExtraInclude := Trim(Ini.ReadString('paths', 'include', ''));
  finally
    Ini.Free;
  end;
  if not IsValidIdentifier(AInfo.App) then
  begin
    AOut.Add(ACmd + ': ' + ProjectFileName + ' has no valid app= name.');
    Exit;
  end;
  if AInfo.CastaliaDir = '' then
  begin
    AOut.Add(ACmd + ': ' + ProjectFileName + ' has no castalia= folder.');
    Exit;
  end;
  Result := True;
end;

{ ---- muses: the folders under muses\ that hold a muse.ini --------------------------- }

type
  TMuseInfo = class
  public
    Name, Version, Description, UnitName, ClassName, Requires, Folder: string;
  end;

function MusesPath: string;
begin
  Result := ExpandFileName(MusesDir);
end;

{ Reads and checks Folder\muse.ini. ACheckFolder: the folder must be named after the muse
  (it is for installed muses, not for a source folder about to be installed). }
function ReadMuseManifest(const AFolder: string; ACheckFolder: Boolean): TMuseInfo;
var
  Ini: TIniFile;
  Needs: TStringList;
  I: Integer;
  FileName, Folder: string;
begin
  Folder := ExcludeTrailingPathDelimiter(ExpandFileName(AFolder));
  FileName := Folder + PathDelim + MuseManifestName;
  if not FileExists(FileName) then
    raise EMagisterError.Create(Folder + ' has no ' + MuseManifestName);
  Result := TMuseInfo.Create;
  try
    Ini := TIniFile.Create(FileName);
    try
      Result.Name := Trim(Ini.ReadString('muse', 'name', ''));
      Result.Version := Trim(Ini.ReadString('muse', 'version', ''));
      Result.Description := Trim(Ini.ReadString('muse', 'description', ''));
      Result.UnitName := Trim(Ini.ReadString('muse', 'unit', ''));
      Result.ClassName := Trim(Ini.ReadString('muse', 'class', ''));
      Result.Requires := StringReplace(Trim(Ini.ReadString('muse', 'requires', '')), ' ', '',
        [rfReplaceAll]);
    finally
      Ini.Free;
    end;
    Result.Folder := Folder;
    if not ValidMuseName(Result.Name) then
      raise EMagisterError.Create(FileName + ': name= must be 1..50 letters, digits, _ and -');
    if ACheckFolder and not SameText(ExtractFileName(Folder), Result.Name) then
      raise EMagisterError.Create(FileName + ': the folder must be named after the muse (' +
        Result.Name + ')');
    if not IsValidIdentifier(Result.UnitName) then
      raise EMagisterError.Create(FileName + ': unit= is not a valid unit name');
    if not IsValidIdentifier(Result.ClassName) then
      raise EMagisterError.Create(FileName + ': class= is not a valid class name');
    if not FileExists(Folder + PathDelim + Result.UnitName + '.pas') then
      raise EMagisterError.Create(Folder + ' has no ' + Result.UnitName + '.pas (unit= in ' +
        MuseManifestName + ')');
    Needs := TStringList.Create;
    try
      Needs.CommaText := Result.Requires;
      for I := 0 to Needs.Count - 1 do
        if (Needs[I] <> '') and not ValidMuseName(Needs[I]) then
          raise EMagisterError.Create(FileName + ': requires= holds a bad muse name "' +
            Needs[I] + '"');
    finally
      Needs.Free;
    end;
  except
    Result.Free;
    raise;
  end;
end;

function CompareMuses(A, B: Pointer): Integer;
begin
  Result := CompareText(TMuseInfo(A).Name, TMuseInfo(B).Name);
end;

{ Every muse folder under muses, sorted by name. AList owns the infos. Raises
  EMagisterError for a folder with a broken manifest. }
procedure ScanMuses(AList: TList);
var
  SR: TSearchRec;
  Root: string;
begin
  Root := MusesPath;
  if FindFirst(Root + PathDelim + '*', faDirectory, SR) = 0 then
  try
    repeat
      if ((SR.Attr and faDirectory) <> 0) and (SR.Name <> '.') and (SR.Name <> '..') and
         FileExists(Root + PathDelim + SR.Name + PathDelim + MuseManifestName) then
        AList.Add(ReadMuseManifest(Root + PathDelim + SR.Name, True));
    until FindNext(SR) <> 0;
  finally
    SysUtils.FindClose(SR);
  end;
  AList.Sort(CompareMuses);
end;

procedure FreeMuseList(AList: TList);
var
  I: Integer;
begin
  for I := 0 to AList.Count - 1 do TMuseInfo(AList[I]).Free;
  AList.Free;
end;

{ Unit search path entries for the muses: the folder with Muses.pas and each muse folder. }
function MuseUnitPaths: string;
var
  SR: TSearchRec;
  Root: string;
begin
  Result := '';
  Root := MusesPath;
  if not DirectoryExists(Root) then Exit;
  Result := Root;
  if FindFirst(Root + PathDelim + '*', faDirectory, SR) = 0 then
  try
    repeat
      if ((SR.Attr and faDirectory) <> 0) and (SR.Name <> '.') and (SR.Name <> '..') then
        Result := Result + ';' + Root + PathDelim + SR.Name;
    until FindNext(SR) <> 0;
  finally
    SysUtils.FindClose(SR);
  end;
end;

{ The --dcc option shared by build and serve. }
function TakeBuildOption(const AFlag, AValue: string; var ADcc: string): Boolean;
begin
  Result := (AFlag = '--dcc') and (AValue <> '');
  if Result then ADcc := ExpandFileName(AValue);
end;

{ Compiles the project in the current directory. ALog gets the compiler's output. }
function BuildProject(const ACmd, ADcc: string; AOut, ALog: TStrings;
  var Info: TProjectInfo): Integer;
var
  S: TBuildSettings;
  Dcc, Dpr: string;
  Code: Cardinal;
begin
  Result := 1;
  if not ReadProject(ACmd, AOut, Info) then Exit;
  Dcc := ADcc;
  if Dcc = '' then
  begin
    Dcc := FindDelphi7Compiler;
    if Dcc = '' then Dcc := 'dcc32';
  end;

  Dpr := Info.App + '.dpr';
  if not FileExists(ExpandFileName(Dpr)) then
  begin
    AOut.Add(ACmd + ': ' + Dpr + ' not found in ' + GetCurrentDir);
    Exit;
  end;
  S.Compiler := Dcc;
  S.ProjectFile := Dpr;
  S.OutputDir := 'build';
  S.UnitPaths := ExpandFileName(Info.CastaliaDir);
  if not FileExists(S.UnitPaths + '\Castalia.inc') then
  begin
    AOut.Add(ACmd + ': castalia=' + Info.CastaliaDir + ' does not hold Castalia.inc.');
    Exit;
  end;
  if Info.ExtraUnits <> '' then S.UnitPaths := S.UnitPaths + ';' + Info.ExtraUnits;
  if MuseUnitPaths <> '' then S.UnitPaths := S.UnitPaths + ';' + MuseUnitPaths;
  if DefaultUnitPaths <> '' then S.UnitPaths := S.UnitPaths + ';' + DefaultUnitPaths;
  S.IncludePaths := ExpandFileName(Info.CastaliaDir);   // muses may include Castalia.inc
  if DefaultIncludePaths <> '' then S.IncludePaths := S.IncludePaths + ';' + DefaultIncludePaths;
  if Info.ExtraInclude <> '' then
  begin
    if S.IncludePaths <> '' then S.IncludePaths := S.IncludePaths + ';';
    S.IncludePaths := S.IncludePaths + Info.ExtraInclude;
  end;

  ForceDirectories(ExpandFileName(S.OutputDir));
  try
    Code := RunCaptured(BuildCommandLine(S), ALog);
  except
    on E: EMagisterError do
    begin
      AOut.Add(ACmd + ': ' + E.Message);
      if Dcc = 'dcc32' then AOut.Add('Delphi 7 was not found and dcc32 is not on PATH; use --dcc=.');
      Exit;
    end;
  end;
  if Code = 0 then Result := 0
  else if GetEnvironmentVariable('COMPONENTES') = '' then
    ALog.Add('Hint: COMPONENTES is not set, so Indy and json4delphi were not on the ' +
      'search path (see CLAUDE.md), or list their folders under [paths] in ' + ProjectFileName + '.');
end;

function CmdBuild(AArgs, AOut: TStrings): Integer;
var
  I: Integer;
  Flag, Value, Dcc: string;
  Log: TStringList;
  Info: TProjectInfo;
begin
  Result := 2;
  Dcc := '';
  for I := 0 to AArgs.Count - 1 do
    if not (SplitFlag(AArgs[I], Flag, Value) and TakeBuildOption(Flag, Value, Dcc)) then
    begin
      AOut.Add('build: unknown or unexpected argument "' + AArgs[I] + '"');
      Exit;
    end;
  Log := TStringList.Create;
  try
    Result := BuildProject('build', Dcc, AOut, Log, Info);
    AOut.AddStrings(Log);
    if Result = 0 then
    begin
      AOut.Add('');
      AOut.Add('Built build\' + Info.App + '.exe');
    end;
  finally
    Log.Free;
  end;
end;

{ Runs ACmdLine in the current directory sharing this console; returns its exit code. }
function RunInherited(const ACmdLine: string): Cardinal;
var
  SI: TStartupInfo;
  PI: TProcessInformation;
  Cmd: string;
begin
  FillChar(SI, SizeOf(SI), 0);
  SI.cb := SizeOf(SI);
  Cmd := ACmdLine;
  UniqueString(Cmd);
  if not CreateProcess(nil, PChar(Cmd), nil, nil, False, 0, nil, nil, SI, PI) then
    raise EMagisterError.Create('cannot start ' + ACmdLine + ': ' + SysErrorMessage(GetLastError));
  try
    WaitForSingleObject(PI.hProcess, INFINITE);
    Result := 0;
    GetExitCodeProcess(PI.hProcess, Result);
  finally
    CloseHandle(PI.hThread);
    CloseHandle(PI.hProcess);
  end;
end;

function CmdServe(AArgs, AOut: TStrings): Integer;
var
  I: Integer;
  Flag, Value, Dcc, Port, Exe, IniPort: string;
  NoBuild: Boolean;
  Log: TStringList;
  Info: TProjectInfo;
  Ini: TIniFile;
  Code: Cardinal;
begin
  Result := 2;
  Dcc := '';
  Port := '';
  NoBuild := False;
  for I := 0 to AArgs.Count - 1 do
    if not SplitFlag(AArgs[I], Flag, Value) then
    begin
      AOut.Add('serve: unexpected argument "' + AArgs[I] + '"');
      Exit;
    end
    else if (Flag = '--no-build') and (Value = '') then NoBuild := True
    else if Flag = '--port' then
    begin
      if (StrToIntDef(Value, 0) < 1) or (StrToIntDef(Value, 0) > 65535) then
      begin
        AOut.Add('serve: --port needs a number from 1 to 65535');
        Exit;
      end;
      Port := IntToStr(StrToInt(Value));
    end
    else if not TakeBuildOption(Flag, Value, Dcc) then
    begin
      AOut.Add('serve: unknown or incomplete option "' + AArgs[I] + '"');
      Exit;
    end;

  Result := 1;
  Log := TStringList.Create;
  try
    if NoBuild then
    begin
      if not ReadProject('serve', AOut, Info) then Exit;
    end
    else if BuildProject('serve', Dcc, AOut, Log, Info) <> 0 then
    begin
      AOut.AddStrings(Log);
      Exit;
    end;
  finally
    Log.Free;
  end;

  Exe := ExpandFileName('build\' + Info.App + '.exe');
  if not FileExists(Exe) then
  begin
    AOut.Add('serve: ' + Exe + ' does not exist (drop --no-build, or run "magister build").');
    Exit;
  end;
  if Port <> '' then SetEnvironmentVariable('CASTALIA_APP_PORT', PChar(Port))
  else
  begin
    Port := GetEnvironmentVariable('CASTALIA_APP_PORT');
    if Port = '' then
    begin
      Ini := TIniFile.Create(ExpandFileName(LowerCase(Info.App) + '.ini'));
      try
        IniPort := Ini.ReadString('app', 'port', '8080');
      finally
        Ini.Free;
      end;
      Port := IniPort;
    end;
  end;
  WriteLn('Serving ', Info.App, ' (http://localhost:', Port, ' if the app uses the starter settings). ' +
    'Press Enter or Ctrl+C to stop.');
  try
    Code := RunInherited('"' + Exe + '"');
  except
    on E: EMagisterError do
    begin
      AOut.Add('serve: ' + E.Message);
      Exit;
    end;
  end;
  if Code = 0 then Result := 0
  else
  begin
    AOut.Add('serve: ' + Info.App + '.exe exited with code ' + IntToStr(Code));
    Result := 1;
  end;
end;

function CmdRouteList(AArgs, AOut: TStrings): Integer;
var
  Exe: string;
  Raw, Table: TStringList;
  ExitCode: Cardinal;
begin
  Result := 2;
  if AArgs.Count > 1 then
  begin
    AOut.Add('route:list: unexpected argument "' + AArgs[1] + '"');
    Exit;
  end;
  if (AArgs.Count = 1) and IsFlag(AArgs[0]) then
  begin
    AOut.Add('route:list: unknown option "' + AArgs[0] + '"');
    Exit;
  end;
  Result := 1;
  if AArgs.Count = 1 then Exe := ExpandFileName(AArgs[0])
  else Exe := FindAppExe('route:list', AOut);
  if Exe = '' then Exit;
  if not FileExists(Exe) then
  begin
    AOut.Add('route:list: ' + Exe + ' does not exist (build the app first).');
    Exit;
  end;

  Raw := TStringList.Create;
  Table := TStringList.Create;
  try
    try
      ExitCode := RunCaptured('"' + Exe + '" -castalia-routes', Raw);
    except
      on E: EMagisterError do
      begin
        AOut.Add('route:list: ' + E.Message);
        Exit;
      end;
    end;
    if ExtractRouteTable(Raw, Table) then
    begin
      AOut.AddStrings(Table);
      Result := 0;
    end
    else
    begin
      AOut.Add('route:list: ' + ExtractFileName(Exe) + ' did not print a route table (exit code ' +
        IntToStr(ExitCode) + ').');
      AOut.Add('Add this after the routes are registered and before App.Start:');
      AOut.Add('  if RunRouteListCommand(App.Router) then Exit;   // unit CastaliaRouteList');
      if Raw.Count > 0 then
      begin
        AOut.Add('');
        AOut.Add('The app printed:');
        AOut.AddStrings(Raw);
      end;
    end;
  finally
    Table.Free;
    Raw.Free;
  end;
end;

function CmdMakeMigration(AArgs, AOut: TStrings): Integer;
begin
  Result := MakeUnit('make:migration', ukMigration, AArgs, AOut);
end;

function IsPlainName(const S: string): Boolean;
var
  I: Integer;
begin
  Result := S <> '';
  for I := 1 to Length(S) do
    if not (S[I] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) then Result := False;
end;

{ Runs the app with ASwitch and relays its output; AArgs holds at most the app path
  (and --steps=N when ASteps is allowed). }
function RunAppSwitch(const ACmd, ASwitch, AOption: string;
  AArgs, AOut: TStrings): Integer;
var
  I: Integer;
  Flag, Value, Exe, Switch: string;
  Raw: TStringList;
  Code: Cardinal;
begin
  Result := 2;
  Exe := '';
  Switch := ASwitch;
  for I := 0 to AArgs.Count - 1 do
    if SplitFlag(AArgs[I], Flag, Value) then
    begin
      if (AOption <> '') and (Flag = AOption) and
         ((AOption = '--steps') and (StrToIntDef(Value, 0) > 0) or
          (AOption = '--class') and IsPlainName(Value)) then
        Switch := ASwitch + '=' + Value
      else
      begin
        AOut.Add(ACmd + ': unknown or incomplete option "' + AArgs[I] + '"');
        Exit;
      end;
    end
    else if Exe = '' then Exe := ExpandFileName(AArgs[I])
    else
    begin
      AOut.Add(ACmd + ': unexpected argument "' + AArgs[I] + '"');
      Exit;
    end;
  Result := 1;
  if Exe = '' then Exe := FindAppExe(ACmd, AOut);
  if Exe = '' then Exit;
  if not FileExists(Exe) then
  begin
    AOut.Add(ACmd + ': ' + Exe + ' does not exist (build the app first).');
    Exit;
  end;
  Raw := TStringList.Create;
  try
    try
      Code := RunCaptured('"' + Exe + '" -' + Switch, Raw);
    except
      on E: EMagisterError do
      begin
        AOut.Add(ACmd + ': ' + E.Message);
        Exit;
      end;
    end;
    AOut.AddStrings(Raw);
    if Code = 0 then Result := 0
    else
    begin
      Result := 1;
      if Raw.Count = 0 then
      begin
        AOut.Add(ACmd + ': ' + ExtractFileName(Exe) + ' failed (exit code ' + IntToStr(Code) + ').');
        if Pos('db:', ACmd) = 1 then
        begin
          AOut.Add('Add this after the seeders are registered and before App.Start:');
          AOut.Add('  if RunSeedCommand(Seeds) then Exit;   // unit CastaliaSeed');
        end
        else
        begin
          AOut.Add('Add this after the migrations are registered and before App.Start:');
          AOut.Add('  if RunMigrationCommand(Migrator) then Exit;   // unit CastaliaMigrate');
        end;
      end;
    end;
  finally
    Raw.Free;
  end;
end;

function CmdMigrate(AArgs, AOut: TStrings): Integer;
begin
  Result := RunAppSwitch('migrate', 'castalia-migrate', '', AArgs, AOut);
end;

function CmdMigrateRollback(AArgs, AOut: TStrings): Integer;
begin
  Result := RunAppSwitch('migrate:rollback', 'castalia-migrate-rollback', '--steps', AArgs, AOut);
end;

function CmdMigrateStatus(AArgs, AOut: TStrings): Integer;
begin
  Result := RunAppSwitch('migrate:status', 'castalia-migrate-status', '', AArgs, AOut)
end;

function CmdMakeSeeder(AArgs, AOut: TStrings): Integer;
begin
  Result := MakeUnit('make:seeder', ukSeeder, AArgs, AOut);
end;

function CmdDbSeed(AArgs, AOut: TStrings): Integer;
begin
  Result := RunAppSwitch('db:seed', 'castalia-seed', '--class', AArgs, AOut);
end;

{ ---- muse commands ------------------------------------------------------------------ }

{ Rewrites muses/Muses.pas from the folders now under muses; returns them (caller frees). }
function WriteMusesUnit(AOut: TStrings): TList;
var
  Units, Classes: TStringList;
  I: Integer;
  Info: TMuseInfo;
begin
  Result := TList.Create;
  try
    ScanMuses(Result);
    Units := TStringList.Create;
    Classes := TStringList.Create;
    try
      for I := 0 to Result.Count - 1 do
      begin
        Info := TMuseInfo(Result[I]);
        Units.Add(Info.UnitName);
        Classes.Add(Info.ClassName);
      end;
      ForceDirectories(MusesPath);
      WriteTextFile(MusesPath + PathDelim + MusesUnitFileName, MusesUnitSource(Units, Classes));
    finally
      Classes.Free;
      Units.Free;
    end;
    if Result.Count = 1 then
      AOut.Add('wrote ' + MusesDir + PathDelim + MusesUnitFileName + ' (1 muse)')
    else
      AOut.Add('wrote ' + MusesDir + PathDelim + MusesUnitFileName + ' (' +
        IntToStr(Result.Count) + ' muses)');
  except
    FreeMuseList(Result);
    raise;
  end;
end;

{ Tells the user what the program needs once, when it does not call LoadMuses yet. }
procedure HintLoadMuses(const AApp: string; AOut: TStrings);
var
  L: TStringList;
  FileName: string;
begin
  FileName := ExpandFileName(AApp + '.dpr');
  if not FileExists(FileName) then Exit;
  L := TStringList.Create;
  try
    L.LoadFromFile(FileName);
    if Pos('LoadMuses(', L.Text) = 0 then
    begin
      AOut.Add('');
      AOut.Add(AApp + '.dpr does not load muses yet: add Muses to its uses clause and call');
      AOut.Add('  LoadMuses(App, Config);');
      AOut.Add('after your routes and before App.Start (before RunRouteListCommand too).');
    end;
  finally
    L.Free;
  end;
end;

procedure DeleteTree(const ADir: string);
var
  SR: TSearchRec;
  Dir: string;
begin
  Dir := IncludeTrailingPathDelimiter(ADir);
  if FindFirst(Dir + '*', faAnyFile, SR) = 0 then
  try
    repeat
      if (SR.Name = '.') or (SR.Name = '..') then Continue;
      if (SR.Attr and faDirectory) <> 0 then
        DeleteTree(Dir + SR.Name)
      else
      begin
        SysUtils.FileSetAttr(Dir + SR.Name, 0);
        SysUtils.DeleteFile(Dir + SR.Name);
      end;
    until FindNext(SR) <> 0;
  finally
    SysUtils.FindClose(SR);
  end;
  RemoveDir(ExcludeTrailingPathDelimiter(ADir));
end;

{ Copies a folder (files and sub folders, not names that start with a dot). }
procedure CopyTree(const ASrc, ADst: string);
var
  SR: TSearchRec;
  S, D: string;
begin
  S := IncludeTrailingPathDelimiter(ASrc);
  D := IncludeTrailingPathDelimiter(ADst);
  if not ForceDirectories(D) then raise EMagisterError.Create('cannot create ' + D);
  if FindFirst(S + '*', faAnyFile, SR) = 0 then
  try
    repeat
      if SR.Name[1] = '.' then Continue;
      if (SR.Attr and faDirectory) <> 0 then
        CopyTree(S + SR.Name, D + SR.Name)
      else if not Windows.CopyFile(PChar(S + SR.Name), PChar(D + SR.Name), False) then
        raise EMagisterError.Create('cannot copy ' + S + SR.Name + ': ' +
          SysErrorMessage(GetLastError));
    until FindNext(SR) <> 0;
  finally
    SysUtils.FindClose(SR);
  end;
end;

function CmdMuseSync(AArgs, AOut: TStrings): Integer;
var
  Info: TProjectInfo;
  List: TList;
begin
  Result := 2;
  if AArgs.Count > 0 then
  begin
    AOut.Add('muse:sync: unexpected argument "' + AArgs[0] + '"');
    Exit;
  end;
  Result := 1;
  if not ReadProject('muse:sync', AOut, Info) then Exit;
  try
    List := WriteMusesUnit(AOut);
    FreeMuseList(List);
    HintLoadMuses(Info.App, AOut);
    Result := 0;
  except
    on E: EMagisterError do AOut.Add('muse:sync: ' + E.Message);
  end;
end;

{ Muses that AMuse requires and that are not in AList. }
function MissingRequirements(AList: TList; AMuse: TMuseInfo): string;
var
  Needs: TStringList;
  I, J: Integer;
  Found: Boolean;
begin
  Result := '';
  Needs := TStringList.Create;
  try
    Needs.CommaText := AMuse.Requires;
    for I := 0 to Needs.Count - 1 do
    begin
      if Needs[I] = '' then Continue;
      Found := False;
      for J := 0 to AList.Count - 1 do
        if SameText(TMuseInfo(AList[J]).Name, Needs[I]) then Found := True;
      if not Found then
      begin
        if Result <> '' then Result := Result + ', ';
        Result := Result + Needs[I];
      end;
    end;
  finally
    Needs.Free;
  end;
end;

function CmdMuseList(AArgs, AOut: TStrings): Integer;
var
  Info: TProjectInfo;
  List: TList;
  I: Integer;
  M: TMuseInfo;
  Line, Missing: string;
begin
  Result := 2;
  if AArgs.Count > 0 then
  begin
    AOut.Add('muse:list: unexpected argument "' + AArgs[0] + '"');
    Exit;
  end;
  Result := 1;
  if not ReadProject('muse:list', AOut, Info) then Exit;
  List := TList.Create;
  try
    try
      ScanMuses(List);
    except
      on E: EMagisterError do
      begin
        AOut.Add('muse:list: ' + E.Message);
        Exit;
      end;
    end;
    if List.Count = 0 then
      AOut.Add('No muses installed (' + MusesDir + PathDelim + '). See make:muse and muse:install.')
    else
      for I := 0 to List.Count - 1 do
      begin
        M := TMuseInfo(List[I]);
        Line := M.Name;
        if M.Version <> '' then Line := Line + ' ' + M.Version;
        if M.Description <> '' then Line := Line + '  ' + M.Description;
        Missing := MissingRequirements(List, M);
        if Missing <> '' then Line := Line + '  [MISSING: ' + Missing + ']'
        else if M.Requires <> '' then Line := Line + '  [requires ' + M.Requires + ']';
        AOut.Add(Line);
      end;
    Result := 0;
  finally
    FreeMuseList(List);
  end;
end;

{ muse:install <folder> [--force]: copies a muse folder (with muse.ini) into muses and
  rewrites Muses.pas. }
function CmdMuseInstall(AArgs, AOut: TStrings): Integer;
var
  I: Integer;
  Flag, Value, Src, Dst: string;
  Force: Boolean;
  Info: TProjectInfo;
  M: TMuseInfo;
  List: TList;
begin
  Result := 2;
  Src := '';
  Force := False;
  for I := 0 to AArgs.Count - 1 do
    if SplitFlag(AArgs[I], Flag, Value) then
    begin
      if (Flag = '--force') and (Value = '') then Force := True
      else
      begin
        AOut.Add('muse:install: unknown or incomplete option "' + AArgs[I] + '"');
        Exit;
      end;
    end
    else if Src = '' then Src := AArgs[I]
    else
    begin
      AOut.Add('muse:install: unexpected argument "' + AArgs[I] + '"');
      Exit;
    end;
  if Src = '' then
  begin
    AOut.Add('Usage: magister muse:install <folder with muse.ini> [--force]');
    Exit;
  end;
  Result := 1;
  if not ReadProject('muse:install', AOut, Info) then Exit;
  try
    M := ReadMuseManifest(Src, False);
    try
      Dst := MusesPath + PathDelim + M.Name;
      if SameText(ExcludeTrailingPathDelimiter(M.Folder), Dst) then
      begin
        AOut.Add('muse:install: ' + M.Name + ' is already in ' + MusesDir + PathDelim +
          ' (use muse:sync to refresh Muses.pas)');
        Exit;
      end;
      if DirectoryExists(Dst) then
      begin
        if not Force then
        begin
          AOut.Add('muse:install: ' + Dst + ' already exists (use --force to replace it).');
          Exit;
        end;
        DeleteTree(Dst);
      end;
      CopyTree(M.Folder, Dst);
      AOut.Add('installed ' + M.Name + ' ' + M.Version + ' into ' + MusesDir + PathDelim + M.Name);
    finally
      M.Free;
    end;
    List := WriteMusesUnit(AOut);
    FreeMuseList(List);
    HintLoadMuses(Info.App, AOut);
    Result := 0;
  except
    on E: EMagisterError do AOut.Add('muse:install: ' + E.Message);
  end;
end;

{ muse:remove <name>: deletes muses/<name> and rewrites Muses.pas. }
function CmdMuseRemove(AArgs, AOut: TStrings): Integer;
var
  Info: TProjectInfo;
  List: TList;
  I: Integer;
  Name, Dst, Users: string;
  Needs: TStringList;
  J: Integer;
begin
  Result := 2;
  if AArgs.Count <> 1 then
  begin
    AOut.Add('Usage: magister muse:remove <name>');
    Exit;
  end;
  Name := AArgs[0];
  if not ValidMuseName(Name) then
  begin
    AOut.Add('muse:remove: "' + Name + '" is not a muse name');
    Exit;
  end;
  Result := 1;
  if not ReadProject('muse:remove', AOut, Info) then Exit;
  Dst := MusesPath + PathDelim + Name;
  if not FileExists(Dst + PathDelim + MuseManifestName) then
  begin
    AOut.Add('muse:remove: no muse named ' + Name + ' is installed.');
    Exit;
  end;
  try
    { warn about muses that need it }
    Users := '';
    List := TList.Create;
    Needs := TStringList.Create;
    try
      ScanMuses(List);
      for I := 0 to List.Count - 1 do
      begin
        if SameText(TMuseInfo(List[I]).Name, Name) then Continue;
        Needs.CommaText := TMuseInfo(List[I]).Requires;
        for J := 0 to Needs.Count - 1 do
          if SameText(Needs[J], Name) then
          begin
            if Users <> '' then Users := Users + ', ';
            Users := Users + TMuseInfo(List[I]).Name;
          end;
      end;
    finally
      Needs.Free;
      FreeMuseList(List);
    end;
    DeleteTree(Dst);
    AOut.Add('removed ' + Name);
    List := WriteMusesUnit(AOut);
    FreeMuseList(List);
    if Users <> '' then
      AOut.Add('Warning: ' + Users + ' still requires ' + Name + ' and will fail to load.');
    Result := 0;
  except
    on E: EMagisterError do AOut.Add('muse:remove: ' + E.Message);
  end;
end;

{ make:muse <Name> [--force]: muses/<name>/muse.ini and <Name>Muse.pas, then Muses.pas. }
function CmdMakeMuse(AArgs, AOut: TStrings): Integer;
var
  I: Integer;
  Flag, Value, Name, Base, Dir: string;
  Force: Boolean;
  Info: TProjectInfo;
  List: TList;
begin
  Result := 2;
  Name := '';
  Force := False;
  for I := 0 to AArgs.Count - 1 do
    if SplitFlag(AArgs[I], Flag, Value) then
    begin
      if (Flag = '--force') and (Value = '') then Force := True
      else
      begin
        AOut.Add('make:muse: unknown or incomplete option "' + AArgs[I] + '"');
        Exit;
      end;
    end
    else if Name = '' then Name := AArgs[I]
    else
    begin
      AOut.Add('make:muse: unexpected argument "' + AArgs[I] + '"');
      Exit;
    end;
  if Name = '' then
  begin
    AOut.Add('make:muse: a muse name is required, e.g. magister make:muse Mailer');
    Exit;
  end;
  Result := 1;
  try
    Base := MuseBaseName(Name);
    if not ValidMuseName(MuseName(Base)) then
      raise EMagisterError.Create('"' + Name + '" gives the muse name "' + MuseName(Base) +
        '", which is too long (50 characters at most)');
    if not ReadProject('make:muse', AOut, Info) then Exit;
    Dir := MusesPath + PathDelim + MuseName(Base);
    if FileExists(Dir + PathDelim + MuseManifestName) and not Force then
    begin
      AOut.Add('make:muse: ' + Dir + ' already exists (use --force to overwrite its files).');
      Exit;
    end;
    if not ForceDirectories(Dir) then
    begin
      AOut.Add('make:muse: cannot create ' + Dir);
      Exit;
    end;
    WriteTextFile(Dir + PathDelim + MuseManifestName, MuseManifestSource(Base));
    WriteTextFile(Dir + PathDelim + MuseUnitName(Base) + '.pas', MuseSource(Base));
    AOut.Add('created ' + Dir + PathDelim + MuseManifestName);
    AOut.Add('created ' + Dir + PathDelim + MuseUnitName(Base) + '.pas');
    List := WriteMusesUnit(AOut);
    FreeMuseList(List);
    HintLoadMuses(Info.App, AOut);
    Result := 0;
  except
    on E: EMagisterError do AOut.Add('make:muse: ' + E.Message);
  end;
end;

function RunCommand(AArgs, AOut: TStrings): Integer;
var
  Cmd: string;
  Rest: TStringList;
begin
  if (AArgs.Count = 0) or SameText(AArgs[0], 'help') or SameText(AArgs[0], '--help') or
     SameText(AArgs[0], '-h') then
  begin
    Usage(AOut);
    Result := 0;
    Exit;
  end;
  if SameText(AArgs[0], 'version') or SameText(AArgs[0], '--version') or
     SameText(AArgs[0], '-v') then
  begin
    AOut.Add('Castalia ' + CastaliaRelease);
    Result := 0;
    Exit;
  end;
  Cmd := LowerCase(AArgs[0]);
  Rest := TStringList.Create;
  try
    while Rest.Count < AArgs.Count - 1 do Rest.Add(AArgs[Rest.Count + 1]);
    if Cmd = 'new' then Result := CmdNew(Rest, AOut)
    else if Cmd = 'build' then Result := CmdBuild(Rest, AOut)
    else if Cmd = 'serve' then Result := CmdServe(Rest, AOut)
    else if Cmd = 'make:controller' then Result := CmdMakeController(Rest, AOut)
    else if Cmd = 'make:middleware' then Result := CmdMakeMiddleware(Rest, AOut)
    else if Cmd = 'make:model' then Result := CmdMakeModel(Rest, AOut)
    else if Cmd = 'make:migration' then Result := CmdMakeMigration(Rest, AOut)
    else if Cmd = 'migrate' then Result := CmdMigrate(Rest, AOut)
    else if Cmd = 'migrate:rollback' then Result := CmdMigrateRollback(Rest, AOut)
    else if Cmd = 'migrate:status' then Result := CmdMigrateStatus(Rest, AOut)
    else if Cmd = 'make:seeder' then Result := CmdMakeSeeder(Rest, AOut)
    else if Cmd = 'db:seed' then Result := CmdDbSeed(Rest, AOut)
    else if Cmd = 'route:list' then Result := CmdRouteList(Rest, AOut)
    else if Cmd = 'make:muse' then Result := CmdMakeMuse(Rest, AOut)
    else if Cmd = 'muse:install' then Result := CmdMuseInstall(Rest, AOut)
    else if Cmd = 'muse:remove' then Result := CmdMuseRemove(Rest, AOut)
    else if Cmd = 'muse:list' then Result := CmdMuseList(Rest, AOut)
    else if Cmd = 'muse:sync' then Result := CmdMuseSync(Rest, AOut)
    else
    begin
      AOut.Add('Unknown command "' + AArgs[0] + '".');
      AOut.Add('');
      Usage(AOut);
      Result := 2;
    end;
  finally
    Rest.Free;
  end;
end;

end.
