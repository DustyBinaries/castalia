unit CastaliaQueueDb;

{$I Castalia.inc}

{ A job store on the data layer (see docs/queue.md): jobs survive a restart and several
  workers (threads or processes) can share one table.

      RegisterQueueMigrations(Migrator);               // creates castalia_jobs (+ index)
      Store := TDbJobStore.Create(Db);                 // IJobStore over one IConnection

  An IConnection is not thread safe, so a store belongs to one thread: push from a
  request with a store made on Database(Req.Scope), and give a threaded TJobWorker a
  StoreFactory that opens its own connection and returns a TDbJobStore on it.

  Table castalia_jobs: id, name, payload, attempts, max_attempts, available_at,
  reserved_at, failed_at, last_error, created_at (the times are Unix seconds, UTC, so
  there is nothing dialect specific to compare). Reserve picks the oldest due job and
  claims it with one UPDATE that only succeeds while nobody else changed it (matching
  its id and attempts), so two workers never get the same job; it looks again when it
  loses. Firebird note: create the table and its index in separate migrations, as
  RegisterQueueMigrations does. }

interface

uses
  SysUtils, Contnrs, Variants, CastaliaStrings, CastaliaData, CastaliaQuery, CastaliaSchema,
  CastaliaMigrate, CastaliaQueue;

const
  JobsTable = 'castalia_jobs';

type
  TDbJobStore = class(TJobStoreBase, IJobStore)
  private
    FDb: IConnection;
    function RowToJob(ARow: TCastaliaRow): TJob;
    function Jobs: IQuery;
  public
    constructor Create(ADb: IConnection);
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

  TCreateJobsTable = class(TMigration)
  public
    function Name: TCString; override;
    procedure Up(ASchema: TSchema); override;
    procedure Down(ASchema: TSchema); override;
  end;

  TIndexJobsDue = class(TMigration)
  public
    function Name: TCString; override;
    procedure Up(ASchema: TSchema); override;
    procedure Down(ASchema: TSchema); override;
  end;

{ Adds both migrations (names start with 2026_01_01, so they sort before an app's own
  later ones). }
procedure RegisterQueueMigrations(AMigrator: TMigrator);

implementation

const
  { Reserve gives up looking after this many lost races in a row. }
  ReserveTries = 5;

constructor TDbJobStore.Create(ADb: IConnection);
begin
  inherited Create;
  if ADb = nil then
    raise EQueueError.Create('TDbJobStore needs a connection');
  FDb := ADb;
end;

function TDbJobStore.Jobs: IQuery;
begin
  Result := Table(FDb, JobsTable);
end;

function TDbJobStore.RowToJob(ARow: TCastaliaRow): TJob;
begin
  Result := TJob.Create;
  Result.Id := ARow.AsInteger('id');
  Result.Name := ARow.AsString('name');
  Result.Payload := ARow.AsString('payload');
  Result.Attempts := ARow.AsInteger('attempts');
  Result.MaxAttempts := ARow.AsInteger('max_attempts');
  Result.LastError := ARow.AsString('last_error');
  if ARow.IsNull('failed_at') then
    Result.FailedAt := 0
  else
    Result.FailedAt := ARow.AsInteger('failed_at');
end;

function TDbJobStore.Push(const AName, APayload: TCString; ADelaySeconds,
  AMaxAttempts: Integer): Int64;
var
  Max: Integer;
  T: Int64;
begin
  Max := CheckPush(AName, ADelaySeconds, AMaxAttempts);
  T := Now;
  Result := Jobs.Insert(['name', AName, 'payload', APayload, 'attempts', 0,
    'max_attempts', Max, 'available_at', T + ADelaySeconds, 'created_at', T]);
end;

function TDbJobStore.Reserve(AVisibilitySeconds: Integer): TJob;
const
  NotTaken = '(reserved_at is null or reserved_at <= ?)';
var
  Tries: Integer;
  T: Int64;
  Row: TCastaliaRow;
  Id, Attempts: Int64;
begin
  Result := nil;
  for Tries := 1 to ReserveTries do
  begin
    T := Now;
    Row := Jobs.WhereNull('failed_at').Where('available_at', '<=', T)
      .WhereRaw(NotTaken, [T - AVisibilitySeconds]).OrderBy('id').First;
    if Row = nil then Exit;
    try
      Id := Row.AsInteger('id');
      Attempts := Row.AsInteger('attempts');
      if Jobs.Where('id', Id).Where('attempts', Attempts).WhereNull('failed_at')
        .WhereRaw(NotTaken, [T - AVisibilitySeconds])
        .Update(['reserved_at', T, 'attempts', Attempts + 1]) = 1 then
      begin
        Result := RowToJob(Row);
        Result.Attempts := Attempts + 1;
        Exit;
      end;
    finally
      Row.Free;
    end;
  end;
end;

procedure TDbJobStore.Complete(AId: Int64);
begin
  Jobs.Where('id', AId).Delete;
end;

procedure TDbJobStore.Retry(AId: Int64; ADelaySeconds: Integer; const AError: TCString);
begin
  Jobs.Where('id', AId).Update(['reserved_at', Null, 'available_at', Now + ADelaySeconds,
    'last_error', ClipJobError(AError)]);
end;

procedure TDbJobStore.Bury(AId: Int64; const AError: TCString);
begin
  Jobs.Where('id', AId).Update(['reserved_at', Null, 'failed_at', Now,
    'last_error', ClipJobError(AError)]);
end;

function TDbJobStore.Waiting: Integer;
begin
  Result := Jobs.WhereNull('failed_at').Count;
end;

function TDbJobStore.Failed: Integer;
begin
  Result := Jobs.WhereNotNull('failed_at').Count;
end;

function TDbJobStore.FailedJobs: TObjectList;
var
  Rows: TCastaliaRows;
  I: Integer;
begin
  Result := TObjectList.Create(True);
  try
    Rows := Jobs.WhereNotNull('failed_at').OrderBy('id').Get;
    try
      for I := 0 to Rows.Count - 1 do Result.Add(RowToJob(Rows.Row(I)));
    finally
      Rows.Free;
    end;
  except
    Result.Free;
    raise;
  end;
end;

function TDbJobStore.RetryFailed: Integer;
begin
  Result := Jobs.WhereNotNull('failed_at').Update(['failed_at', Null, 'reserved_at', Null,
    'attempts', 0, 'available_at', Now]);
end;

function TDbJobStore.PurgeFailed: Integer;
begin
  Result := Jobs.WhereNotNull('failed_at').Delete;
end;

{ Migrations }

function TCreateJobsTable.Name: TCString;
begin
  Result := '2026_01_01_000001_create_castalia_jobs_table';
end;

procedure TCreateJobsTable.Up(ASchema: TSchema);
begin
  ASchema.CreateTable(JobsTable)
    .Id
    .Str('name', 100).NotNull
    .Text('payload')
    .Int('attempts').Default(0).NotNull
    .Int('max_attempts').Default(3).NotNull
    .BigInt('available_at').NotNull
    .BigInt('reserved_at')
    .BigInt('failed_at')
    .Str('last_error', MaxJobErrorBytes)
    .BigInt('created_at').NotNull
    .Run;
end;

procedure TCreateJobsTable.Down(ASchema: TSchema);
begin
  ASchema.DropTable(JobsTable);
end;

function TIndexJobsDue.Name: TCString;
begin
  Result := '2026_01_01_000002_index_castalia_jobs_due';
end;

procedure TIndexJobsDue.Up(ASchema: TSchema);
begin
  ASchema.CreateIndex('castalia_jobs_due', JobsTable, 'available_at');
end;

procedure TIndexJobsDue.Down(ASchema: TSchema);
begin
  ASchema.DropIndex('castalia_jobs_due');
end;

procedure RegisterQueueMigrations(AMigrator: TMigrator);
begin
  AMigrator.Add(TCreateJobsTable.Create);
  AMigrator.Add(TIndexJobsDue.Create);
end;

end.
