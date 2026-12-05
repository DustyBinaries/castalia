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

{ Shared by make:controller and make:middleware. }
function MakeUnit(const ACmd: string; AMiddleware: Boolean; AArgs, AOut: TStrings): Integer;
var
  I: Integer;
  Name, Flag, Value, Dir, Base, FileName, Kind, UnitName, Source, Hint: string;
  Resource, Force: Boolean;
  Lines: TStringList;
begin
  Result := 2;
  if AMiddleware then Kind := 'middleware' else Kind := 'controller';
  Name := '';
  Dir := '';
  Resource := False;
  Force := False;
  for I := 0 to AArgs.Count - 1 do
    if SplitFlag(AArgs[I], Flag, Value) then
    begin
      if ((Flag = '--resource') or (Flag = '-r')) and not AMiddleware then Resource := True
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
    if AMiddleware then Base := MiddlewareBaseName(Name)
    else Base := ControllerBaseName(Name);
  except
    on E: EMagisterError do
    begin
      AOut.Add(ACmd + ': ' + E.Message);
      Exit;
    end;
  end;
  if AMiddleware then
  begin
    UnitName := MiddlewareUnitName(Base);
    Source := MiddlewareSource(Base);
    Hint := MiddlewareRegistration(Base);
  end
  else
  begin
    UnitName := ControllerUnitName(Base);
    Source := ControllerSource(Base, Resource);
    Hint := ControllerRegistration(Base, Resource);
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
  AOut.Add('Add ' + UnitName + ' to the program''s uses clause and register it:');
  Lines := TStringList.Create;
  try
    Lines.Text := Hint;
    for I := 0 to Lines.Count - 1 do AOut.Add('  ' + Lines[I]);
  finally
    Lines.Free;
  end;
  Result := 0;
end;

function CmdMakeController(AArgs, AOut: TStrings): Integer;
begin
  Result := MakeUnit('make:controller', False, AArgs, AOut);
end;

function CmdMakeMiddleware(AArgs, AOut: TStrings): Integer;
begin
  Result := MakeUnit('make:middleware', True, AArgs, AOut);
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

function FindAppExe(AOut: TStrings): string;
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
      AOut.Add('route:list: no app given and no .exe in ' + Dir)
    else
      AOut.Add('route:list: several .exe files in ' + Dir + '; name the app: magister route:list <app.exe>');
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
  else Exe := FindAppExe(AOut);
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
