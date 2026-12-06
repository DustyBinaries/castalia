unit TestCastaliaQueue;

{$I ..\src\Castalia.inc}

interface

uses
  SysUtils, Classes, Contnrs, TestFramework, CastaliaStrings, CastaliaEvents, CastaliaQueue;

type
  TTestCastaliaQueue = class(TTestCase)
  private
    FNow: Int64;
    FStore: TMemoryJobStore;
    FIStore: IJobStore;
    FWorker: TJobWorker;
    FIWorker: IJobWorker;
    FLog: TStringList;
    FFailTimes: Integer;
    FDone: Integer;
    function Clock: Int64;
    function MakeStore: IJobStore;
    procedure Ok(AJob: TJob);
    procedure Flaky(AJob: TJob);
    procedure Always(AJob: TJob);
    procedure Fatal(AJob: TJob);
    procedure Hook(const AJobName, AMessage: TCString);
    procedure Heard(const AEvent, APayload: TCString);
    procedure Count(AJob: TJob);
    procedure PushFails(const AName: string; ADelay, AMax: Integer);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure RunsJobsInOrderAndRemovesThem;
    procedure HandlerSeesPayloadAttemptAndId;
    procedure DelayedJobWaitsForItsTime;
    procedure FailureRetriesWithBackoff;
    procedure GivesUpAfterMaxAttemptsAndKeepsTheError;
    procedure FatalFailureIsNotRetried;
    procedure BackoffIsCapped;
    procedure JobWithoutHandlerFails;
    procedure RetryFailedAndPurgeFailed;
    procedure DeadWorkerJobIsReservedAgainAfterVisibilityTimeout;
    procedure ErrorHookAndEventsReport;
    procedure PushValidates;
    procedure HandlerRegistrationIsValidated;
    procedure Utf8PayloadSurvives;
    procedure WorkerNeedsAStore;
    procedure ThreadedWorkerWithFactoryDrainsAndStops;
  end;

implementation

function TTestCastaliaQueue.Clock: Int64;
begin
  Result := FNow;
end;

function TTestCastaliaQueue.MakeStore: IJobStore;
begin
  Result := FIStore;
end;

procedure TTestCastaliaQueue.SetUp;
begin
  FNow := 1000000;
  FLog := TStringList.Create;
  FStore := TMemoryJobStore.Create;
  FStore.Clock := Clock;
  FIStore := FStore;
  FWorker := TJobWorker.Create(FIStore);
  FWorker.RetryBaseSeconds := 10;
  FIWorker := FWorker;
end;

procedure TTestCastaliaQueue.TearDown;
begin
  FIWorker.Stop;
  FIWorker := nil;
  FWorker := nil;
  FIStore := nil;
  FStore := nil;
  FLog.Free;
end;

procedure TTestCastaliaQueue.Ok(AJob: TJob);
begin
  FLog.Add(AJob.Name + ':' + AJob.Payload);
end;

procedure TTestCastaliaQueue.Flaky(AJob: TJob);
begin
  FLog.Add('try ' + IntToStr(AJob.Attempts));
  if AJob.Attempts <= FFailTimes then raise Exception.Create('not yet');
end;

procedure TTestCastaliaQueue.Always(AJob: TJob);
begin
  raise Exception.Create('always');
end;

procedure TTestCastaliaQueue.Fatal(AJob: TJob);
begin
  Inc(FDone);
  raise EJobFatal.Create('no point');
end;

procedure TTestCastaliaQueue.FatalFailureIsNotRetried;
var
  L: TObjectList;
begin
  FWorker.RetryBaseSeconds := 0;
  FIWorker.Handle('doomed', Fatal);
  FIStore.Push('doomed', 'x', 0, 5);
  CheckEquals(1, FIWorker.Work, 'one attempt only');
  CheckEquals(1, FDone);
  CheckEquals(0, FIStore.Waiting);
  CheckEquals(1, FIStore.Failed);
  L := FIStore.FailedJobs;
  try
    CheckEquals('EJobFatal: no point', TJob(L[0]).LastError);
    CheckEquals(1, TJob(L[0]).Attempts);
  finally
    L.Free;
  end;
end;

procedure TTestCastaliaQueue.Hook(const AJobName, AMessage: TCString);
begin
  FLog.Add('hook ' + AJobName + ' | ' + AMessage);
end;

procedure TTestCastaliaQueue.Heard(const AEvent, APayload: TCString);
begin
  FLog.Add(AEvent + ' | ' + APayload);
end;

procedure TTestCastaliaQueue.Count(AJob: TJob);
begin
  Inc(FDone);
end;

procedure TTestCastaliaQueue.PushFails(const AName: string; ADelay, AMax: Integer);
var
  Raised: Boolean;
begin
  Raised := False;
  try
    FIStore.Push(AName, '', ADelay, AMax);
  except
    on EQueueError do Raised := True;
  end;
  Check(Raised, 'Push(' + AName + ',' + IntToStr(ADelay) + ',' + IntToStr(AMax) + ')');
end;

procedure TTestCastaliaQueue.RunsJobsInOrderAndRemovesThem;
begin
  FIWorker.Handle('a', Ok);
  FIWorker.Handle('b', Ok);
  FIStore.Push('a', '1');
  FIStore.Push('b', '2');
  FIStore.Push('a', '3');
  CheckEquals(3, FIStore.Waiting);
  CheckEquals(3, FIWorker.Work);
  CheckEquals('a:1|b:2|a:3', StringReplace(Trim(FLog.Text), #13#10, '|', [rfReplaceAll]));
  CheckEquals(0, FIStore.Waiting);
  CheckEquals(0, FIStore.Failed);
  Check(not FIWorker.WorkOne);
end;

procedure TTestCastaliaQueue.HandlerSeesPayloadAttemptAndId;
var
  Id: Int64;
begin
  FFailTimes := 0;
  FIWorker.Handle('Flaky', Flaky);                     { names ignore case }
  Id := FIStore.Push('flaky', 'p');
  CheckEquals(1, Id);
  FIWorker.WorkOne;
  CheckEquals('try 1', FLog[0]);
end;

procedure TTestCastaliaQueue.DelayedJobWaitsForItsTime;
begin
  FIWorker.Handle('a', Ok);
  FIStore.Push('a', 'later', 60);
  CheckEquals(0, FIWorker.Work);
  FNow := FNow + 59;
  CheckEquals(0, FIWorker.Work);
  FNow := FNow + 1;
  CheckEquals(1, FIWorker.Work);
end;

procedure TTestCastaliaQueue.FailureRetriesWithBackoff;
begin
  FFailTimes := 2;
  FIWorker.Handle('flaky', Flaky);
  FIStore.Push('flaky', '', 0, 3);
  CheckEquals(1, FIWorker.Work, 'attempt 1 fails');
  CheckEquals(0, FIWorker.Work, 'not due yet');
  FNow := FNow + 9;
  CheckEquals(0, FIWorker.Work);
  FNow := FNow + 1;                                      { 10 s after the first failure }
  CheckEquals(1, FIWorker.Work, 'attempt 2 fails');
  FNow := FNow + 19;
  CheckEquals(0, FIWorker.Work, 'second delay doubled to 20');
  FNow := FNow + 1;
  CheckEquals(1, FIWorker.Work, 'attempt 3 succeeds');
  CheckEquals('try 1|try 2|try 3', StringReplace(Trim(FLog.Text), #13#10, '|', [rfReplaceAll]));
  CheckEquals(0, FIStore.Waiting);
  CheckEquals(0, FIStore.Failed);
end;

procedure TTestCastaliaQueue.GivesUpAfterMaxAttemptsAndKeepsTheError;
var
  L: TObjectList;
begin
  FWorker.RetryBaseSeconds := 0;
  FIWorker.Handle('bad', Always);
  FIStore.Push('bad', 'data', 0, 2);
  CheckEquals(2, FIWorker.Work, 'two attempts, no delay');
  CheckEquals(0, FIStore.Waiting);
  CheckEquals(1, FIStore.Failed);
  L := FIStore.FailedJobs;
  try
    CheckEquals(1, L.Count);
    CheckEquals('bad', TJob(L[0]).Name);
    CheckEquals('data', TJob(L[0]).Payload);
    CheckEquals(2, TJob(L[0]).Attempts);
    CheckEquals('Exception: always', TJob(L[0]).LastError);
    CheckEquals(FNow, TJob(L[0]).FailedAt);
  finally
    L.Free;
  end;
  CheckEquals(0, FIWorker.Work, 'failed jobs are not run again');
end;

procedure TTestCastaliaQueue.BackoffIsCapped;
begin
  FWorker.RetryBaseSeconds := 2000;
  FIWorker.Handle('bad', Always);
  FIStore.Push('bad', '', 0, 5);
  FIWorker.Work;                                         { attempt 1: retry in 2000 }
  FNow := FNow + 2000;
  FIWorker.Work;                                         { attempt 2: 4000, capped to 3600 }
  FNow := FNow + 3599;
  CheckEquals(0, FIWorker.Work);
  FNow := FNow + 1;
  CheckEquals(1, FIWorker.Work);
end;

procedure TTestCastaliaQueue.JobWithoutHandlerFails;
var
  L: TObjectList;
begin
  FWorker.RetryBaseSeconds := 0;
  FIStore.Push('mystery', '', 0, 1);
  CheckEquals(1, FIWorker.Work);
  L := FIStore.FailedJobs;
  try
    Check(Pos('no handler', TJob(L[0]).LastError) > 0, TJob(L[0]).LastError);
  finally
    L.Free;
  end;
end;

procedure TTestCastaliaQueue.RetryFailedAndPurgeFailed;
begin
  FWorker.RetryBaseSeconds := 0;
  FIWorker.Handle('bad', Always);
  FIStore.Push('bad', '', 0, 1);
  FIStore.Push('bad', '', 0, 1);
  FIWorker.Work;
  CheckEquals(2, FIStore.Failed);
  CheckEquals(2, FIStore.RetryFailed);
  CheckEquals(2, FIStore.Waiting);
  CheckEquals(0, FIStore.Failed);
  FIWorker.Work;
  CheckEquals(2, FIStore.PurgeFailed);
  CheckEquals(0, FIStore.Failed);
  CheckEquals(0, FIStore.Waiting);
end;

procedure TTestCastaliaQueue.DeadWorkerJobIsReservedAgainAfterVisibilityTimeout;
var
  J: TJob;
begin
  FIStore.Push('a', 'x');
  J := FIStore.Reserve(300);                             { a worker takes it and dies }
  Check(J <> nil);
  CheckEquals(1, J.Attempts);
  J.Free;
  FNow := FNow + 299;
  J := FIStore.Reserve(300);
  Check(J = nil, 'still reserved');
  FNow := FNow + 1;
  J := FIStore.Reserve(300);
  Check(J <> nil, 'reserved again');
  try
    CheckEquals(2, J.Attempts);
  finally
    J.Free;
  end;
end;

procedure TTestCastaliaQueue.ErrorHookAndEventsReport;
var
  Ev: IEventDispatcher;
begin
  Ev := TEventDispatcher.Create;
  Ev.Listen('queue.processed', Heard);
  Ev.Listen('queue.failed', Heard);
  FWorker.Events := Ev;
  FWorker.OnError := Hook;
  FIWorker.Handle('ok', Ok);
  FIWorker.Handle('bad', Always);
  FIStore.Push('ok', 'p');
  FIStore.Push('bad', '', 0, 2);
  FIWorker.Work;
  CheckEquals('ok:p', FLog[0]);
  CheckEquals('queue.processed | ok', FLog[1]);
  CheckEquals('hook bad | bad #2 (attempt 1/2, will retry in 10s): Exception: always', FLog[2]);
  CheckEquals('queue.failed | bad #2 (attempt 1/2, will retry in 10s): Exception: always', FLog[3]);
  FNow := FNow + 10;
  FIWorker.Work;
  Check(Pos('gave up', FLog[4]) > 0, FLog[4]);
end;

procedure TTestCastaliaQueue.PushValidates;
begin
  PushFails('', 0, 0);
  PushFails('has space', 0, 0);
  PushFails(StringOfChar('x', 101), 0, 0);
  PushFails('ok', -1, 0);
  PushFails('ok', 0, -1);
  PushFails('ok', 0, MaxJobAttempts + 1);
  CheckEquals(0, FIStore.Waiting);
end;

procedure TTestCastaliaQueue.HandlerRegistrationIsValidated;
var
  N: Integer;
begin
  N := 0;
  try FIWorker.Handle('', Ok); except on EQueueError do Inc(N); end;
  try FIWorker.Handle('a', nil); except on EQueueError do Inc(N); end;
  FIWorker.Handle('a', Ok);
  try FIWorker.Handle('A', Ok); except on EQueueError do Inc(N); end;
  CheckEquals(3, N);
end;

procedure TTestCastaliaQueue.Utf8PayloadSurvives;
begin
  FIWorker.Handle('a', Ok);
  FIStore.Push('a', #$C3#$A7#$C3#$A3'o');
  FIWorker.Work;
  CheckEquals('a:' + #$C3#$A7#$C3#$A3'o', FLog[0]);
end;

procedure TTestCastaliaQueue.WorkerNeedsAStore;
var
  W: IJobWorker;
  N: Integer;
begin
  W := TJobWorker.Create(nil);
  N := 0;
  try W.WorkOne; except on EQueueError do Inc(N); end;
  try W.Start; except on EQueueError do Inc(N); end;
  CheckEquals(2, N);
end;

procedure TTestCastaliaQueue.ThreadedWorkerWithFactoryDrainsAndStops;
var
  W: TJobWorker;
  IW: IJobWorker;
  S: TMemoryJobStore;
  IS_: IJobStore;
  I: Integer;
begin
  S := TMemoryJobStore.Create;                           { real clock }
  IS_ := S;
  W := TJobWorker.Create(nil);
  IW := W;
  W.StoreFactory := MakeStore;
  FIStore := IS_;                                        { what MakeStore hands the thread }
  W.PollMs := 50;
  IW.Handle('count', Count);
  FDone := 0;
  for I := 1 to 5 do IS_.Push('count', '');
  IW.Start;
  Check(IW.Started);
  for I := 1 to 100 do
  begin
    if FDone >= 5 then Break;
    Sleep(50);
  end;
  IW.Stop;
  Check(not IW.Started);
  CheckEquals(5, FDone);
  CheckEquals(0, IS_.Waiting);
  IS_.Push('count', '');
  Sleep(200);
  CheckEquals(5, FDone, 'nothing runs after Stop');
end;

initialization
  RegisterTest(TTestCastaliaQueue.Suite);

end.
