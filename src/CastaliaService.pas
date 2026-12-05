unit CastaliaService;

{$I Castalia.inc}

{ Runs an app as a console program or as a Windows Service, from one executable.

    Host := TCastaliaServiceHost.Create('MyApp', 'My Castalia app', Start, Stop);
    ExitCode := Host.Run;

  Start and Stop are your procedures (create the app and call App.Start / App.Stop).

  What Run does, by the first command-line argument:

    (none)        Under the Service Control Manager: run as the service. Started
                  from a console or Explorer: run in the console until Ctrl+C.
    -console      Run in the console, never as a service.
    -install      Register the service (needs an elevated prompt): automatic start,
                  account NT AUTHORITY\\LocalService, command line = this exe plus
                  Arguments. Change the account with "sc config <name> obj= ...".
    -uninstall    Remove the service (stop it first).
    -help         Print these options.

  Any other argument (a port number, a config path) is left to your program: Run
  treats it like no argument. "--install" and "/install" work too.

  As a service the working directory becomes the exe's folder (the SCM starts services
  in System32), so relative paths like the ini file or sessions folder keep working.
  A service has no console: log to a file. If Start raises, the service reports a
  failed start (error 1066) and stops.

  Windows only. Pure RTL, no Indy: it knows nothing about TCastaliaApp. }

interface

uses
  Windows, WinSvc, SysUtils;

type
  TCastaliaServiceProc = procedure of object;

  TServiceCommand = (scRun, scInstall, scUninstall, scConsole, scHelp);

  TCastaliaServiceHost = class
  private
    FName: string;
    FDisplayName: string;
    FArguments: string;
    FOnStart: TCastaliaServiceProc;
    FOnStop: TCastaliaServiceProc;
    FStopEvent: THandle;
    FStatusHandle: SERVICE_STATUS_HANDLE;
    FState: DWORD;
    FLogFile: string;
    FLogLock: TRTLCriticalSection;
    procedure ReportStatus(AState, AExitCode, ACheckPoint, AWaitHint: DWORD);
    procedure ServiceMain;
    procedure Control(ACode: DWORD);
    function RunConsole: Integer;
    function RunService: Integer;
    function Install: Integer;
    function Uninstall: Integer;
    procedure PrintHelp;
    procedure Log(const AText: string);
  public
    { AName is the service's short name (letters, digits, no spaces: "net start Name"). }
    constructor Create(const AName, ADisplayName: string;
      AOnStart, AOnStop: TCastaliaServiceProc);
    destructor Destroy; override;
    { Does what the command line says (see above); returns the process exit code. }
    function Run: Integer;
    { Extra command-line text written after the exe path by -install. }
    property Arguments: string read FArguments write FArguments;
    property Name: string read FName;
    { Where service mode writes its progress (a service has no console). Default:
      C:\Windows\Temp\<Name>.service.log. '' turns it off. }
    property LogFile: string read FLogFile write FLogFile;
  end;

{ The command an argument stands for: '-install', '--install' and '/install' (case
  does not matter) give scInstall, and so on; anything else gives scRun. }
function ParseServiceCommand(const AArg: string): TServiceCommand;

implementation

const
  { not declared by Delphi 7's Windows unit }
  ERROR_FAILED_SERVICE_CONTROLLER_CONNECT = 1063;

var
  { The service callbacks are plain procedures: they find the host here. A process
    runs one service host. }
  GHost: TCastaliaServiceHost = nil;

function ParseServiceCommand(const AArg: string): TServiceCommand;
var
  S: string;
begin
  Result := scRun;
  S := LowerCase(Trim(AArg));
  if (S = '') or not (S[1] in ['-', '/']) then Exit;
  Delete(S, 1, 1);
  if (S <> '') and (S[1] = '-') then Delete(S, 1, 1);
  if S = 'install' then Result := scInstall
  else if S = 'uninstall' then Result := scUninstall
  else if S = 'console' then Result := scConsole
  else if (S = 'help') or (S = 'h') or (S = '?') then Result := scHelp;
end;

procedure ServiceMainCallback(Argc: DWORD; Argv: PChar); stdcall;
begin
  if GHost <> nil then GHost.ServiceMain;
end;

procedure ServiceControlCallback(ACode: DWORD); stdcall;
begin
  if GHost <> nil then GHost.Control(ACode);
end;

function ConsoleControlCallback(ACtrlType: DWORD): BOOL; stdcall;
begin
  { Ctrl+C, Ctrl+Break, closing the window, logoff, shutdown: all mean "stop" }
  if GHost <> nil then SetEvent(GHost.FStopEvent);
  Result := True;
end;

{ TCastaliaServiceHost }

constructor TCastaliaServiceHost.Create(const AName, ADisplayName: string;
  AOnStart, AOnStop: TCastaliaServiceProc);
begin
  inherited Create;
  if Trim(AName) = '' then
    raise Exception.Create('A service needs a name');
  FName := AName;
  if ADisplayName = '' then
    FDisplayName := AName
  else
    FDisplayName := ADisplayName;
  FOnStart := AOnStart;
  FOnStop := AOnStop;
  FStopEvent := CreateEvent(nil, True, False, nil);   { manual reset }
  InitializeCriticalSection(FLogLock);
  { the Windows temp folder: any service account can write there, unlike the
    user's profile or the exe's folder }
  SetLength(FLogFile, MAX_PATH);
  SetLength(FLogFile, GetWindowsDirectory(PChar(FLogFile), MAX_PATH));
  FLogFile := IncludeTrailingPathDelimiter(FLogFile) + 'Temp' + PathDelim + FName + '.service.log';
  { Windows starts ServiceMain on a thread Delphi did not create: tell the memory
    manager to lock, as SvcMgr does }
  IsMultiThread := True;
end;

procedure TCastaliaServiceHost.Log(const AText: string);
var
  F: TextFile;
begin
  if FLogFile = '' then Exit;
  EnterCriticalSection(FLogLock);
  try
    try
      AssignFile(F, FLogFile);
      if FileExists(FLogFile) then Append(F) else Rewrite(F);
      try
        WriteLn(F, FormatDateTime('yyyy-mm-dd hh:nn:ss', Now), '  ', AText);
      finally
        CloseFile(F);
      end;
    except
      { logging must never take the service down }
    end;
  finally
    LeaveCriticalSection(FLogLock);
  end;
end;

destructor TCastaliaServiceHost.Destroy;
begin
  if GHost = Self then GHost := nil;
  CloseHandle(FStopEvent);
  DeleteCriticalSection(FLogLock);
  inherited Destroy;
end;

procedure TCastaliaServiceHost.PrintHelp;
begin
  WriteLn('Usage: ', ExtractFileName(ParamStr(0)), ' [-console | -install | -uninstall | -help]');
  WriteLn;
  WriteLn('  (none)       run as the service when started by Windows, else in the console');
  WriteLn('  -console     run in the console (Ctrl+C to stop)');
  WriteLn('  -install     register the "', FName, '" service (needs an elevated prompt)');
  WriteLn('  -uninstall   remove the service');
end;

function TCastaliaServiceHost.RunConsole: Integer;
begin
  GHost := Self;
  ResetEvent(FStopEvent);
  SetConsoleCtrlHandler(@ConsoleControlCallback, True);
  try
    if Assigned(FOnStart) then FOnStart;
    WriteLn(FDisplayName, ' running. Press Ctrl+C to stop.');
    WaitForSingleObject(FStopEvent, INFINITE);
    WriteLn('Stopping...');
    if Assigned(FOnStop) then FOnStop;
    Result := 0;
  finally
    SetConsoleCtrlHandler(@ConsoleControlCallback, False);
  end;
end;

procedure TCastaliaServiceHost.ReportStatus(AState, AExitCode, ACheckPoint,
  AWaitHint: DWORD);
var
  S: TServiceStatus;
begin
  FState := AState;
  FillChar(S, SizeOf(S), 0);
  S.dwServiceType := SERVICE_WIN32_OWN_PROCESS;
  S.dwCurrentState := AState;
  if AState = SERVICE_RUNNING then
    S.dwControlsAccepted := SERVICE_ACCEPT_STOP or SERVICE_ACCEPT_SHUTDOWN;
  if AExitCode <> 0 then
  begin
    S.dwWin32ExitCode := ERROR_SERVICE_SPECIFIC_ERROR;
    S.dwServiceSpecificExitCode := AExitCode;
  end;
  S.dwCheckPoint := ACheckPoint;
  S.dwWaitHint := AWaitHint;
  SetServiceStatus(FStatusHandle, S);
end;

procedure TCastaliaServiceHost.ServiceMain;
begin
  Log('ServiceMain entered');
  FStatusHandle := RegisterServiceCtrlHandler(PChar(FName), @ServiceControlCallback);
  if FStatusHandle = 0 then
  begin
    Log('RegisterServiceCtrlHandler failed: ' + SysErrorMessage(GetLastError));
    Exit;
  end;
  ReportStatus(SERVICE_START_PENDING, 0, 1, 15000);
  SetCurrentDirectory(PChar(ExtractFilePath(ParamStr(0))));
  Log('calling Start');
  try
    if Assigned(FOnStart) then FOnStart;
    Log('Start returned');
  except
    on E: Exception do
    begin
      Log('Start raised ' + E.ClassName + ': ' + E.Message);
      OutputDebugString(PChar(FName + ' failed to start: ' + E.Message));
      ReportStatus(SERVICE_STOPPED, 1, 0, 0);
      Exit;
    end;
  end;
  ReportStatus(SERVICE_RUNNING, 0, 0, 0);
  Log('running');
  WaitForSingleObject(FStopEvent, INFINITE);
  Log('stop requested');
  ReportStatus(SERVICE_STOP_PENDING, 0, 1, 15000);
  try
    if Assigned(FOnStop) then FOnStop;
  except
    on E: Exception do
      OutputDebugString(PChar(FName + ' failed to stop cleanly: ' + E.Message));
  end;
  ReportStatus(SERVICE_STOPPED, 0, 0, 0);
  Log('stopped');
end;

procedure TCastaliaServiceHost.Control(ACode: DWORD);
begin
  case ACode of
    SERVICE_CONTROL_STOP, SERVICE_CONTROL_SHUTDOWN:
      begin
        ReportStatus(SERVICE_STOP_PENDING, 0, 1, 15000);
        SetEvent(FStopEvent);
      end;
  else
    ReportStatus(FState, 0, 0, 0);       { INTERROGATE and anything else }
  end;
end;

function TCastaliaServiceHost.RunService: Integer;
var
  Table: array[0..1] of TServiceTableEntry;
  SvcName: string;
begin
  GHost := Self;
  ResetEvent(FStopEvent);
  SvcName := FName;
  FillChar(Table, SizeOf(Table), 0);
  Table[0].lpServiceName := PChar(SvcName);
  Table[0].lpServiceProc := @ServiceMainCallback;
  { only here, never for -install/-help: a log file created by an elevated admin
    command could not be appended to by the service account }
  Log('process started: ' + ParamStr(0) + ' ' + ParamStr(1));
  Log('connecting to the service manager');
  if StartServiceCtrlDispatcher(Table[0]) then
  begin
    Log('dispatcher returned');
    Result := 0;
  end
  else if GetLastError = ERROR_FAILED_SERVICE_CONTROLLER_CONNECT then
    Result := -1                          { not started by the SCM }
  else
  begin
    WriteLn('Cannot start as a service: ', SysErrorMessage(GetLastError));
    Result := 1;
  end;
end;

function TCastaliaServiceHost.Install: Integer;
var
  SCM, Svc: SC_HANDLE;
  Cmd: string;
  Err: DWORD;
begin
  Result := 1;
  Cmd := '"' + ParamStr(0) + '"';
  { a service started with -install would just try to install itself again }
  if (FArguments <> '') and (ParseServiceCommand(FArguments) = scRun) then
    Cmd := Cmd + ' ' + FArguments;
  SCM := OpenSCManager(nil, nil, SC_MANAGER_CREATE_SERVICE);
  if SCM = 0 then
  begin
    WriteLn('Cannot open the service manager: ', SysErrorMessage(GetLastError));
    WriteLn('Run this from an elevated (Administrator) prompt.');
    Exit;
  end;
  try
    Svc := CreateService(SCM, PChar(FName), PChar(FDisplayName), SERVICE_ALL_ACCESS,
      SERVICE_WIN32_OWN_PROCESS, SERVICE_AUTO_START, SERVICE_ERROR_NORMAL,
      PChar(Cmd), nil, nil, nil, 'NT AUTHORITY\LocalService', nil);
    if Svc = 0 then
    begin
      Err := GetLastError;
      WriteLn('Cannot create the service: ', SysErrorMessage(Err));
      Exit;
    end;
    CloseServiceHandle(Svc);
    WriteLn('Service "', FName, '" installed (automatic start).');
    WriteLn('Start it with: net start ', FName);
    Result := 0;
  finally
    CloseServiceHandle(SCM);
  end;
end;

function TCastaliaServiceHost.Uninstall: Integer;
var
  SCM, Svc: SC_HANDLE;
begin
  Result := 1;
  SCM := OpenSCManager(nil, nil, SC_MANAGER_CONNECT);
  if SCM = 0 then
  begin
    WriteLn('Cannot open the service manager: ', SysErrorMessage(GetLastError));
    Exit;
  end;
  try
    Svc := OpenService(SCM, PChar(FName), _DELETE);
    if Svc = 0 then
    begin
      WriteLn('Cannot open service "', FName, '": ', SysErrorMessage(GetLastError));
      Exit;
    end;
    try
      if DeleteService(Svc) then
      begin
        WriteLn('Service "', FName, '" removed.');
        Result := 0;
      end
      else
        WriteLn('Cannot remove the service: ', SysErrorMessage(GetLastError));
    finally
      CloseServiceHandle(Svc);
    end;
  finally
    CloseServiceHandle(SCM);
  end;
end;

function TCastaliaServiceHost.Run: Integer;
begin
  case ParseServiceCommand(ParamStr(1)) of
    scInstall: Result := Install;
    scUninstall: Result := Uninstall;
    scConsole: Result := RunConsole;
    scHelp:
      begin
        PrintHelp;
        Result := 0;
      end;
  else
    begin
      Result := RunService;
      if Result = -1 then
        Result := RunConsole;
    end;
  end;
end;

end.
