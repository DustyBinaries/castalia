unit MagisterCommands;

{ Magister commands. Each command takes its arguments (without the command name)
  and appends what it wants to say to AOut; it returns the process exit code
  (0 ok, 1 failure, 2 usage error). Nothing here writes to the console, so tests can
  drive it; Magister.dpr prints AOut. }

interface

uses
  Classes, SysUtils, Windows, MagisterGenerators;

const
  MagisterVersion = '0.1';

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
  AOut.Add('Magister ' + MagisterVersion + ' - the Castalia command line');
  AOut.Add('');
  AOut.Add('Usage: magister <command> [arguments]');
  AOut.Add('');
  AOut.Add('Commands:');
  AOut.Add('  route:list [app.exe]            list the routes an app registers');
  AOut.Add('  make:controller <Name> [options]  generate a controller unit');
  AOut.Add('      --resource, -r   Index/Show/Store/Update/Delete instead of just Index');
  AOut.Add('      --dir=<folder>   where to write it (default: current directory)');
  AOut.Add('      --force          overwrite an existing file');
  AOut.Add('  make:middleware <Name> [options]  generate a middleware unit (--dir, --force)');
  AOut.Add('  make:model <Name> [options]       generate a model unit (--fields=name:string,age:int, --dir, --force)');
  AOut.Add('  make:migration <name> [options]   generate a migration unit (--dir, --force)');
  AOut.Add('  make:seeder <Name> [options]      generate a seeder unit (--dir, --force)');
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
  Cmd := LowerCase(AArgs[0]);
  Rest := TStringList.Create;
  try
    while Rest.Count < AArgs.Count - 1 do Rest.Add(AArgs[Rest.Count + 1]);
    if Cmd = 'make:controller' then Result := CmdMakeController(Rest, AOut)
    else if Cmd = 'make:middleware' then Result := CmdMakeMiddleware(Rest, AOut)
    else if Cmd = 'make:model' then Result := CmdMakeModel(Rest, AOut)
    else if Cmd = 'make:migration' then Result := CmdMakeMigration(Rest, AOut)
    else if Cmd = 'migrate' then Result := CmdMigrate(Rest, AOut)
    else if Cmd = 'migrate:rollback' then Result := CmdMigrateRollback(Rest, AOut)
    else if Cmd = 'migrate:status' then Result := CmdMigrateStatus(Rest, AOut)
    else if Cmd = 'make:seeder' then Result := CmdMakeSeeder(Rest, AOut)
    else if Cmd = 'db:seed' then Result := CmdDbSeed(Rest, AOut)
    else if Cmd = 'route:list' then Result := CmdRouteList(Rest, AOut)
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
