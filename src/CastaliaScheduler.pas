unit CastaliaScheduler;

{$I Castalia.inc}

{ In-process scheduler (ROADMAP phase 6, see docs/services.md): recurring tasks with
  no cron or Task Scheduler.

      Sched := TScheduler.Create;                        // IScheduler, refcounted
      Sched.Every(60, 'purge-sessions', PurgeSessions);  // procedure of object, every 60 s
      Sched.HourlyAt(15, 'sync', Sync);                  // at hh:15
      Sched.DailyAt(3, 30, 'report', Report);            // at 03:30 local time
      Sched.Start;                                       // one worker thread
      ...
      Sched.Stop;                                        // waits for the running task

  Time model: Tick(ANow) runs whatever is due at ANow and reschedules it from ANow;
  the worker thread just calls Tick about once a second, so tests drive Tick with a
  fake time and never sleep. After a pause (sleep, a long task) a task runs once, it
  does not replay the slots it missed. Every(n) first runs n seconds after it was added.
  Tasks run one after the other on the worker thread: a long task delays the others.
  A task that is already running (a manual Run from another thread) is skipped, not
  stacked: its next slot just moves on.

  A task that raises does not stop the scheduler: the message goes to OnError and, if
  Events is set, 'scheduler.failed' fires (payload 'name: ClassName: message');
  'scheduler.ran' fires (payload name) after each success.

  Tasks do not run inside a request, so there is no request scope: a task that needs
  the container or the database makes its own and frees it,
      Scope := TCastaliaScope.Create(Container);
      try Db := Database(Scope); ... finally Scope.Free; end;
  State is in memory and per process: two instances of an app both run the tasks. }

interface

uses
  SysUtils, Classes, SyncObjs, CastaliaStrings, CastaliaEvents;

type
  ESchedulerError = class(Exception);

  TScheduledProc = procedure of object;
  TSchedulerClock = function: TDateTime of object;
  TSchedulerErrorProc = procedure(const ATask, AMessage: TCString) of object;

  IScheduler = interface
    ['{B4D2E6A1-0C57-4F38-8A9D-3E61F7C25B90}']
    { Names: letters, digits and "_-.:", 1..100, unique ignoring case. A bad name or
      time raises ESchedulerError. }
    procedure Every(ASeconds: Integer; const AName: TCString; AProc: TScheduledProc);
    procedure HourlyAt(AMinute: Integer; const AName: TCString; AProc: TScheduledProc);
    procedure DailyAt(AHour, AMinute: Integer; const AName: TCString; AProc: TScheduledProc);
    { Unknown names are ignored. A task that is running finishes first. }
    procedure Remove(const AName: TCString);
    function Count: Integer;
    function NameAt(AIndex: Integer): TCString;
    { 'every 60s', 'hourly at :15', 'daily at 03:30'. }
    function DescribeAt(AIndex: Integer): TCString;
    function NextRunAt(AIndex: Integer): TDateTime;
    { Runs what is due at ANow; returns how many tasks ran (failed ones count). }
    function Tick(ANow: TDateTime): Integer;
    { Runs one task now, whatever its schedule, without moving its next slot.
      False when it is already running; raises for an unknown name. Failures are
      reported like scheduled ones, not raised. }
    function Run(const AName: TCString): Boolean;
    procedure Start;
    procedure Stop;
    function Started: Boolean;
    function GetOnError: TSchedulerErrorProc;
    procedure SetOnError(AValue: TSchedulerErrorProc);
    function GetEvents: IEventDispatcher;
    procedure SetEvents(const AValue: IEventDispatcher);
    function GetClock: TSchedulerClock;
    procedure SetClock(AValue: TSchedulerClock);
    property OnError: TSchedulerErrorProc read GetOnError write SetOnError;
    property Events: IEventDispatcher read GetEvents write SetEvents;
    { nil = the system clock (used by Start's worker and when a task is added). }
    property Clock: TSchedulerClock read GetClock write SetClock;
  end;

  TScheduler = class(TInterfacedObject, IScheduler)
  private
    FLock: TCriticalSection;
    FTasks: TList;                { of TScheduledTask; removed ones are freed on finish }
    FThread: TThread;
    FOnError: TSchedulerErrorProc;
    FEvents: IEventDispatcher;
    FClock: TSchedulerClock;
    function Now: TDateTime;
    function IndexOfName(const AName: string): Integer;
    procedure Add(const AName: TCString; AProc: TScheduledProc; AKind, ASeconds, AHour,
      AMinute: Integer);
    procedure Execute(ATask: TObject; const AName: string; AProc: TScheduledProc);
    procedure Report(const AName: string; AFailed: Boolean; const AText: string);
  public
    constructor Create;
    destructor Destroy; override;
    procedure Every(ASeconds: Integer; const AName: TCString; AProc: TScheduledProc);
    procedure HourlyAt(AMinute: Integer; const AName: TCString; AProc: TScheduledProc);
    procedure DailyAt(AHour, AMinute: Integer; const AName: TCString; AProc: TScheduledProc);
    procedure Remove(const AName: TCString);
    function Count: Integer;
    function NameAt(AIndex: Integer): TCString;
    function DescribeAt(AIndex: Integer): TCString;
    function NextRunAt(AIndex: Integer): TDateTime;
    function Tick(ANow: TDateTime): Integer;
    function Run(const AName: TCString): Boolean;
    procedure Start;
    procedure Stop;
    function Started: Boolean;
    function GetOnError: TSchedulerErrorProc;
    procedure SetOnError(AValue: TSchedulerErrorProc);
    function GetEvents: IEventDispatcher;
    procedure SetEvents(const AValue: IEventDispatcher);
    function GetClock: TSchedulerClock;
    procedure SetClock(AValue: TSchedulerClock);
    property OnError: TSchedulerErrorProc read GetOnError write SetOnError;
    property Events: IEventDispatcher read GetEvents write SetEvents;
    property Clock: TSchedulerClock read GetClock write SetClock;
  end;

implementation

const
  SecondsPerDay = 86400;
  Epsilon = 1 / 86400000;         { 1 ms: float noise must not make a task late }
  KindEvery = 0;
  KindHourly = 1;
  KindDaily = 2;

type
  TScheduledTask = class
    Name: string;
    Proc: TScheduledProc;
    Kind, Seconds, Hour, Minute: Integer;
    NextRun: TDateTime;
    Running: Boolean;
    Removed: Boolean;
  end;

  TSchedulerThread = class(TThread)
  private
    FOwner: TScheduler;
    FStop: TEvent;
  protected
    procedure Execute; override;
  public
    constructor Create(AOwner: TScheduler);
    destructor Destroy; override;
    procedure Quit;
  end;

function NextSlot(ATask: TScheduledTask; ANow: TDateTime): TDateTime;
begin
  case ATask.Kind of
    KindEvery:
      Result := ANow + ATask.Seconds / SecondsPerDay;
    KindHourly:
      begin
        Result := Int(ANow * 24) / 24 + ATask.Minute / 1440;
        if Result <= ANow + Epsilon then Result := Result + 1 / 24;
      end;
  else
    begin
      Result := Int(ANow) + (ATask.Hour * 60 + ATask.Minute) / 1440;
      if Result <= ANow + Epsilon then Result := Result + 1;
    end;
  end;
end;

function ValidName(const AName: string): Boolean;
var
  I: Integer;
begin
  Result := (AName <> '') and (Length(AName) <= 100);
  if not Result then Exit;
  for I := 1 to Length(AName) do
    if not (AName[I] in ['a'..'z', 'A'..'Z', '0'..'9', '_', '-', '.', ':']) then
    begin
      Result := False;
      Exit;
    end;
end;

{ TSchedulerThread }

constructor TSchedulerThread.Create(AOwner: TScheduler);
begin
  FOwner := AOwner;
  FStop := TEvent.Create(nil, True, False, '');
  inherited Create(False);
end;

destructor TSchedulerThread.Destroy;
begin
  FStop.Free;
  inherited;
end;

procedure TSchedulerThread.Quit;
begin
  Terminate;
  FStop.SetEvent;
end;

procedure TSchedulerThread.Execute;
begin
  while not Terminated do
  begin
    if FStop.WaitFor(1000) <> wrTimeout then Break;
    try
      FOwner.Tick(FOwner.Now);
    except
      { Tick reports task failures itself; nothing may kill the worker. }
    end;
  end;
end;

{ TScheduler }

constructor TScheduler.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FTasks := TList.Create;
end;

destructor TScheduler.Destroy;
var
  I: Integer;
begin
  Stop;
  for I := 0 to FTasks.Count - 1 do TScheduledTask(FTasks[I]).Free;
  FTasks.Free;
  FLock.Free;
  inherited;
end;

function TScheduler.Now: TDateTime;
begin
  if Assigned(FClock) then
    Result := FClock
  else
    Result := SysUtils.Now;
end;

function TScheduler.IndexOfName(const AName: string): Integer;
begin
  for Result := 0 to FTasks.Count - 1 do
    if SameText(TScheduledTask(FTasks[Result]).Name, AName) then Exit;
  Result := -1;
end;

procedure TScheduler.Add(const AName: TCString; AProc: TScheduledProc; AKind, ASeconds,
  AHour, AMinute: Integer);
var
  T: TScheduledTask;
begin
  if not ValidName(AName) then
    raise ESchedulerError.Create('Bad task name "' + AName +
      '": use 1..100 letters, digits and _-.:');
  if not Assigned(AProc) then
    raise ESchedulerError.Create('Task "' + AName + '" has no procedure');
  case AKind of
    KindEvery:
      if ASeconds < 1 then
        raise ESchedulerError.Create('Task "' + AName + '": interval must be 1 second or more');
    KindHourly:
      if (AMinute < 0) or (AMinute > 59) then
        raise ESchedulerError.Create('Task "' + AName + '": minute must be 0..59');
  else
    if (AHour < 0) or (AHour > 23) or (AMinute < 0) or (AMinute > 59) then
      raise ESchedulerError.Create('Task "' + AName + '": time must be 00:00..23:59');
  end;
  T := TScheduledTask.Create;
  T.Name := AName;
  T.Proc := AProc;
  T.Kind := AKind;
  T.Seconds := ASeconds;
  T.Hour := AHour;
  T.Minute := AMinute;
  FLock.Enter;
  try
    if IndexOfName(AName) >= 0 then
    begin
      T.Free;
      raise ESchedulerError.Create('Task "' + AName + '" is already scheduled');
    end;
    T.NextRun := NextSlot(T, Now);
    FTasks.Add(T);
  finally
    FLock.Leave;
  end;
end;

procedure TScheduler.Every(ASeconds: Integer; const AName: TCString; AProc: TScheduledProc);
begin
  Add(AName, AProc, KindEvery, ASeconds, 0, 0);
end;

procedure TScheduler.HourlyAt(AMinute: Integer; const AName: TCString; AProc: TScheduledProc);
begin
  Add(AName, AProc, KindHourly, 0, 0, AMinute);
end;

procedure TScheduler.DailyAt(AHour, AMinute: Integer; const AName: TCString;
  AProc: TScheduledProc);
begin
  Add(AName, AProc, KindDaily, 0, AHour, AMinute);
end;

procedure TScheduler.Remove(const AName: TCString);
var
  I: Integer;
  T: TScheduledTask;
begin
  FLock.Enter;
  try
    I := IndexOfName(AName);
    if I < 0 then Exit;
    T := TScheduledTask(FTasks[I]);
    FTasks.Delete(I);
    if T.Running then
      T.Removed := True            { Execute frees it when the run ends }
    else
      T.Free;
  finally
    FLock.Leave;
  end;
end;

function TScheduler.Count: Integer;
begin
  FLock.Enter;
  try
    Result := FTasks.Count;
  finally
    FLock.Leave;
  end;
end;

function TScheduler.NameAt(AIndex: Integer): TCString;
begin
  FLock.Enter;
  try
    Result := TScheduledTask(FTasks[AIndex]).Name;
  finally
    FLock.Leave;
  end;
end;

function TScheduler.DescribeAt(AIndex: Integer): TCString;
var
  T: TScheduledTask;
begin
  FLock.Enter;
  try
    T := TScheduledTask(FTasks[AIndex]);
    case T.Kind of
      KindEvery: Result := Format('every %ds', [T.Seconds]);
      KindHourly: Result := Format('hourly at :%.2d', [T.Minute]);
    else
      Result := Format('daily at %.2d:%.2d', [T.Hour, T.Minute]);
    end;
  finally
    FLock.Leave;
  end;
end;

function TScheduler.NextRunAt(AIndex: Integer): TDateTime;
begin
  FLock.Enter;
  try
    Result := TScheduledTask(FTasks[AIndex]).NextRun;
  finally
    FLock.Leave;
  end;
end;

procedure TScheduler.Report(const AName: string; AFailed: Boolean; const AText: string);
begin
  try
    if AFailed then
    begin
      if Assigned(FOnError) then FOnError(AName, AText);
      if FEvents <> nil then FEvents.Fire('scheduler.failed', AName + ': ' + AText);
    end
    else if FEvents <> nil then
      FEvents.Fire('scheduler.ran', AName);
  except
    { a failing error hook or listener must not take the worker down }
  end;
end;

{ Runs one task. The caller has already set ATask.Running under the lock. }
procedure TScheduler.Execute(ATask: TObject; const AName: string; AProc: TScheduledProc);
var
  T: TScheduledTask;
  Failed: Boolean;
  Text: string;
begin
  T := TScheduledTask(ATask);
  Failed := False;
  try
    AProc;
  except
    on E: Exception do
    begin
      Failed := True;
      Text := E.ClassName + ': ' + E.Message;
    end;
  end;
  FLock.Enter;
  try
    T.Running := False;
    if T.Removed then T.Free;
  finally
    FLock.Leave;
  end;
  Report(AName, Failed, Text);
end;

function TScheduler.Tick(ANow: TDateTime): Integer;
var
  Due: TList;
  I: Integer;
  T: TScheduledTask;
  Names: TStringList;
  Procs: array of TScheduledProc;
begin
  Result := 0;
  Due := TList.Create;
  Names := TStringList.Create;
  try
    FLock.Enter;
    try
      for I := 0 to FTasks.Count - 1 do
      begin
        T := TScheduledTask(FTasks[I]);
        if ANow + Epsilon < T.NextRun then Continue;
        T.NextRun := NextSlot(T, ANow);
        if T.Running then Continue;         { skipped, not stacked }
        T.Running := True;
        Due.Add(T);
        Names.Add(T.Name);
        SetLength(Procs, Due.Count);
        Procs[Due.Count - 1] := T.Proc;
      end;
    finally
      FLock.Leave;
    end;
    for I := 0 to Due.Count - 1 do
    begin
      Execute(Due[I], Names[I], Procs[I]);
      Inc(Result);
    end;
  finally
    Names.Free;
    Due.Free;
  end;
end;

function TScheduler.Run(const AName: TCString): Boolean;
var
  T: TScheduledTask;
  I: Integer;
  N: string;
  P: TScheduledProc;
begin
  T := nil;
  P := nil;
  N := '';
  Result := False;
  FLock.Enter;
  try
    I := IndexOfName(AName);
    if I < 0 then
      raise ESchedulerError.Create('No task named "' + AName + '"');
    T := TScheduledTask(FTasks[I]);
    Result := not T.Running;
    if Result then T.Running := True;
    N := T.Name;
    P := T.Proc;
  finally
    FLock.Leave;
  end;
  if Result then Execute(T, N, P);
end;

procedure TScheduler.Start;
begin
  FLock.Enter;
  try
    if FThread = nil then FThread := TSchedulerThread.Create(Self);
  finally
    FLock.Leave;
  end;
end;

procedure TScheduler.Stop;
var
  Th: TThread;
begin
  FLock.Enter;
  try
    Th := FThread;
    FThread := nil;
  finally
    FLock.Leave;
  end;
  if Th = nil then Exit;
  TSchedulerThread(Th).Quit;
  Th.WaitFor;
  Th.Free;
end;

function TScheduler.Started: Boolean;
begin
  Result := FThread <> nil;
end;

function TScheduler.GetOnError: TSchedulerErrorProc;
begin
  Result := FOnError;
end;

procedure TScheduler.SetOnError(AValue: TSchedulerErrorProc);
begin
  FOnError := AValue;
end;

function TScheduler.GetEvents: IEventDispatcher;
begin
  Result := FEvents;
end;

procedure TScheduler.SetEvents(const AValue: IEventDispatcher);
begin
  FEvents := AValue;
end;

function TScheduler.GetClock: TSchedulerClock;
begin
  Result := FClock;
end;

procedure TScheduler.SetClock(AValue: TSchedulerClock);
begin
  FClock := AValue;
end;

end.
