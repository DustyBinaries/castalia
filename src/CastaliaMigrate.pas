unit CastaliaMigrate;

{$I Castalia.inc}

{ Versioned migrations (ROADMAP phase 5, see docs/data.md).

  A migration is a class, compiled into the app (Delphi cannot load classes at run
  time), with a sortable Name and Up/Down written against TSchema:

      TCreatePosts = class(TMigration)
        function Name: TCString; override;            // '2026_12_04_000001_create_posts'
        procedure Up(ASchema: TSchema); override;
        procedure Down(ASchema: TSchema); override;
      end;

      Migrator := TMigrator.Create(Db);
      Migrator.Add(TCreatePosts.Create);               // the migrator owns it
      Migrator.Migrate;                                // runs what has not run yet

  Applied migrations are recorded in the table castalia_migrations (created on demand)
  with a batch number: one Migrate call is one batch, and Rollback undoes whole batches,
  newest first, running Down in reverse order. Each migration runs in its own
  transaction together with its history row, so a failure leaves nothing half done and
  stops the run with EMigrationError (the ones before it stay applied). Firebird note:
  objects made by DDL are only usable after the transaction commits, so do not create a
  table and fill it in the same migration. Pending migrations are applied in name order
  even when a later one already ran. A Down that is not overridden raises.

  Command line, for `magister migrate*` and for scripts: the app calls
  RunMigrationCommand(Migrator) after registering migrations and before Start, and
  starts with one of
      -castalia-migrate            apply pending migrations
      -castalia-migrate-rollback   undo the last batch (-castalia-migrate-rollback=N: N batches)
      -castalia-migrate-status     list every migration, applied or pending
  It prints what happened, sets the exit code (1 on error) and returns True. }

interface

uses
  SysUtils, Classes, Contnrs, Variants, CastaliaStrings, CastaliaData, CastaliaQuery,
  CastaliaSchema;

const
  HistoryTable = 'castalia_migrations';
  MigrateSwitch = 'castalia-migrate';
  RollbackSwitch = 'castalia-migrate-rollback';
  StatusSwitch = 'castalia-migrate-status';

type
  EMigrationError = class(EDataError);

  TMigration = class
  public
    { Unique and sortable (a date prefix works); letters, digits and '_', up to 150. }
    function Name: TCString; virtual; abstract;
    procedure Up(ASchema: TSchema); virtual; abstract;
    { The default raises EMigrationError: the migration cannot be rolled back. }
    procedure Down(ASchema: TSchema); virtual;
  end;

  TMigrator = class
  private
    FDb: IConnection;
    FSchema: TSchema;
    FList: TObjectList;          { of TMigration, sorted by name, owned }
    FLog: TStrings;
    procedure Say(const AText: string);
    procedure EnsureHistory;
    function LoadRan: TStringList;          { Name=Batch, ordered by name }
    function IndexOfName(const AName: string): Integer;
    procedure RunUp(AMigration: TMigration; ABatch: Integer);
    procedure RunDown(AMigration: TMigration);
  public
    constructor Create(ADb: IConnection);
    destructor Destroy; override;
    { Takes ownership. Raises EMigrationError for a bad or duplicate name. }
    procedure Add(AMigration: TMigration);
    { Applies every pending migration as one new batch; returns how many ran. }
    function Migrate: Integer;
    { Undoes the last ASteps batches; returns how many migrations were undone. }
    function Rollback(ASteps: Integer = 1): Integer;
    { One line per migration: "[x] name (batch 2)" or "[ ] name". }
    procedure Status(AOut: TStrings);
    function PendingCount: Integer;
    { Progress messages go here when set (not owned). }
    property Log: TStrings read FLog write FLog;
  end;

{ See the unit comment. }
function RunMigrationCommand(AMigrator: TMigrator): Boolean;

implementation

procedure TMigration.Down(ASchema: TSchema);
begin
  raise EMigrationError.Create('Migration ' + Name + ' cannot be rolled back (no Down)');
end;

function ValidName(const AName: string): Boolean;
var
  I: Integer;
begin
  Result := (AName <> '') and (Length(AName) <= 150);
  if Result then
    for I := 1 to Length(AName) do
      if not (AName[I] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) then
      begin
        Result := False;
        Exit;
      end;
end;

{ ---- TMigrator ---- }

constructor TMigrator.Create(ADb: IConnection);
begin
  inherited Create;
  FDb := ADb;
  FSchema := TSchema.Create(ADb);
  FList := TObjectList.Create(True);
end;

destructor TMigrator.Destroy;
begin
  FList.Free;
  FSchema.Free;
  inherited;
end;

procedure TMigrator.Say(const AText: string);
begin
  if FLog <> nil then FLog.Add(AText);
end;

function TMigrator.IndexOfName(const AName: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to FList.Count - 1 do
    if TMigration(FList[I]).Name = AName then
    begin
      Result := I;
      Exit;
    end;
end;

procedure TMigrator.Add(AMigration: TMigration);
var
  N: string;
  I: Integer;
begin
  N := AMigration.Name;
  try
    if not ValidName(N) then
      raise EMigrationError.Create('Bad migration name "' + N +
        '": use letters, digits and _ (at most 150)');
    if IndexOfName(N) >= 0 then
      raise EMigrationError.Create('Duplicate migration name: ' + N);
  except
    AMigration.Free;
    raise;
  end;
  I := 0;
  while (I < FList.Count) and (CompareStr(TMigration(FList[I]).Name, N) < 0) do Inc(I);
  FList.Insert(I, AMigration);
end;

procedure TMigrator.EnsureHistory;
begin
  if FSchema.HasTable(HistoryTable) then Exit;
  FSchema.CreateTable(HistoryTable)
    .Str('migration', 150).NotNull.Unique
    .Int('batch').NotNull
    .Timestamp('ran_at').NotNull
    .Run;
end;

function TMigrator.LoadRan: TStringList;
var
  Rows: TCastaliaRows;
  I: Integer;
begin
  Result := TStringList.Create;
  try
    Rows := Table(FDb, HistoryTable).OrderBy('migration').Get;
    try
      for I := 0 to Rows.Count - 1 do
        Result.Add(Rows.Row(I).AsString('migration') + '=' + IntToStr(Rows.Row(I).AsInteger('batch')));
    finally
      Rows.Free;
    end;
  except
    Result.Free;
    raise;
  end;
end;

procedure TMigrator.RunUp(AMigration: TMigration; ABatch: Integer);
var
  Tx: ITransaction;
  N: string;
begin
  N := AMigration.Name;
  Tx := FDb.BeginTransaction;
  try
    AMigration.Up(FSchema);
    Table(FDb, HistoryTable).InsertNoKey(['migration', N, 'batch', ABatch, 'ran_at', Now]);
    Tx.Commit;
  except
    on E: Exception do
    begin
      Tx := nil;                                 { releases it: rolls back }
      raise EMigrationError.Create('Migration ' + N + ' failed: ' + E.Message);
    end;
  end;
end;

procedure TMigrator.RunDown(AMigration: TMigration);
var
  Tx: ITransaction;
  N: string;
begin
  N := AMigration.Name;
  Tx := FDb.BeginTransaction;
  try
    AMigration.Down(FSchema);
    Table(FDb, HistoryTable).Where('migration', N).Delete;
    Tx.Commit;
  except
    on E: Exception do
    begin
      Tx := nil;
      raise EMigrationError.Create('Rollback of ' + N + ' failed: ' + E.Message);
    end;
  end;
end;

function TMigrator.Migrate: Integer;
var
  Ran: TStringList;
  I, Batch, B: Integer;
begin
  EnsureHistory;
  Ran := LoadRan;
  try
    Batch := 1;
    for I := 0 to Ran.Count - 1 do
    begin
      B := StrToIntDef(Ran.ValueFromIndex[I], 0);
      if B >= Batch then Batch := B + 1;
    end;
    Result := 0;
    for I := 0 to FList.Count - 1 do
      if Ran.IndexOfName(TMigration(FList[I]).Name) < 0 then
      begin
        Say('Migrating: ' + TMigration(FList[I]).Name);
        RunUp(TMigration(FList[I]), Batch);
        Inc(Result);
      end;
    if Result = 0 then Say('Nothing to migrate.')
    else Say('Migrated ' + IntToStr(Result) + ' (batch ' + IntToStr(Batch) + ').');
  finally
    Ran.Free;
  end;
end;

function TMigrator.Rollback(ASteps: Integer): Integer;
var
  Rows: TCastaliaRows;
  I, Seen, LastBatch, B, Idx: Integer;
  Todo: TStringList;
begin
  if ASteps < 1 then raise EMigrationError.Create('Rollback needs at least one step');
  EnsureHistory;
  Todo := TStringList.Create;
  try
    Rows := Table(FDb, HistoryTable).OrderBy('batch', 'desc').OrderBy('migration', 'desc').Get;
    try
      Seen := 0;
      LastBatch := -1;
      for I := 0 to Rows.Count - 1 do
      begin
        B := Rows.Row(I).AsInteger('batch');
        if B <> LastBatch then
        begin
          Inc(Seen);
          LastBatch := B;
        end;
        if Seen > ASteps then Break;
        Todo.Add(Rows.Row(I).AsString('migration'));
      end;
    finally
      Rows.Free;
    end;
    { every class must exist before anything is undone }
    for I := 0 to Todo.Count - 1 do
      if IndexOfName(Todo[I]) < 0 then
        raise EMigrationError.Create('No migration class named ' + Todo[I] +
          ' is registered, so it cannot be rolled back');
    Result := 0;
    for I := 0 to Todo.Count - 1 do
    begin
      Idx := IndexOfName(Todo[I]);
      Say('Rolling back: ' + Todo[I]);
      RunDown(TMigration(FList[Idx]));
      Inc(Result);
    end;
    if Result = 0 then Say('Nothing to roll back.')
    else Say('Rolled back ' + IntToStr(Result) + '.');
  finally
    Todo.Free;
  end;
end;

procedure TMigrator.Status(AOut: TStrings);
var
  Ran: TStringList;
  I, P: Integer;
  N: string;
begin
  EnsureHistory;
  Ran := LoadRan;
  try
    for I := 0 to FList.Count - 1 do
    begin
      N := TMigration(FList[I]).Name;
      P := Ran.IndexOfName(N);
      if P >= 0 then AOut.Add('[x] ' + N + ' (batch ' + Ran.ValueFromIndex[P] + ')')
      else AOut.Add('[ ] ' + N);
    end;
    for I := 0 to Ran.Count - 1 do
      if IndexOfName(Ran.Names[I]) < 0 then
        AOut.Add('[?] ' + Ran.Names[I] + ' (batch ' + Ran.ValueFromIndex[I] +
          ', no class registered)');
  finally
    Ran.Free;
  end;
end;

function TMigrator.PendingCount: Integer;
var
  Ran: TStringList;
  I: Integer;
begin
  EnsureHistory;
  Ran := LoadRan;
  try
    Result := 0;
    for I := 0 to FList.Count - 1 do
      if Ran.IndexOfName(TMigration(FList[I]).Name) < 0 then Inc(Result);
  finally
    Ran.Free;
  end;
end;

{ ---- command line ---- }

function RunMigrationCommand(AMigrator: TMigrator): Boolean;
var
  I, Steps: Integer;
  P: string;
  Lines: TStringList;
  Cmd: (cNone, cMigrate, cRollback, cStatus);
begin
  Cmd := cNone;
  Steps := 1;
  for I := 1 to ParamCount do
  begin
    P := ParamStr(I);
    if (P <> '') and (P[1] in ['-', '/']) then
    begin
      P := Copy(P, 2, MaxInt);
      if SameText(P, MigrateSwitch) then Cmd := cMigrate
      else if SameText(P, StatusSwitch) then Cmd := cStatus
      else if SameText(P, RollbackSwitch) then Cmd := cRollback
      else if SameText(Copy(P, 1, Length(RollbackSwitch) + 1), RollbackSwitch + '=') then
      begin
        Cmd := cRollback;
        Steps := StrToIntDef(Copy(P, Length(RollbackSwitch) + 2, MaxInt), 0);
      end;
    end;
  end;
  Result := Cmd <> cNone;
  if not Result then Exit;
  Lines := TStringList.Create;
  try
    AMigrator.Log := Lines;
    try
      case Cmd of
        cMigrate:  AMigrator.Migrate;
        cRollback: AMigrator.Rollback(Steps);
        cStatus:   AMigrator.Status(Lines);
      end;
    except
      on E: Exception do
      begin
        Lines.Add('error: ' + E.Message);
        ExitCode := 1;
      end;
    end;
    AMigrator.Log := nil;
    if Lines.Count > 0 then WriteLn(TrimRight(Lines.Text));
  finally
    Lines.Free;
  end;
end;

end.
