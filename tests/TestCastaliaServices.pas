unit TestCastaliaServices;

{$I ..\src\Castalia.inc}

interface

uses
  SysUtils, Classes, TestFramework, CastaliaStrings, CastaliaCache, CastaliaEvents,
  CastaliaScheduler, CastaliaQueue, CastaliaApp;

type
  TTestCastaliaCache = class(TTestCase)
  private
    FNow: TDateTime;
    FLoads: Integer;
    function FakeClock: TDateTime;
    function Load(const AKey: TCString): TCString;
  published
    procedure PutGetForget;
    procedure MissLeavesValueAlone;
    procedure TtlExpiresAndZeroNeverDoes;
    procedure PutReplacesAndResetsTtl;
    procedure RememberLoadsOnce;
    procedure RememberAfterExpiryReloads;
    procedure KeysAreCaseSensitiveAndValidated;
    procedure EvictsClosestToExpiryThenOldest;
    procedure ExpiredAreDroppedBeforeEvicting;
    procedure ClearEmptiesIt;
    procedure Utf8ValuesSurvive;
  end;

  TTestCastaliaEvents = class(TTestCase)
  private
    FLog: TStringList;
    procedure A(const AEvent, APayload: TCString);
    procedure B(const AEvent, APayload: TCString);
    procedure Boom(const AEvent, APayload: TCString);
    procedure Any(const AEvent, APayload: TCString);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure ListenersRunInOrderWithPayload;
    procedure WildcardHearsEverythingAfterNamed;
    procedure NamesIgnoreCase;
    procedure SameListenerTwiceKeptOnce;
    procedure ForgetRemovesOneListener;
    procedure ForgetAllByEventAndEverything;
    procedure FireWithNoListenersIsZero;
    procedure FailingListenerDoesNotStopOthers;
    procedure BadNamesRaise;
  end;

  TTestCastaliaScheduler = class(TTestCase)
  private
    FNow: TDateTime;
    FA, FB: Integer;
    FSched: IScheduler;
    FLog: TStringList;
    FReentered: Integer;
    function Clock: TDateTime;
    function At(AHour, AMin, ASec: Integer; ADay: Integer = 0): TDateTime;
    procedure TaskA;
    procedure TaskB;
    procedure Boom;
    procedure Reenter;
    procedure RemoveSelf;
    procedure Failed(const ATask, AMessage: TCString);
    procedure Heard(const AEvent, APayload: TCString);
    procedure Raises(const AName: string; AProc: TScheduledProc; AKind: Integer);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure EveryRunsAfterTheIntervalNotBefore;
    procedure DailyRunsOncePerDay;
    procedure HourlyRunsAtTheMinute;
    procedure MissedSlotsRunOnce;
    procedure FailureIsReportedAndOthersStillRun;
    procedure RanEventFires;
    procedure ManualRunDoesNotMoveTheSlot;
    procedure RunningTaskIsNotStacked;
    procedure BadDefinitionsRaise;
    procedure RemoveStopsATask;
    procedure ATaskMayRemoveItself;
    procedure DescribeAndNextRun;
    procedure WorkerRunsTasksAndStops;
    procedure StopWithoutStartAndStartTwiceAreFine;
  end;

  TTestAppBackground = class(TTestCase)
  published
    procedure StartAndStopDriveSchedulerAndWorker;
    procedure StopWithoutStartIsFine;
  end;

implementation

{ TTestCastaliaCache }

function TTestCastaliaCache.FakeClock: TDateTime;
begin
  Result := FNow;
end;

function TTestCastaliaCache.Load(const AKey: TCString): TCString;
begin
  Inc(FLoads);
  Result := 'loaded:' + AKey;
end;

procedure TTestCastaliaCache.PutGetForget;
var
  C: ICache;
  V: TCString;
begin
  C := TMemoryCache.Create;
  C.Put('a', '1');
  Check(C.Get('a', V));
  CheckEquals('1', V);
  Check(C.Has('a'));
  C.Forget('a');
  Check(not C.Has('a'));
  C.Forget('a');
end;

procedure TTestCastaliaCache.MissLeavesValueAlone;
var
  C: ICache;
  V: TCString;
begin
  C := TMemoryCache.Create;
  V := 'keep';
  Check(not C.Get('nope', V));
  CheckEquals('keep', V);
end;

procedure TTestCastaliaCache.TtlExpiresAndZeroNeverDoes;
var
  M: TMemoryCache;
  C: ICache;
begin
  FNow := 40000;
  M := TMemoryCache.Create;
  M.Clock := FakeClock;
  C := M;
  C.Put('short', 'x', 10);
  C.Put('forever', 'y');
  FNow := FNow + 9 / 86400;
  Check(C.Has('short'));
  FNow := FNow + 2 / 86400;
  Check(not C.Has('short'));
  Check(C.Has('forever'));
  FNow := FNow + 1000;
  Check(C.Has('forever'));
end;

procedure TTestCastaliaCache.PutReplacesAndResetsTtl;
var
  M: TMemoryCache;
  C: ICache;
  V: TCString;
begin
  FNow := 40000;
  M := TMemoryCache.Create;
  M.Clock := FakeClock;
  C := M;
  C.Put('k', 'old', 10);
  FNow := FNow + 8 / 86400;
  C.Put('k', 'new', 10);
  FNow := FNow + 8 / 86400;
  Check(C.Get('k', V));
  CheckEquals('new', V);
  C.Put('k', 'forever');
  FNow := FNow + 100;
  Check(C.Has('k'));
  CheckEquals(1, M.Count);
end;

procedure TTestCastaliaCache.RememberLoadsOnce;
var
  C: ICache;
begin
  C := TMemoryCache.Create;
  FLoads := 0;
  CheckEquals('loaded:k', C.Remember('k', 60, Load));
  CheckEquals('loaded:k', C.Remember('k', 60, Load));
  CheckEquals(1, FLoads);
end;

procedure TTestCastaliaCache.RememberAfterExpiryReloads;
var
  M: TMemoryCache;
  C: ICache;
begin
  FNow := 40000;
  FLoads := 0;
  M := TMemoryCache.Create;
  M.Clock := FakeClock;
  C := M;
  C.Remember('k', 5, Load);
  FNow := FNow + 6 / 86400;
  C.Remember('k', 5, Load);
  CheckEquals(2, FLoads);
end;

procedure TTestCastaliaCache.KeysAreCaseSensitiveAndValidated;
var
  C: ICache;
  V: TCString;
  Raised: Boolean;
begin
  C := TMemoryCache.Create;
  C.Put('Key', '1');
  Check(not C.Has('key'));
  Raised := False;
  try C.Put('', 'x'); except on ECacheError do Raised := True; end;
  Check(Raised, 'empty key');
  Raised := False;
  try C.Get(StringOfChar('k', MaxCacheKeyBytes + 1), V); except on ECacheError do Raised := True; end;
  Check(Raised, 'long key');
  Raised := False;
  try C.Remember('k', 1, nil); except on ECacheError do Raised := True; end;
  Check(Raised, 'nil loader');
end;

procedure TTestCastaliaCache.EvictsClosestToExpiryThenOldest;
var
  M: TMemoryCache;
  C: ICache;
begin
  FNow := 40000;
  M := TMemoryCache.Create;
  M.Clock := FakeClock;
  C := M;
  M.MaxEntries := 3;
  C.Put('late', '1', 100);
  C.Put('soon', '2', 10);
  C.Put('never', '3');
  C.Put('new', '4', 50);
  CheckEquals(3, M.Count);
  Check(not C.Has('soon'), 'closest to expiry goes first');
  Check(C.Has('late') and C.Has('never') and C.Has('new'));

  C.Clear;
  C.Put('first', '1');
  FNow := FNow + 1 / 86400;
  C.Put('second', '2');
  FNow := FNow + 1 / 86400;
  C.Put('third', '3');
  FNow := FNow + 1 / 86400;
  C.Put('fourth', '4');
  Check(not C.Has('first'), 'oldest non-expiring goes when nothing expires');
  Check(C.Has('fourth'));
end;

procedure TTestCastaliaCache.ExpiredAreDroppedBeforeEvicting;
var
  M: TMemoryCache;
  C: ICache;
begin
  FNow := 40000;
  M := TMemoryCache.Create;
  M.Clock := FakeClock;
  C := M;
  M.MaxEntries := 2;
  C.Put('stale', '1', 5);
  C.Put('live', '2');
  FNow := FNow + 10 / 86400;
  C.Put('fresh', '3');
  Check(C.Has('live'), 'a live entry is not evicted while an expired one exists');
  Check(C.Has('fresh'));
  CheckEquals(2, M.Count);
end;

procedure TTestCastaliaCache.ClearEmptiesIt;
var
  M: TMemoryCache;
  C: ICache;
begin
  M := TMemoryCache.Create;
  C := M;
  C.Put('a', '1');
  C.Put('b', '2');
  C.Clear;
  CheckEquals(0, M.Count);
end;

procedure TTestCastaliaCache.Utf8ValuesSurvive;
var
  C: ICache;
  V: TCString;
begin
  C := TMemoryCache.Create;
  C.Put('k', #$C3#$A7#$C3#$A3'o');
  Check(C.Get('k', V));
  CheckEquals(#$C3#$A7#$C3#$A3'o', V);
end;

{ TTestCastaliaEvents }

procedure TTestCastaliaEvents.SetUp;
begin
  FLog := TStringList.Create;
end;

procedure TTestCastaliaEvents.TearDown;
begin
  FLog.Free;
end;

procedure TTestCastaliaEvents.A(const AEvent, APayload: TCString);
begin
  FLog.Add('A:' + AEvent + ':' + APayload);
end;

procedure TTestCastaliaEvents.B(const AEvent, APayload: TCString);
begin
  FLog.Add('B:' + AEvent + ':' + APayload);
end;

procedure TTestCastaliaEvents.Any(const AEvent, APayload: TCString);
begin
  FLog.Add('*:' + AEvent);
end;

procedure TTestCastaliaEvents.Boom(const AEvent, APayload: TCString);
begin
  raise Exception.Create('boom');
end;

procedure TTestCastaliaEvents.ListenersRunInOrderWithPayload;
var
  E: IEventDispatcher;
begin
  E := TEventDispatcher.Create;
  E.Listen('x', A);
  E.Listen('x', B);
  CheckEquals(2, E.Fire('x', 'p'));
  CheckEquals('A:x:p|B:x:p', StringReplace(Trim(FLog.Text), #13#10, '|', [rfReplaceAll]));
end;

procedure TTestCastaliaEvents.WildcardHearsEverythingAfterNamed;
var
  E: IEventDispatcher;
begin
  E := TEventDispatcher.Create;
  E.Listen('*', Any);
  E.Listen('x', A);
  CheckEquals(2, E.Fire('x', ''));
  CheckEquals('A:x:', FLog[0]);
  CheckEquals('*:x', FLog[1]);
  CheckEquals(1, E.Fire('other', ''));
  CheckEquals(1, E.Fire('*', ''));
end;

procedure TTestCastaliaEvents.NamesIgnoreCase;
var
  E: IEventDispatcher;
begin
  E := TEventDispatcher.Create;
  E.Listen('User.Registered', A);
  CheckEquals(1, E.Fire('user.registered', ''));
  CheckEquals(1, E.ListenerCount('USER.REGISTERED'));
end;

procedure TTestCastaliaEvents.SameListenerTwiceKeptOnce;
var
  E: IEventDispatcher;
begin
  E := TEventDispatcher.Create;
  E.Listen('x', A);
  E.Listen('x', A);
  CheckEquals(1, E.ListenerCount('x'));
end;

procedure TTestCastaliaEvents.ForgetRemovesOneListener;
var
  E: IEventDispatcher;
begin
  E := TEventDispatcher.Create;
  E.Listen('x', A);
  E.Listen('x', B);
  E.Forget('x', A);
  E.Forget('x', A);
  E.Forget('nope', A);
  CheckEquals(1, E.ListenerCount('x'));
  E.Fire('x', '');
  CheckEquals('B:x:', FLog[0]);
end;

procedure TTestCastaliaEvents.ForgetAllByEventAndEverything;
var
  E: IEventDispatcher;
begin
  E := TEventDispatcher.Create;
  E.Listen('x', A);
  E.Listen('y', A);
  E.ForgetAll('x');
  CheckEquals(0, E.ListenerCount('x'));
  CheckEquals(1, E.ListenerCount('y'));
  E.ForgetAll;
  CheckEquals(0, E.ListenerCount('y'));
end;

procedure TTestCastaliaEvents.FireWithNoListenersIsZero;
var
  E: IEventDispatcher;
begin
  E := TEventDispatcher.Create;
  CheckEquals(0, E.Fire('x', ''));
end;

procedure TTestCastaliaEvents.FailingListenerDoesNotStopOthers;
var
  E: IEventDispatcher;
  Raised: Boolean;
begin
  E := TEventDispatcher.Create;
  E.Listen('x', Boom);
  E.Listen('x', B);
  Raised := False;
  try
    E.Fire('x', 'p');
  except
    on Ex: EEventError do
    begin
      Raised := True;
      Check(Pos('boom', Ex.Message) > 0, Ex.Message);
    end;
  end;
  Check(Raised);
  CheckEquals('B:x:p', FLog[0]);
end;

procedure TTestCastaliaEvents.BadNamesRaise;
var
  E: IEventDispatcher;
  Raised: Boolean;
begin
  E := TEventDispatcher.Create;
  Raised := False;
  try E.Listen('', A); except on EEventError do Raised := True; end;
  Check(Raised, 'empty name');
  Raised := False;
  try E.Listen('x', nil); except on EEventError do Raised := True; end;
  Check(Raised, 'nil listener');
end;

{ TTestCastaliaScheduler }

function TTestCastaliaScheduler.Clock: TDateTime;
begin
  Result := FNow;
end;

function TTestCastaliaScheduler.At(AHour, AMin, ASec: Integer; ADay: Integer): TDateTime;
begin
  Result := 40000 + ADay + (AHour * 3600 + AMin * 60 + ASec) / 86400;
end;

procedure TTestCastaliaScheduler.SetUp;
var
  S: TScheduler;
begin
  FNow := At(0, 0, 0);
  FA := 0;
  FB := 0;
  FReentered := -1;
  FLog := TStringList.Create;
  S := TScheduler.Create;
  S.Clock := Clock;
  FSched := S;
end;

procedure TTestCastaliaScheduler.TearDown;
begin
  FSched.Stop;
  FSched := nil;
  FLog.Free;
end;

procedure TTestCastaliaScheduler.TaskA;
begin
  Inc(FA);
end;

procedure TTestCastaliaScheduler.TaskB;
begin
  Inc(FB);
end;

procedure TTestCastaliaScheduler.Boom;
begin
  raise Exception.Create('kaput');
end;

procedure TTestCastaliaScheduler.Reenter;
begin
  Inc(FA);
  if FSched.Run('re') then FReentered := 1 else FReentered := 0;
end;

procedure TTestCastaliaScheduler.RemoveSelf;
begin
  Inc(FA);
  FSched.Remove('me');
end;

procedure TTestCastaliaScheduler.Failed(const ATask, AMessage: TCString);
begin
  FLog.Add('failed ' + ATask + ' ' + AMessage);
end;

procedure TTestCastaliaScheduler.Heard(const AEvent, APayload: TCString);
begin
  FLog.Add(AEvent + ' ' + APayload);
end;

procedure TTestCastaliaScheduler.Raises(const AName: string; AProc: TScheduledProc;
  AKind: Integer);
var
  Ok: Boolean;
begin
  Ok := False;
  try
    case AKind of
      0: FSched.Every(60, AName, AProc);
      1: FSched.Every(0, AName, AProc);
      2: FSched.HourlyAt(60, AName, AProc);
      3: FSched.DailyAt(24, 0, AName, AProc);
      4: FSched.DailyAt(0, 60, AName, AProc);
    end;
  except
    on ESchedulerError do Ok := True;
  end;
  Check(Ok, AName + ' kind ' + IntToStr(AKind));
end;

procedure TTestCastaliaScheduler.EveryRunsAfterTheIntervalNotBefore;
begin
  FSched.Every(60, 'a', TaskA);
  CheckEquals(0, FSched.Tick(At(0, 0, 59)));
  CheckEquals(0, FA);
  CheckEquals(1, FSched.Tick(At(0, 1, 0)));
  CheckEquals(1, FA);
  CheckEquals(0, FSched.Tick(At(0, 1, 30)));
  CheckEquals(1, FSched.Tick(At(0, 2, 0)));
  CheckEquals(2, FA);
end;

procedure TTestCastaliaScheduler.DailyRunsOncePerDay;
begin
  FSched.DailyAt(3, 30, 'd', TaskA);
  CheckEquals(0, FSched.Tick(At(3, 29, 59)));
  CheckEquals(1, FSched.Tick(At(3, 30, 0)));
  CheckEquals(0, FSched.Tick(At(3, 30, 5)));
  CheckEquals(0, FSched.Tick(At(23, 59, 59)));
  CheckEquals(1, FSched.Tick(At(3, 30, 1, 1)));
  CheckEquals(2, FA);
end;

procedure TTestCastaliaScheduler.HourlyRunsAtTheMinute;
begin
  FSched.HourlyAt(15, 'h', TaskA);
  CheckEquals(0, FSched.Tick(At(0, 14, 59)));
  CheckEquals(1, FSched.Tick(At(0, 15, 0)));
  CheckEquals(0, FSched.Tick(At(0, 59, 0)));
  CheckEquals(1, FSched.Tick(At(1, 15, 2)));
  CheckEquals(2, FA);
end;

procedure TTestCastaliaScheduler.MissedSlotsRunOnce;
begin
  FSched.Every(10, 'a', TaskA);
  CheckEquals(1, FSched.Tick(At(0, 16, 40)));
  CheckEquals(1, FA);
  CheckEquals(0, FSched.Tick(At(0, 16, 45)));
  CheckEquals(1, FSched.Tick(At(0, 16, 50)));
end;

procedure TTestCastaliaScheduler.FailureIsReportedAndOthersStillRun;
var
  Ev: IEventDispatcher;
begin
  Ev := TEventDispatcher.Create;
  Ev.Listen('scheduler.failed', Heard);
  FSched.Events := Ev;
  FSched.OnError := Failed;
  FSched.Every(5, 'bad', Boom);
  FSched.Every(5, 'good', TaskA);
  CheckEquals(2, FSched.Tick(At(0, 0, 5)));
  CheckEquals(1, FA);
  CheckEquals(2, FLog.Count, FLog.Text);
  Check(Pos('failed bad Exception: kaput', FLog[0]) = 1, FLog[0]);
  Check(Pos('scheduler.failed bad: Exception: kaput', FLog[1]) = 1, FLog[1]);
  CheckEquals(2, FSched.Tick(At(0, 0, 10)), 'a failing task keeps its schedule');
end;

procedure TTestCastaliaScheduler.RanEventFires;
var
  Ev: IEventDispatcher;
begin
  Ev := TEventDispatcher.Create;
  Ev.Listen('scheduler.ran', Heard);
  FSched.Events := Ev;
  FSched.Every(5, 'job', TaskA);
  FSched.Tick(At(0, 0, 5));
  CheckEquals('scheduler.ran job', Trim(FLog.Text));
end;

procedure TTestCastaliaScheduler.ManualRunDoesNotMoveTheSlot;
var
  Before: TDateTime;
  Ok: Boolean;
begin
  FSched.Every(60, 'a', TaskA);
  Before := FSched.NextRunAt(0);
  Check(FSched.Run('A'), 'names ignore case');
  CheckEquals(1, FA);
  Check(Before = FSched.NextRunAt(0));
  Ok := False;
  try FSched.Run('nope'); except on ESchedulerError do Ok := True; end;
  Check(Ok, 'unknown name');
end;

procedure TTestCastaliaScheduler.RunningTaskIsNotStacked;
begin
  FSched.Every(5, 're', Reenter);
  FSched.Tick(At(0, 0, 5));
  CheckEquals(0, FReentered, 'Run inside its own run is refused');
  CheckEquals(1, FA);
end;

procedure TTestCastaliaScheduler.BadDefinitionsRaise;
begin
  Raises('', TaskA, 0);
  Raises('has space', TaskA, 0);
  Raises(StringOfChar('x', 101), TaskA, 0);
  Raises('ok', nil, 0);
  Raises('ok', TaskA, 1);
  Raises('ok', TaskA, 2);
  Raises('ok', TaskA, 3);
  Raises('ok', TaskA, 4);
  FSched.Every(60, 'dup', TaskA);
  Raises('DUP', TaskA, 0);
  CheckEquals(1, FSched.Count);
end;

procedure TTestCastaliaScheduler.RemoveStopsATask;
begin
  FSched.Every(5, 'a', TaskA);
  FSched.Every(5, 'b', TaskB);
  FSched.Remove('A');
  FSched.Remove('missing');
  CheckEquals(1, FSched.Tick(At(0, 0, 5)));
  CheckEquals(0, FA);
  CheckEquals(1, FB);
  CheckEquals('b', FSched.NameAt(0));
end;

procedure TTestCastaliaScheduler.ATaskMayRemoveItself;
begin
  FSched.Every(5, 'me', RemoveSelf);
  CheckEquals(1, FSched.Tick(At(0, 0, 5)));
  CheckEquals(0, FSched.Count);
  CheckEquals(0, FSched.Tick(At(0, 0, 10)));
  CheckEquals(1, FA);
end;

procedure TTestCastaliaScheduler.DescribeAndNextRun;
begin
  FSched.Every(90, 'e', TaskA);
  FSched.HourlyAt(5, 'h', TaskA);
  FSched.DailyAt(3, 7, 'd', TaskA);
  CheckEquals('every 90s', FSched.DescribeAt(0));
  CheckEquals('hourly at :05', FSched.DescribeAt(1));
  CheckEquals('daily at 03:07', FSched.DescribeAt(2));
  Check(Abs(FSched.NextRunAt(0) - At(0, 1, 30)) < 1 / 86400000);
  Check(Abs(FSched.NextRunAt(1) - At(0, 5, 0)) < 1 / 86400000);
  Check(Abs(FSched.NextRunAt(2) - At(3, 7, 0)) < 1 / 86400000);
end;

procedure TTestCastaliaScheduler.WorkerRunsTasksAndStops;
var
  S: TScheduler;
  I, Seen: Integer;
begin
  S := TScheduler.Create;                 { real clock }
  FSched := S;
  FSched.Every(1, 'a', TaskA);
  FSched.Start;
  Check(FSched.Started);
  for I := 1 to 80 do
  begin
    if FA > 0 then Break;
    Sleep(50);
  end;
  FSched.Stop;
  Check(not FSched.Started);
  Check(FA >= 1, 'the worker ran the task');
  Seen := FA;
  Sleep(1300);
  CheckEquals(Seen, FA, 'nothing runs after Stop');
end;

procedure TTestCastaliaScheduler.StopWithoutStartAndStartTwiceAreFine;
begin
  FSched.Stop;
  FSched.Start;
  FSched.Start;
  Check(FSched.Started);
  FSched.Stop;
  FSched.Stop;
  Check(not FSched.Started);
end;

{ TTestAppBackground }

procedure TTestAppBackground.StartAndStopDriveSchedulerAndWorker;
var
  App: TCastaliaApp;
  Sched: IScheduler;
  Worker: IJobWorker;
begin
  App := TCastaliaApp.Create(0);               { port 0: the OS picks one }
  try
    Sched := TScheduler.Create;
    Worker := TJobWorker.Create(TMemoryJobStore.Create);
    App.Scheduler := Sched;
    App.Worker := Worker;
    Check(not Sched.Started and not Worker.Started, 'nothing runs before Start');
    App.Start;
    Check(Sched.Started, 'scheduler started');
    Check(Worker.Started, 'worker started');
    App.Stop;
    Check(not Sched.Started, 'scheduler stopped');
    Check(not Worker.Started, 'worker stopped');
  finally
    App.Free;
  end;
end;

procedure TTestAppBackground.StopWithoutStartIsFine;
var
  App: TCastaliaApp;
begin
  App := TCastaliaApp.Create(0);
  try
    App.Scheduler := TScheduler.Create;
    App.Worker := TJobWorker.Create(TMemoryJobStore.Create);
    App.Stop;
  finally
    App.Free;
  end;
end;

initialization
  RegisterTest(TTestCastaliaCache.Suite);
  RegisterTest(TTestCastaliaEvents.Suite);
  RegisterTest(TTestCastaliaScheduler.Suite);
  RegisterTest(TTestAppBackground.Suite);

end.
