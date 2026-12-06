unit CastaliaQueue;

{$I Castalia.inc}

{ Background job queue (ROADMAP phase 6, see docs/queue.md): push work from a request,
  run it later on a worker thread.

      Store := TMemoryJobStore.Create;                 // IJobStore; or TDbJobStore (CastaliaQueueDb)
      Store.Push('send-welcome', 'id=7');              // name + payload (TCString), runs asap
      Store.Push('report', 'month=11', 3600);          // ... or in an hour
      Store.Push('sync', '', 0, 5);                    // ... with up to 5 attempts (default 3)

      Worker := TJobWorker.Create(Store);              // IJobWorker once assigned to one
      Worker.Handle('send-welcome', SendWelcome);      // procedure(AJob: TJob) of object
      Worker.Start;                                    // polling thread; Stop waits for the job

  Delivery is at least once: a job is reserved (its attempt counted), run, then removed.
  A handler that raises (or a job nobody handles) is retried after RetryBaseSeconds *
  2^(attempt-1), at most one hour; after MaxAttempts it is kept as failed (with its last
  error) for inspection, RetryFailed or PurgeFailed. A job whose worker died stays
  reserved until VisibilitySeconds (default 300) pass, then another reservation takes
  it, so write handlers to be repeatable and shorter than that.
  Work/WorkOne run jobs on the calling thread (tests, a CLI command); Start runs a
  thread that polls every PollMs (default 1000) and goes straight on while jobs are due.

  Threads: TMemoryJobStore is thread-safe. A database connection is not, so for a
  threaded worker set StoreFactory: it is called on the worker thread (once, and again
  after a store failure) and returns that thread's own store. Push from request threads
  with their own connection's store.
  Times are UTC seconds (Unix epoch) from the store's Clock, so tests move time by
  setting Clock and never sleep. Handlers run on the worker thread, outside any request
  scope: make a TCastaliaScope yourself when you need the container.
  Events (optional): 'queue.processed' (payload job name) and 'queue.failed' (payload
  'name #id (attempt n/m, will retry in Ns | gave up): error'). OnError gets failures too. }

interface

uses
  SysUtils, Classes, Contnrs, SyncObjs, Windows, CastaliaStrings, CastaliaEvents;

const
  DefaultMaxAttempts = 3;
  MaxJobAttempts = 100;
  MaxRetryDelaySeconds = 3600;
  MaxJobErrorBytes = 500;

type
  EQueueError = class(Exception);
  { Raised by a handler that knows a retry cannot help: the job is kept as failed at once. }
  EJobFatal = class(Exception);

  TJob = class
  public
    Id: Int64;
    Name: TCString;
    Payload: TCString;
    { Counted when the job is reserved: 1 during its first run. }
    Attempts: Integer;
    MaxAttempts: Integer;
    LastError: TCString;
    { Unix seconds; 0 unless the job is failed. }
    FailedAt: Int64;
  end;

  TQueueClock = function: Int64 of object;
  TJobHandler = procedure(AJob: TJob) of object;
  TJobErrorProc = procedure(const AJob, AMessage: TCString) of object;

  IJobStore = interface
    ['{4A8F1C36-D2B7-4E95-8C03-71B5E9A6F2D4}']
    { Returns the new id. ADelaySeconds >= 0; AMaxAttempts 0 = DefaultMaxAttempts,
      else 1..MaxJobAttempts. Names: letters, digits and "_-.:", 1..100. }
    function Push(const AName, APayload: TCString; ADelaySeconds: Integer = 0;
      AMaxAttempts: Integer = 0): Int64;
    { The oldest job that is due and not reserved (or whose reservation is older than
      AVisibilitySeconds), reserved for the caller with Attempts counted; nil when there
      is none. The caller frees it. }
    function Reserve(AVisibilitySeconds: Integer): TJob;
    procedure Complete(AId: Int64);
    { Back to waiting, due after ADelaySeconds. }
    procedure Retry(AId: Int64; ADelaySeconds: Integer; const AError: TCString);
    { Gives up: kept as failed. }
    procedure Bury(AId: Int64; const AError: TCString);
    { Jobs not failed yet (due, delayed or reserved). }
    function Waiting: Integer;
    function Failed: Integer;
    { The failed jobs, oldest first, in a list the caller frees (it owns the TJobs). }
    function FailedJobs: TObjectList;
    { Failed jobs go back to waiting with their attempts reset; returns how many. }
    function RetryFailed: Integer;
    function PurgeFailed: Integer;
    { Unix seconds from the store's clock. }
    function Now: Int64;
  end;

  { Shared by the stores: the clock. }
  TJobStoreBase = class(TInterfacedObject)
  private
    FClock: TQueueClock;
  protected
    function CheckPush(const AName: TCString; ADelaySeconds: Integer;
      AMaxAttempts: Integer): Integer;
  public
    function Now: Int64;
    { nil = the system clock (UTC). }
    property Clock: TQueueClock read FClock write FClock;
  end;

  TMemoryJobStore = class(TJobStoreBase, IJobStore)
  private
    FLock: TCriticalSection;
    FJobs: TObjectList;           { of TMemJob, in push order, owned }
    FNextId: Int64;
    function Find(AId: Int64): TObject;
  public
    constructor Create;
    destructor Destroy; override;
    function Push(const AName, APayload: TCString; ADelaySeconds: Integer = 0;
      AMaxAttempts: Integer = 0): Int64;
    function Reserve(AVisibilitySeconds: Integer): TJob;
    procedure Complete(AId: Int64);
    procedure Retry(AId: Int64; ADelaySeconds: Integer; const AError: TCString);
    procedure Bury(AId: Int64; const AError: TCString);
    function Waiting: Integer;
    function Failed: Integer;
    function FailedJobs: TObjectList;
    function RetryFailed: Integer;
    function PurgeFailed: Integer;
  end;

  TJobStoreFactory = function: IJobStore of object;

  IJobWorker = interface
    ['{9D3B6E21-5F08-4A7C-B1E4-2C8A0F57D396}']
    { Names are case-insensitive, same rules as Push. One handler per name. }
    procedure Handle(const AName: TCString; AHandler: TJobHandler);
    { Runs one due job on this thread; False when there was none. }
    function WorkOne: Boolean;
    { Runs due jobs until none is left; returns how many ran. }
    function Work: Integer;
    procedure Start;
    procedure Stop;
    function Started: Boolean;
  end;

  TJobWorker = class(TInterfacedObject, IJobWorker)
  private
    FLock: TCriticalSection;
    FStore: IJobStore;
    FFactory: TJobStoreFactory;
    FHandlers: TStringList;       { lower-case name -> THandlerBox, sorted, owned }
    FThread: TThread;
    FOnError: TJobErrorProc;
    FEvents: IEventDispatcher;
    FRetryBase: Integer;
    FVisibility: Integer;
    FPollMs: Integer;
    function FindHandler(const AName: string; out AHandler: TJobHandler): Boolean;
    function BackoffSeconds(AAttempt: Integer): Integer;
    function WorkOneWith(const AStore: IJobStore): Boolean;
    procedure Report(const AJob: TJob; AFailed: Boolean; const AText: string);
    procedure ReportError(const AWhat, AMessage: string);
    function OpenStore: IJobStore;
    function StoreForCaller: IJobStore;
  public
    { AStore may be nil when StoreFactory is set (threaded use only). }
    constructor Create(const AStore: IJobStore);
    destructor Destroy; override;
    procedure Handle(const AName: TCString; AHandler: TJobHandler);
    function WorkOne: Boolean;
    function Work: Integer;
    procedure Start;
    procedure Stop;
    function Started: Boolean;
    { Called on the worker thread; its result is that thread's store. }
    property StoreFactory: TJobStoreFactory read FFactory write FFactory;
    property OnError: TJobErrorProc read FOnError write FOnError;
    property Events: IEventDispatcher read FEvents write FEvents;
    { Retry delay before doubling; 0 = retry at once. Default 10. }
    property RetryBaseSeconds: Integer read FRetryBase write FRetryBase;
    { How long a reserved job is left to its worker. Default 300. }
    property VisibilitySeconds: Integer read FVisibility write FVisibility;
    property PollMs: Integer read FPollMs write FPollMs;
  end;

{ Unix seconds, UTC. }
function QueueUnixNow: Int64;
function ValidJobName(const AName: string): Boolean;
{ Cuts an error text to MaxJobErrorBytes. }
function ClipJobError(const AText: TCString): TCString;

implementation

type
  TMemJob = class(TJob)
  public
    AvailableAt: Int64;
    ReservedAt: Int64;            { 0 = not reserved }
    IsFailed: Boolean;
    function Copy: TJob;
  end;

  THandlerBox = class
    Handler: TJobHandler;
  end;

  TJobWorkerThread = class(TThread)
  private
    FOwner: TJobWorker;
    FStop: TEvent;
  protected
    procedure Execute; override;
  public
    constructor Create(AOwner: TJobWorker);
    destructor Destroy; override;
    procedure Quit;
  end;

function QueueUnixNow: Int64;
var
  ST: TSystemTime;
begin
  Windows.GetSystemTime(ST);
  Result := Round((SystemTimeToDateTime(ST) - 25569) * 86400);
end;

function ValidJobName(const AName: string): Boolean;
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

function ClipJobError(const AText: TCString): TCString;
begin
  Result := Copy(AText, 1, MaxJobErrorBytes);
end;

{ TMemJob }

function TMemJob.Copy: TJob;
begin
  Result := TJob.Create;
  Result.Id := Id;
  Result.Name := Name;
  Result.Payload := Payload;
  Result.Attempts := Attempts;
  Result.MaxAttempts := MaxAttempts;
  Result.LastError := LastError;
  Result.FailedAt := FailedAt;
end;

{ TJobStoreBase }

function TJobStoreBase.Now: Int64;
begin
  if Assigned(FClock) then
    Result := FClock
  else
    Result := QueueUnixNow;
end;

{ Validates a Push; returns the attempts to store. }
function TJobStoreBase.CheckPush(const AName: TCString; ADelaySeconds,
  AMaxAttempts: Integer): Integer;
begin
  if not ValidJobName(AName) then
    raise EQueueError.Create('Bad job name "' + AName + '": use 1..100 letters, digits and _-.:');
  if ADelaySeconds < 0 then
    raise EQueueError.Create('Job delay cannot be negative');
  if (AMaxAttempts < 0) or (AMaxAttempts > MaxJobAttempts) then
    raise EQueueError.CreateFmt('Job attempts must be 1..%d', [MaxJobAttempts]);
  if AMaxAttempts = 0 then
    Result := DefaultMaxAttempts
  else
    Result := AMaxAttempts;
end;

{ TMemoryJobStore }

constructor TMemoryJobStore.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FJobs := TObjectList.Create(True);
  FNextId := 1;
end;

destructor TMemoryJobStore.Destroy;
begin
  FJobs.Free;
  FLock.Free;
  inherited;
end;

function TMemoryJobStore.Find(AId: Int64): TObject;
var
  I: Integer;
begin
  for I := 0 to FJobs.Count - 1 do
    if TMemJob(FJobs[I]).Id = AId then
    begin
      Result := FJobs[I];
      Exit;
    end;
  Result := nil;
end;

function TMemoryJobStore.Push(const AName, APayload: TCString; ADelaySeconds,
  AMaxAttempts: Integer): Int64;
var
  J: TMemJob;
  Max: Integer;
begin
  Max := CheckPush(AName, ADelaySeconds, AMaxAttempts);
  J := TMemJob.Create;
  J.Name := AName;
  J.Payload := APayload;
  J.MaxAttempts := Max;
  J.AvailableAt := Now + ADelaySeconds;
  FLock.Enter;
  try
    J.Id := FNextId;
    Inc(FNextId);
    FJobs.Add(J);
    Result := J.Id;
  finally
    FLock.Leave;
  end;
end;

function TMemoryJobStore.Reserve(AVisibilitySeconds: Integer): TJob;
var
  I: Integer;
  J: TMemJob;
  T: Int64;
begin
  Result := nil;
  T := Now;
  FLock.Enter;
  try
    for I := 0 to FJobs.Count - 1 do
    begin
      J := TMemJob(FJobs[I]);
      if J.IsFailed or (J.AvailableAt > T) then Continue;
      if (J.ReservedAt <> 0) and (J.ReservedAt > T - AVisibilitySeconds) then Continue;
      J.ReservedAt := T;
      Inc(J.Attempts);
      Result := J.Copy;
      Exit;
    end;
  finally
    FLock.Leave;
  end;
end;

procedure TMemoryJobStore.Complete(AId: Int64);
var
  J: TObject;
begin
  FLock.Enter;
  try
    J := Find(AId);
    if J <> nil then FJobs.Remove(J);
  finally
    FLock.Leave;
  end;
end;

procedure TMemoryJobStore.Retry(AId: Int64; ADelaySeconds: Integer; const AError: TCString);
var
  J: TMemJob;
begin
  FLock.Enter;
  try
    J := TMemJob(Find(AId));
    if J = nil then Exit;
    J.ReservedAt := 0;
    J.AvailableAt := Now + ADelaySeconds;
    J.LastError := ClipJobError(AError);
  finally
    FLock.Leave;
  end;
end;

procedure TMemoryJobStore.Bury(AId: Int64; const AError: TCString);
var
  J: TMemJob;
begin
  FLock.Enter;
  try
    J := TMemJob(Find(AId));
    if J = nil then Exit;
    J.ReservedAt := 0;
    J.IsFailed := True;
    J.FailedAt := Now;
    J.LastError := ClipJobError(AError);
  finally
    FLock.Leave;
  end;
end;

function TMemoryJobStore.Waiting: Integer;
var
  I: Integer;
begin
  Result := 0;
  FLock.Enter;
  try
    for I := 0 to FJobs.Count - 1 do
      if not TMemJob(FJobs[I]).IsFailed then Inc(Result);
  finally
    FLock.Leave;
  end;
end;

function TMemoryJobStore.Failed: Integer;
begin
  FLock.Enter;
  try
    Result := FJobs.Count;
  finally
    FLock.Leave;
  end;
  Result := Result - Waiting;
end;

function TMemoryJobStore.FailedJobs: TObjectList;
var
  I: Integer;
begin
  Result := TObjectList.Create(True);
  FLock.Enter;
  try
    for I := 0 to FJobs.Count - 1 do
      if TMemJob(FJobs[I]).IsFailed then Result.Add(TMemJob(FJobs[I]).Copy);
  finally
    FLock.Leave;
  end;
end;

function TMemoryJobStore.RetryFailed: Integer;
var
  I: Integer;
  J: TMemJob;
begin
  Result := 0;
  FLock.Enter;
  try
    for I := 0 to FJobs.Count - 1 do
    begin
      J := TMemJob(FJobs[I]);
      if not J.IsFailed then Continue;
      J.IsFailed := False;
      J.FailedAt := 0;
      J.Attempts := 0;
      J.ReservedAt := 0;
      J.AvailableAt := Now;
      Inc(Result);
    end;
  finally
    FLock.Leave;
  end;
end;

function TMemoryJobStore.PurgeFailed: Integer;
var
  I: Integer;
begin
  Result := 0;
  FLock.Enter;
  try
    for I := FJobs.Count - 1 downto 0 do
      if TMemJob(FJobs[I]).IsFailed then
      begin
        FJobs.Delete(I);
        Inc(Result);
      end;
  finally
    FLock.Leave;
  end;
end;

{ TJobWorkerThread }

constructor TJobWorkerThread.Create(AOwner: TJobWorker);
begin
  FOwner := AOwner;
  FStop := TEvent.Create(nil, True, False, '');
  inherited Create(False);
end;

destructor TJobWorkerThread.Destroy;
begin
  FStop.Free;
  inherited;
end;

procedure TJobWorkerThread.Quit;
begin
  Terminate;
  FStop.SetEvent;
end;

procedure TJobWorkerThread.Execute;
var
  Store: IJobStore;
  Busy: Boolean;
begin
  Store := nil;
  try
    while not Terminated do
    begin
      Busy := False;
      try
        if Store = nil then Store := FOwner.OpenStore;
        Busy := FOwner.WorkOneWith(Store);
      except
        on E: Exception do
        begin
          Store := nil;            { a broken connection: open a fresh one next time }
          FOwner.ReportError('(worker)', E.ClassName + ': ' + E.Message);
        end;
      end;
      if not Busy then
        if FStop.WaitFor(FOwner.FPollMs) <> wrTimeout then Break;
    end;
  finally
    Store := nil;
  end;
end;

{ TJobWorker }

constructor TJobWorker.Create(const AStore: IJobStore);
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FHandlers := TStringList.Create;
  FHandlers.Sorted := True;
  FHandlers.Duplicates := dupError;
  FStore := AStore;
  FRetryBase := 10;
  FVisibility := 300;
  FPollMs := 1000;
end;

destructor TJobWorker.Destroy;
var
  I: Integer;
begin
  Stop;
  for I := 0 to FHandlers.Count - 1 do FHandlers.Objects[I].Free;
  FHandlers.Free;
  FLock.Free;
  inherited;
end;

procedure TJobWorker.Handle(const AName: TCString; AHandler: TJobHandler);
var
  B: THandlerBox;
begin
  if not ValidJobName(AName) then
    raise EQueueError.Create('Bad job name "' + AName + '"');
  if not Assigned(AHandler) then
    raise EQueueError.Create('Job "' + AName + '" has no handler');
  FLock.Enter;
  try
    if FHandlers.IndexOf(LowerCase(AName)) >= 0 then
      raise EQueueError.Create('Job "' + AName + '" already has a handler');
    B := THandlerBox.Create;
    B.Handler := AHandler;
    FHandlers.AddObject(LowerCase(AName), B);
  finally
    FLock.Leave;
  end;
end;

function TJobWorker.FindHandler(const AName: string; out AHandler: TJobHandler): Boolean;
var
  I: Integer;
begin
  FLock.Enter;
  try
    I := FHandlers.IndexOf(LowerCase(AName));
    Result := I >= 0;
    if Result then AHandler := THandlerBox(FHandlers.Objects[I]).Handler;
  finally
    FLock.Leave;
  end;
end;

function TJobWorker.BackoffSeconds(AAttempt: Integer): Integer;
var
  I: Integer;
begin
  Result := FRetryBase;
  for I := 2 to AAttempt do
  begin
    if Result >= MaxRetryDelaySeconds then Break;
    Result := Result * 2;
  end;
  if Result > MaxRetryDelaySeconds then Result := MaxRetryDelaySeconds;
  if Result < 0 then Result := 0;
end;

procedure TJobWorker.ReportError(const AWhat, AMessage: string);
begin
  try
    if Assigned(FOnError) then FOnError(AWhat, AMessage);
  except
    { a failing hook must not take the worker down }
  end;
end;

procedure TJobWorker.Report(const AJob: TJob; AFailed: Boolean; const AText: string);
begin
  try
    if AFailed then
    begin
      if Assigned(FOnError) then FOnError(AJob.Name, AText);
      if FEvents <> nil then FEvents.Fire('queue.failed', AText);
    end
    else if FEvents <> nil then
      FEvents.Fire('queue.processed', AJob.Name);
  except
  end;
end;

function TJobWorker.WorkOneWith(const AStore: IJobStore): Boolean;
var
  Job: TJob;
  Handler: TJobHandler;
  Err, Verdict: string;
  Delay: Integer;
  Fatal: Boolean;
begin
  Job := AStore.Reserve(FVisibility);
  Result := Job <> nil;
  if not Result then Exit;
  try
    Err := '';
    Fatal := False;
    if not FindHandler(Job.Name, Handler) then
      Err := 'EQueueError: no handler for job "' + Job.Name + '"'
    else
      try
        Handler(Job);
      except
        on E: Exception do
        begin
          Err := E.ClassName + ': ' + E.Message;
          Fatal := E is EJobFatal;
        end;
      end;
    if Err = '' then
    begin
      AStore.Complete(Job.Id);
      Report(Job, False, '');
    end
    else if Fatal or (Job.Attempts >= Job.MaxAttempts) then
    begin
      AStore.Bury(Job.Id, Err);
      Report(Job, True, Format('%s #%d (attempt %d/%d, gave up): %s',
        [Job.Name, Job.Id, Job.Attempts, Job.MaxAttempts, Err]));
    end
    else
    begin
      Delay := BackoffSeconds(Job.Attempts);
      AStore.Retry(Job.Id, Delay, Err);
      Verdict := Format('will retry in %ds', [Delay]);
      Report(Job, True, Format('%s #%d (attempt %d/%d, %s): %s',
        [Job.Name, Job.Id, Job.Attempts, Job.MaxAttempts, Verdict, Err]));
    end;
  finally
    Job.Free;
  end;
end;

function TJobWorker.OpenStore: IJobStore;
begin
  if Assigned(FFactory) then
    Result := FFactory
  else
    Result := FStore;
end;

{ The store for calls made on the caller's own thread. }
function TJobWorker.StoreForCaller: IJobStore;
begin
  Result := FStore;
  if Result = nil then
    if Assigned(FFactory) then
      Result := FFactory
    else
      raise EQueueError.Create('The worker has no store: pass one to Create or set StoreFactory');
end;

function TJobWorker.WorkOne: Boolean;
begin
  Result := WorkOneWith(StoreForCaller);
end;

function TJobWorker.Work: Integer;
var
  S: IJobStore;
begin
  Result := 0;
  S := StoreForCaller;
  while WorkOneWith(S) do Inc(Result);
end;

procedure TJobWorker.Start;
begin
  if (FStore = nil) and not Assigned(FFactory) then
    raise EQueueError.Create('The worker has no store: pass one to Create or set StoreFactory');
  FLock.Enter;
  try
    if FThread = nil then FThread := TJobWorkerThread.Create(Self);
  finally
    FLock.Leave;
  end;
end;

procedure TJobWorker.Stop;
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
  TJobWorkerThread(Th).Quit;
  Th.WaitFor;
  Th.Free;
end;

function TJobWorker.Started: Boolean;
begin
  Result := FThread <> nil;
end;

end.
