unit TestCastaliaDataAdapters;

{$I ..\src\Castalia.inc}

{ The real adapter (CastaliaDataZeos) against SQLite and, when CASTALIA_FB_DB is set,
  Firebird. Built as its own program (CastaliaDataTests.dpr, `make test-data`) so the
  main suite needs neither Zeos nor a native client library.

  Firebird: CASTALIA_FB_DB = database file on the server, CASTALIA_FB_HOST (default
  localhost), CASTALIA_FB_USER (SYSDBA), CASTALIA_FB_PASSWORD (masterkey). The tests
  create and drop a table named CASTALIA_T. }

interface

uses
  SysUtils, Contnrs, Variants, TestFramework, CastaliaStrings, CastaliaData,
  Classes, CastaliaConfig, CastaliaContainer, CastaliaDatabase,
  CastaliaQuery, CastaliaSchema, CastaliaMigrate, CastaliaDataZeos, CastaliaModel,
  CastaliaSeed, CastaliaQueue, CastaliaQueueDb, BlogMigrations, BlogSeeders, BlogPost,
  BlogComment;

type
  TAdapterTests = class(TTestCase)
  protected
    FDb: IConnection;
    function Connect: IConnection; virtual; abstract;
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure InsertReturnsKeyAndGetReadsRow;
    procedure Utf8RoundTrip;
    procedure NullAndTypes;
    procedure UpdateDeleteReportRowsAffected;
    procedure HostileValueIsStoredLiterally;
    procedure CountExistsPaginate;
    procedure TransactionCommit;
    procedure TransactionRollbackWhenReleased;
    procedure NestedTransactionRaises;
    procedure BadSqlRaisesEDataError;
    procedure FirstReturnsNilWhenNone;
  end;

  TSqliteAdapterTests = class(TAdapterTests)
  protected
    function Connect: IConnection; override;
  end;

  { Schema builder and migrator on a real database. }
  TMigrationTests = class(TTestCase)
  protected
    FDb: IConnection;
    function Connect: IConnection; virtual; abstract;
    procedure Wipe;
    procedure SetUp; override;
    procedure TearDown; override;
    function NewMigrator: TMigrator;
    function Tables(const ANames: array of string): string;
  published
    procedure SchemaTypesDefaultsAndKeys;
    procedure SchemaAlterIndexAndDrop;
    procedure MigrateRunsPendingInNameOrderAndRecordsThem;
    procedure MigrateTwiceChangesNothing;
    procedure NewMigrationsFormANewBatch;
    procedure RollbackUndoesOnlyTheLastBatch;
    procedure RollbackSeveralBatches;
    procedure FailureUndoesThatMigrationAndStops;
    procedure RollbackWithoutDownRaises;
    procedure StatusListsAppliedPendingAndUnknown;
    procedure BadAndDuplicateNamesRaise;
    procedure BlogMigrationsWork;
    procedure ModelRoundTrip;
    procedure BlogSeederIsRepeatable;
    procedure RelationsRoundTrip;
    procedure JobQueueOnTheDatabase;
  end;

  TSqliteMigrationTests = class(TMigrationTests)
  protected
    function Connect: IConnection; override;
  end;

  TFirebirdMigrationTests = class(TMigrationTests)
  protected
    function Connect: IConnection; override;
  end;

  { The config-driven factory, end to end through a container scope. }
  TZeosFactoryTests = class(TTestCase)
  private
    function MakeConfig(const ADriver, ADatabase: string): TCastaliaConfig;
  published
    procedure PerRequestConnectionFromConfig;
    procedure ScopesDoNotShareAMemoryDatabase;
    procedure UnknownDriverRaisesAtRegistration;
    procedure MissingDatabaseRaisesAtRegistration;
  end;

  TFirebirdAdapterTests = class(TAdapterTests)
  protected
    function Connect: IConnection; override;
  end;

implementation

const
  CreateSql = 'create table castalia_t (id integer not null primary key, ' +
    'title varchar(200), n integer, price double precision, flag smallint, ' +
    'created timestamp)';

function Env(const AName, ADefault: string): string;
begin
  Result := GetEnvironmentVariable(AName);
  if Result = '' then Result := ADefault;
end;

{ A 32-bit sqlite3.dll: CASTALIA_SQLITE_LIB, else one next to the exe, else the
  default search path. (Windows' winsqlite3.dll crashes Zeos 7.2.) }
function SqliteLibrary: string;
begin
  Result := GetEnvironmentVariable('CASTALIA_SQLITE_LIB');
  if (Result = '') and FileExists(ExtractFilePath(ParamStr(0)) + 'sqlite3.dll') then
    Result := ExtractFilePath(ParamStr(0)) + 'sqlite3.dll';
end;

procedure TAdapterTests.SetUp;
begin
  FDb := Connect;
  try
    FDb.Execute('drop table castalia_t', []);
  except
    on EDataError do ;   { not there yet }
  end;
  FDb.Execute(CreateSql, []);
end;

procedure TAdapterTests.TearDown;
begin
  if FDb <> nil then
    try
      FDb.Execute('drop table castalia_t', []);
    except
      on EDataError do ;
    end;
  FDb := nil;
end;

procedure TAdapterTests.InsertReturnsKeyAndGetReadsRow;
var
  Id: Int64;
  Rows: TCastaliaRows;
begin
  Id := Table(FDb, 'castalia_t').Insert(['id', 5, 'title', 'Hello', 'n', 3]);
  CheckEquals(5, Id);
  Rows := Table(FDb, 'castalia_t').Where('id', 5).Get;
  try
    CheckEquals(1, Rows.Count);
    CheckEquals('Hello', Rows.Row(0).AsString('title'));
    CheckEquals(3, Rows.Row(0).AsInteger('N'));
  finally
    Rows.Free;
  end;
end;

procedure TAdapterTests.Utf8RoundTrip;
var
  Text: string;
  Row: TCastaliaRow;
begin
  { Latin letters with tildes, an em dash and two kanji, written as explicit UTF-8 bytes
    so the source file stays ASCII }
  Text := 'A' + #$C3#$A7 + #$C3#$A3 + 'o ' + #$E2#$80#$94 + ' ' + #$E6#$97#$A5#$E6#$9C#$AC;
  Table(FDb, 'castalia_t').InsertNoKey(['id', 1, 'title', Text]);
  Row := Table(FDb, 'castalia_t').Where('id', 1).First;
  try
    CheckNotNull(Row);
    CheckEquals(Text, Row.AsString('title'));
  finally
    Row.Free;
  end;
end;

procedure TAdapterTests.NullAndTypes;
var
  Row: TCastaliaRow;
  When: TDateTime;
begin
  When := EncodeDate(2026, 12, 4) + EncodeTime(10, 30, 15, 0);
  Table(FDb, 'castalia_t').InsertNoKey(['id', 1, 'title', Null, 'price', 2.5,
    'flag', True, 'created', When]);
  Row := Table(FDb, 'castalia_t').Where('id', 1).First;
  try
    Check(Row.IsNull('title'));
    Check(Row.IsNull('n'));
    CheckEquals(2.5, Row.AsFloat('price'), 0.0001);
    Check(Row.AsBoolean('flag'));
    CheckEquals(When, Row.AsDateTime('created'), 1 / 86400);
  finally
    Row.Free;
  end;
  { NULL in a filter becomes IS NULL }
  CheckEquals(1, Table(FDb, 'castalia_t').Where('title', Null).Count);
end;

procedure TAdapterTests.UpdateDeleteReportRowsAffected;
begin
  Table(FDb, 'castalia_t').InsertNoKey(['id', 1, 'n', 1]);
  Table(FDb, 'castalia_t').InsertNoKey(['id', 2, 'n', 1]);
  Table(FDb, 'castalia_t').InsertNoKey(['id', 3, 'n', 2]);
  CheckEquals(2, Table(FDb, 'castalia_t').Where('n', 1).Update(['title', 'x']));
  CheckEquals(0, Table(FDb, 'castalia_t').Where('id', 99).Update(['title', 'y']));
  CheckEquals(1, Table(FDb, 'castalia_t').Where('id', 3).Delete);
  CheckEquals(2, Table(FDb, 'castalia_t').Count);
end;

procedure TAdapterTests.HostileValueIsStoredLiterally;
var
  Evil: string;
  Row: TCastaliaRow;
begin
  Evil := '''); DROP TABLE castalia_t; --';
  Table(FDb, 'castalia_t').InsertNoKey(['id', 1, 'title', Evil]);
  Row := Table(FDb, 'castalia_t').Where('title', Evil).First;
  try
    CheckNotNull(Row);
    CheckEquals(Evil, Row.AsString('title'));
  finally
    Row.Free;
  end;
  CheckEquals(1, Table(FDb, 'castalia_t').Count);
end;

procedure TAdapterTests.CountExistsPaginate;
var
  I: Integer;
  Rows: TCastaliaRows;
  Total: Int64;
begin
  for I := 1 to 25 do
    Table(FDb, 'castalia_t').InsertNoKey(['id', I, 'n', I mod 2]);
  CheckEquals(25, Table(FDb, 'castalia_t').Count);
  CheckEquals(12, Table(FDb, 'castalia_t').Where('n', 0).Count);
  Check(Table(FDb, 'castalia_t').Where('id', 25).Exists);
  Check(not Table(FDb, 'castalia_t').Where('id', 26).Exists);
  Rows := Table(FDb, 'castalia_t').OrderBy('id').Paginate(3, 10, Total);
  try
    CheckEquals(25, Total);
    CheckEquals(5, Rows.Count);
    CheckEquals(21, Rows.Row(0).AsInteger('id'));
    CheckEquals(25, Rows.Row(4).AsInteger('id'));
  finally
    Rows.Free;
  end;
end;

procedure TAdapterTests.TransactionCommit;
var
  Tx: ITransaction;
begin
  Tx := FDb.BeginTransaction;
  Check(FDb.InTransaction);
  Table(FDb, 'castalia_t').InsertNoKey(['id', 1]);
  Tx.Commit;
  Tx := nil;
  Check(not FDb.InTransaction);
  CheckEquals(1, Table(FDb, 'castalia_t').Count);
end;

procedure TAdapterTests.TransactionRollbackWhenReleased;
var
  Tx: ITransaction;
begin
  Tx := FDb.BeginTransaction;
  Table(FDb, 'castalia_t').InsertNoKey(['id', 1]);
  Tx := nil;
  Check(not FDb.InTransaction);
  CheckEquals(0, Table(FDb, 'castalia_t').Count);
  { and the connection works normally afterwards }
  Table(FDb, 'castalia_t').InsertNoKey(['id', 2]);
  CheckEquals(1, Table(FDb, 'castalia_t').Count);
end;

procedure TAdapterTests.NestedTransactionRaises;
var
  Tx: ITransaction;
begin
  Tx := FDb.BeginTransaction;
  try
    FDb.BeginTransaction;
    Fail('nested transaction must raise');
  except
    on EDataError do ;
  end;
  Tx.Rollback;
end;

procedure TAdapterTests.BadSqlRaisesEDataError;
var
  Raised: Boolean;
begin
  Raised := False;
  try
    FDb.Query('select * from no_such_table_here', []);
  except
    on E: EDataError do
    begin
      Raised := True;
      Check(Pos('no_such_table_here', E.Sql) > 0, 'Sql is kept');
    end;
  end;
  Check(Raised);
  { the connection survives the error }
  CheckEquals(0, Table(FDb, 'castalia_t').Count);
end;

procedure TAdapterTests.FirstReturnsNilWhenNone;
begin
  CheckNull(Table(FDb, 'castalia_t').Where('id', 1).First);
end;

{ ---- adapters ---- }

function TSqliteAdapterTests.Connect: IConnection;
begin
  Result := ConnectSQLite(':memory:', SqliteLibrary);
end;

function TFirebirdAdapterTests.Connect: IConnection;
begin
  Result := ConnectFirebird(Env('CASTALIA_FB_HOST', 'localhost'),
    GetEnvironmentVariable('CASTALIA_FB_DB'), Env('CASTALIA_FB_USER', 'SYSDBA'),
    Env('CASTALIA_FB_PASSWORD', 'masterkey'));
end;

{ ---- migrations ---- }

type
  TMigA = class(TMigration)
    function Name: TCString; override;
    procedure Up(ASchema: TSchema); override;
    procedure Down(ASchema: TSchema); override;
  end;

  TMigB = class(TMigration)
    function Name: TCString; override;
    procedure Up(ASchema: TSchema); override;
    procedure Down(ASchema: TSchema); override;
  end;

  TMigC = class(TMigration)
    function Name: TCString; override;
    procedure Up(ASchema: TSchema); override;
    procedure Down(ASchema: TSchema); override;
  end;

  { creates a table, then fails: the table must not survive }
  TMigBroken = class(TMigration)
    function Name: TCString; override;
    procedure Up(ASchema: TSchema); override;
  end;

  TMigNoDown = class(TMigration)
    function Name: TCString; override;
    procedure Up(ASchema: TSchema); override;
  end;

function TMigA.Name: TCString; begin Result := '2026_01_01_000001_make_mig_a'; end;
procedure TMigA.Up(ASchema: TSchema);
begin
  ASchema.CreateTable('mig_a').Id.Str('name', 50).NotNull.Run;
end;
procedure TMigA.Down(ASchema: TSchema); begin ASchema.DropTable('mig_a'); end;

function TMigB.Name: TCString; begin Result := '2026_01_01_000002_make_mig_b'; end;
procedure TMigB.Up(ASchema: TSchema);
begin
  ASchema.CreateTable('mig_b').Id.Int('n').Run;
end;
procedure TMigB.Down(ASchema: TSchema); begin ASchema.DropTable('mig_b'); end;

function TMigC.Name: TCString; begin Result := '2026_01_01_000003_make_mig_c'; end;
procedure TMigC.Up(ASchema: TSchema);
begin
  ASchema.CreateTable('mig_c').Id.Run;
end;
procedure TMigC.Down(ASchema: TSchema); begin ASchema.DropTable('mig_c'); end;

function TMigBroken.Name: TCString; begin Result := '2026_01_01_000002_broken'; end;
procedure TMigBroken.Up(ASchema: TSchema);
begin
  ASchema.CreateTable('mig_broken').Id.Run;
  ASchema.Execute('select * from this_table_does_not_exist');
end;

function TMigNoDown.Name: TCString; begin Result := '2026_01_01_000009_no_down'; end;
procedure TMigNoDown.Up(ASchema: TSchema);
begin
  ASchema.CreateTable('mig_nodown').Id.Run;
end;

type
  TMigBadName = class(TMigration)
    function Name: TCString; override;
    procedure Up(ASchema: TSchema); override;
  end;

function TMigBadName.Name: TCString; begin Result := 'not a valid name!'; end;
procedure TMigBadName.Up(ASchema: TSchema); begin end;

const
  AllTables: array[0..7] of string = ('mig_a', 'mig_b', 'mig_c', 'mig_broken',
    'mig_nodown', 'mig_types', HistoryTable, JobsTable);

procedure TMigrationTests.Wipe;
var
  I: Integer;
  S: TSchema;
begin
  S := TSchema.Create(FDb);
  try
    for I := 0 to High(AllTables) do
      if S.HasTable(AllTables[I]) then S.DropTable(AllTables[I]);
    if FDb.Dialect = dFirebird then
      for I := 0 to High(AllTables) do
        try
          FDb.Execute('drop generator "GEN_' + UpperCase(AllTables[I]) + '_ID"', []);
        except
          on EDataError do ;
        end;
    if S.HasTable('comments') then S.DropTable('comments');
    if S.HasTable('posts') then S.DropTable('posts');
  except
    on EDataError do ;
  end;
  S.Free;
end;

procedure TMigrationTests.SetUp;
begin
  FDb := Connect;
  Wipe;
end;

procedure TMigrationTests.TearDown;
begin
  if FDb <> nil then Wipe;
  FDb := nil;
end;

function TMigrationTests.NewMigrator: TMigrator;
begin
  Result := TMigrator.Create(FDb);
end;

{ the names of those tables that exist, comma separated }
function TMigrationTests.Tables(const ANames: array of string): string;
var
  I: Integer;
  S: TSchema;
begin
  Result := '';
  S := TSchema.Create(FDb);
  try
    for I := 0 to High(ANames) do
      if S.HasTable(ANames[I]) then
      begin
        if Result <> '' then Result := Result + ',';
        Result := Result + ANames[I];
      end;
  finally
    S.Free;
  end;
end;

procedure TMigrationTests.SchemaTypesDefaultsAndKeys;
var
  S: TSchema;
  Id1, Id2: Int64;
  Row: TCastaliaRow;
  Text: string;
  When: TDateTime;
begin
  Text := 'Ol' + #$C3#$A1 + ' ' + #$E6#$97#$A5#$E6#$9C#$AC + ' text';
  When := EncodeDate(2026, 12, 4) + EncodeTime(8, 15, 0, 0);
  S := TSchema.Create(FDb);
  try
    S.CreateTable('mig_types').Id
      .Str('title', 40).NotNull.Default('none')
      .Text('body')
      .Int('n').Default(7)
      .BigInt('big')
      .Float('price')
      .Bool('flag').NotNull.Default(True)
      .Date('day')
      .Timestamp('made').NotNull.Run;
    Id1 := Table(FDb, 'mig_types').Insert(['body', Text, 'made', When, 'price', 1.25,
      'big', Int64(5000000000), 'day', EncodeDate(2026, 12, 4)]);
    Id2 := Table(FDb, 'mig_types').Insert(['title', 'x', 'made', When]);
    Check(Id1 > 0, 'the database numbers the rows');
    Check(Id2 > Id1, 'and they increase');
    Row := Table(FDb, 'mig_types').Where('id', Id1).First;
    try
      CheckEquals('none', Row.AsString('title'), 'string default');
      CheckEquals(7, Row.AsInteger('n'), 'integer default');
      Check(Row.AsBoolean('flag'), 'boolean default');
      CheckEquals(Text, Row.AsString('body'), 'text round trip (UTF-8)');
      CheckEquals(1.25, Row.AsFloat('price'), 0.0001);
      CheckEquals(Int64(5000000000), Row.AsInteger('big'));
      CheckEquals(When, Row.AsDateTime('made'), 1 / 86400);
    finally
      Row.Free;
    end;
    Check(S.HasTable('mig_types'));
  finally
    S.Free;
  end;
end;

procedure TMigrationTests.SchemaAlterIndexAndDrop;
var
  S: TSchema;
  Raised: Boolean;
  Row: TCastaliaRow;
begin
  S := TSchema.Create(FDb);
  try
    S.CreateTable('mig_types').Id.Str('code', 20).NotNull.Run;
    S.AlterTable('mig_types').Int('views').Default(0).NotNull.Str('note', 30).Run;
    S.CreateIndex('mig_types_code', 'mig_types', 'code', True);
    Table(FDb, 'mig_types').InsertNoKey(['code', 'a']);
    Row := Table(FDb, 'mig_types').First;
    try
      CheckEquals(0, Row.AsInteger('views'), 'added column took its default');
      Check(Row.IsNull('note'));
    finally
      Row.Free;
    end;
    Raised := False;
    try
      Table(FDb, 'mig_types').InsertNoKey(['code', 'a']);
    except
      on EDataError do Raised := True;
    end;
    Check(Raised, 'the unique index rejects a duplicate');
    S.DropIndex('mig_types_code');
    Table(FDb, 'mig_types').InsertNoKey(['code', 'a']);      { allowed again }
    S.DropTable('mig_types');
    Check(not S.HasTable('mig_types'));
    { the Firebird generator went with the table, so the same Id can be made again }
    S.CreateTable('mig_types').Id.Int('n').Run;
    CheckEquals(1, Table(FDb, 'mig_types').Insert(['n', 1]), 'numbering starts over');
  finally
    S.Free;
  end;
end;

procedure TMigrationTests.MigrateRunsPendingInNameOrderAndRecordsThem;
var
  M: TMigrator;
  Log: TStringList;
  Rows: TCastaliaRows;
begin
  Log := TStringList.Create;
  M := NewMigrator;
  try
    M.Log := Log;
    M.Add(TMigB.Create);                      { added out of order on purpose }
    M.Add(TMigA.Create);
    CheckEquals(2, M.PendingCount);
    CheckEquals(2, M.Migrate);
    CheckEquals(0, M.PendingCount);
    CheckEquals('mig_a,mig_b', Tables(['mig_a', 'mig_b', 'mig_c']));
    Check(Pos('make_mig_a', Log[0]) > 0, 'a runs first');
    Check(Pos('make_mig_b', Log[1]) > 0, 'then b');
    Rows := Table(FDb, HistoryTable).OrderBy('migration').Get;
    try
      CheckEquals(2, Rows.Count);
      CheckEquals('2026_01_01_000001_make_mig_a', Rows.Row(0).AsString('migration'));
      CheckEquals(1, Rows.Row(0).AsInteger('batch'));
      CheckEquals(1, Rows.Row(1).AsInteger('batch'));
    finally
      Rows.Free;
    end;
  finally
    M.Free;
    Log.Free;
  end;
end;

procedure TMigrationTests.MigrateTwiceChangesNothing;
var
  M: TMigrator;
begin
  M := NewMigrator;
  try
    M.Add(TMigA.Create);
    CheckEquals(1, M.Migrate);
    CheckEquals(0, M.Migrate);
    CheckEquals(1, Table(FDb, HistoryTable).Count);
  finally
    M.Free;
  end;
end;

procedure TMigrationTests.NewMigrationsFormANewBatch;
var
  M: TMigrator;
  Row: TCastaliaRow;
begin
  M := NewMigrator;
  try
    M.Add(TMigA.Create);
    M.Migrate;
  finally
    M.Free;
  end;
  M := NewMigrator;                           { a later run of the app }
  try
    M.Add(TMigA.Create);
    M.Add(TMigB.Create);
    CheckEquals(1, M.Migrate);
  finally
    M.Free;
  end;
  Row := Table(FDb, HistoryTable).Where('migration', '2026_01_01_000002_make_mig_b').First;
  try
    CheckEquals(2, Row.AsInteger('batch'));
  finally
    Row.Free;
  end;
end;

procedure TMigrationTests.RollbackUndoesOnlyTheLastBatch;
var
  M: TMigrator;
begin
  M := NewMigrator;
  try
    M.Add(TMigA.Create);
    M.Migrate;                                { batch 1 }
    M.Add(TMigB.Create);
    M.Add(TMigC.Create);
    M.Migrate;                                { batch 2: b and c }
    CheckEquals(2, M.Rollback);
    CheckEquals('mig_a', Tables(['mig_a', 'mig_b', 'mig_c']));
    CheckEquals(1, Table(FDb, HistoryTable).Count);
    CheckEquals(2, M.PendingCount, 'b and c are pending again');
  finally
    M.Free;
  end;
end;

procedure TMigrationTests.RollbackSeveralBatches;
var
  M: TMigrator;
begin
  M := NewMigrator;
  try
    M.Add(TMigA.Create);
    M.Migrate;
    M.Add(TMigB.Create);
    M.Migrate;
    M.Add(TMigC.Create);
    M.Migrate;
    CheckEquals(2, M.Rollback(2));
    CheckEquals('mig_a', Tables(['mig_a', 'mig_b', 'mig_c']));
    CheckEquals(1, M.Rollback(10), 'asking for more batches than exist is fine');
    CheckEquals('', Tables(['mig_a', 'mig_b', 'mig_c']));
    CheckEquals(0, M.Rollback, 'nothing left');
  finally
    M.Free;
  end;
end;

procedure TMigrationTests.FailureUndoesThatMigrationAndStops;
var
  M: TMigrator;
  Msg: string;
begin
  M := NewMigrator;
  try
    M.Add(TMigA.Create);
    M.Add(TMigBroken.Create);
    M.Add(TMigC.Create);
    Msg := '';
    try
      M.Migrate;
      Fail('a failing migration must raise');
    except
      on E: EMigrationError do Msg := E.Message;
    end;
    Check(Pos('000002_broken', Msg) > 0, 'the message names the migration: ' + Msg);
    CheckEquals('mig_a', Tables(['mig_a', 'mig_broken', 'mig_c']),
      'the earlier one stays, the broken one left nothing, the later one never ran');
    CheckEquals(1, Table(FDb, HistoryTable).Count);
    CheckEquals(2, M.PendingCount);
  finally
    M.Free;
  end;
end;

procedure TMigrationTests.RollbackWithoutDownRaises;
var
  M: TMigrator;
begin
  M := NewMigrator;
  try
    M.Add(TMigNoDown.Create);
    M.Migrate;
    try
      M.Rollback;
      Fail('a migration without Down cannot be rolled back');
    except
      on EMigrationError do ;
    end;
    CheckEquals(1, Table(FDb, HistoryTable).Count, 'still recorded as applied');
    CheckEquals('mig_nodown', Tables(['mig_nodown']));
  finally
    M.Free;
  end;
end;

procedure TMigrationTests.StatusListsAppliedPendingAndUnknown;
var
  M: TMigrator;
  Out_: TStringList;
begin
  M := NewMigrator;
  try
    M.Add(TMigA.Create);
    M.Add(TMigB.Create);
    M.Migrate;
  finally
    M.Free;
  end;
  M := NewMigrator;                           { b is no longer registered, c is new }
  Out_ := TStringList.Create;
  try
    M.Add(TMigA.Create);
    M.Add(TMigC.Create);
    M.Status(Out_);
    CheckEquals(3, Out_.Count);
    CheckEquals('[x] 2026_01_01_000001_make_mig_a (batch 1)', Out_[0]);
    CheckEquals('[ ] 2026_01_01_000003_make_mig_c', Out_[1]);
    Check(Pos('[?] 2026_01_01_000002_make_mig_b', Out_[2]) = 1, Out_[2]);
    try
      M.Rollback;
      Fail('an unregistered applied migration cannot be rolled back');
    except
      on EMigrationError do ;
    end;
    CheckEquals('mig_a,mig_b', Tables(['mig_a', 'mig_b']), 'nothing was undone');
  finally
    Out_.Free;
    M.Free;
  end;
end;

procedure TMigrationTests.BadAndDuplicateNamesRaise;
var
  M: TMigrator;
begin
  M := NewMigrator;
  try
    M.Add(TMigA.Create);
    try
      M.Add(TMigA.Create);
      Fail('duplicate name must raise');
    except
      on EMigrationError do ;
    end;
    try
      M.Add(TMigBadName.Create);
      Fail('a name with spaces must raise');
    except
      on EMigrationError do ;
    end;
    CheckEquals(1, M.PendingCount, 'only the good one is registered');
  finally
    M.Free;
  end;
end;

procedure TMigrationTests.BlogMigrationsWork;
var
  M: TMigrator;
  A, B: Int64;
begin
  M := NewMigrator;
  try
    RegisterBlogMigrations(M);
    CheckEquals(3, M.Migrate, 'posts, comments, comments index');
    A := Table(FDb, 'posts').Insert(['slug', 'one', 'title', 'One', 'body', 'b',
      'created_at', Now]);
    B := Table(FDb, 'posts').Insert(['slug', 'two', 'title', 'Two', 'body', 'b',
      'published', 0, 'created_at', Now]);
    Check(B > A);
    CheckEquals(1, Table(FDb, 'posts').Where('published', 1).Count, 'published defaults to 1');
    try
      Table(FDb, 'posts').InsertNoKey(['slug', 'one', 'title', 'dup', 'body', 'b',
        'created_at', Now]);
      Fail('slug is unique');
    except
      on EDataError do ;
    end;
    CheckEquals(3, M.Rollback);
    CheckEquals('', Tables(['posts', 'comments']));
  finally
    M.Free;
  end;
end;

procedure TMigrationTests.ModelRoundTrip;
var
  M: TMigrator;
  P, Q: TPost;
  L: TModelList;
  Id: Integer;
begin
  M := NewMigrator;
  try
    RegisterBlogMigrations(M);
    M.Migrate;
    P := TPost.Create;
    try
      P.Slug := 'caf' + #$C3#$A9;
      P.Title := 'Caf' + #$C3#$A9 + ' au lait';
      P.Body := 'Long body';
      P.Published := True;
      Check(P.IsNew);
      P.Save(FDb);
      Check(not P.IsNew, 'key set by insert');
      Check(P.CreatedAt > 0, 'created_at stamped');
      Id := P.Id;
    finally
      P.Free;
    end;

    Q := TPost(FindModel(FDb, TPost, Id));
    try
      Check(Q <> nil, 'found');
      CheckEquals('Caf' + #$C3#$A9 + ' au lait', Q.Title);
      Check(Q.Published, 'published read back as boolean');
      CheckEquals(FormatDateTime('yyyy-mm-dd', Now), Q.Date);
      Q.Title := 'Changed';
      Q.Published := False;
      Q.Save(FDb);
    finally
      Q.Free;
    end;

    Q := TPost(FindModel(FDb, TPost, Id));
    try
      CheckEquals('Changed', Q.Title);
      Check(not Q.Published);
      CheckEquals('Long body', Q.Body, 'untouched columns survive an update');
    finally
      Q.Free;
    end;

    L := AllModels(TPost, ModelQuery(FDb, TPost).Where('published', 0));
    try
      CheckEquals(1, L.Count);
    finally
      L.Free;
    end;

    Q := TPost(FindModel(FDb, TPost, Id));
    try
      Q.Delete(FDb);
    finally
      Q.Free;
    end;
    Check(FindModel(FDb, TPost, Id) = nil, 'deleted');
  finally
    M.Free;
  end;
end;

procedure TMigrationTests.BlogSeederIsRepeatable;
var
  M: TMigrator;
  Seeds: TSeederRunner;
  P: TPost;
begin
  M := NewMigrator;
  Seeds := TSeederRunner.Create(FDb);
  try
    RegisterBlogMigrations(M);
    M.Migrate;
    RegisterBlogSeeders(Seeds);
    Seeds.Run;
    Seeds.Run;
    Seeds.Run('welcomepostseeder');
    CheckEquals(1, ModelQuery(FDb, TPost).Count, 'run three times, one post');
    P := TPost(FirstModel(TPost, ModelQuery(FDb, TPost).Where('slug', 'welcome')));
    try
      Check(P <> nil, 'seeded post found');
      Check(P.Published, 'published');
      Check(P.Body <> '', 'long text stored');
    finally
      P.Free;
    end;
  finally
    Seeds.Free;
    M.Free;
  end;
end;

type
  TQueueTestClock = class
  public
    Now: Int64;
    function Tick: Int64;
  end;

function TQueueTestClock.Tick: Int64;
begin
  Result := Now;
end;

var
  QueueHandled: Integer;

type
  TQueueTestHandler = class
    procedure Run(AJob: TJob);
  end;

procedure TQueueTestHandler.Run(AJob: TJob);
begin
  Inc(QueueHandled);
  if AJob.Payload = 'boom' then raise Exception.Create('boom');
end;

procedure TMigrationTests.JobQueueOnTheDatabase;
var
  M: TMigrator;
  Clk: TQueueTestClock;
  Store: TDbJobStore;
  IStore: IJobStore;
  J: TJob;
  L: TObjectList;
  Id1, Id2: Int64;
  W: TJobWorker;
  IW: IJobWorker;
  H: TQueueTestHandler;
begin
  M := NewMigrator;
  try
    RegisterQueueMigrations(M);
    CheckEquals(2, M.Migrate, 'table and index');
    Clk := TQueueTestClock.Create;
    H := TQueueTestHandler.Create;
    try
      Clk.Now := 1700000000;
      Store := TDbJobStore.Create(FDb);
      Store.Clock := Clk.Tick;
      IStore := Store;
      Id1 := IStore.Push('send', #$C3#$A7#$C3#$A3'o', 0, 2);
      Id2 := IStore.Push('later', 'x', 100000);
      Check(Id2 > Id1);
      CheckEquals(2, IStore.Waiting);
      CheckEquals(0, IStore.Failed);

      J := IStore.Reserve(300);
      Check(J <> nil);
      try
        CheckEquals(Id1, J.Id);
        CheckEquals('send', J.Name);
        CheckEquals(#$C3#$A7#$C3#$A3'o', J.Payload);
        CheckEquals(1, J.Attempts);
        CheckEquals(2, J.MaxAttempts);
      finally
        J.Free;
      end;
      Check(IStore.Reserve(300) = nil, 'reserved, and the other is delayed');

      IStore.Retry(Id1, 30, 'oops');
      CheckEquals(2, IStore.Waiting);
      Check(IStore.Reserve(300) = nil, 'retry is delayed');
      Clk.Now := Clk.Now + 30;
      J := IStore.Reserve(300);
      Check(J <> nil);
      CheckEquals(2, J.Attempts);
      J.Free;
      IStore.Bury(Id1, 'gave up');
      CheckEquals(1, IStore.Waiting);
      CheckEquals(1, IStore.Failed);
      L := IStore.FailedJobs;
      try
        CheckEquals(1, L.Count);
        CheckEquals('gave up', TJob(L[0]).LastError);
        CheckEquals(Clk.Now, TJob(L[0]).FailedAt);
      finally
        L.Free;
      end;
      CheckEquals(1, IStore.RetryFailed);
      CheckEquals(0, IStore.Failed);
      J := IStore.Reserve(300);
      Check(J <> nil);
      CheckEquals(1, J.Attempts, 'attempts were reset');
      J.Free;
      Clk.Now := Clk.Now + 299;
      Check(IStore.Reserve(300) = nil, 'still reserved');
      Clk.Now := Clk.Now + 1;
      J := IStore.Reserve(300);
      Check(J <> nil, 'a dead worker''s job is taken again');
      CheckEquals(2, J.Attempts);
      J.Free;
      IStore.Complete(Id1);
      CheckEquals(1, IStore.Waiting, 'only the delayed job is left');

      { a worker on top of it }
      IStore.Push('work', 'ok');
      IStore.Push('work', 'boom', 0, 1);
      W := TJobWorker.Create(IStore);
      IW := W;
      W.RetryBaseSeconds := 0;
      QueueHandled := 0;
      IW.Handle('work', H.Run);
      CheckEquals(2, IW.Work);
      CheckEquals(2, QueueHandled);
      CheckEquals(1, IStore.Failed);
      CheckEquals(1, IStore.PurgeFailed);
      CheckEquals(0, IStore.Failed);
      IW := nil;
    finally
      H.Free;
      Clk.Free;
    end;
    CheckEquals(2, M.Rollback);
    CheckEquals('', Tables([JobsTable]));
  finally
    M.Free;
  end;
end;
procedure TMigrationTests.RelationsRoundTrip;
var
  M: TMigrator;
  Seeds: TSeederRunner;
  Post: TPost;
  Parent: TCastaliaModel;
  C, Extra: TComment;
  L: TModelList;
begin
  M := NewMigrator;
  Seeds := TSeederRunner.Create(FDb);
  try
    RegisterBlogMigrations(M);
    M.Migrate;
    RegisterBlogSeeders(Seeds);
    Seeds.Run;
    Post := TPost(FirstModel(TPost, ModelQuery(FDb, TPost).Where('slug', 'welcome')));
    try
      Extra := TComment.Create;
      try
        Extra.PostId := Post.Id;
        Extra.Author := 'Jos' + #$C3#$A9;
        Extra.Body := 'second';
        Extra.Save(FDb);
      finally
        Extra.Free;
      end;
      { another post's comment must not show up }
      Extra := TComment.Create;
      try
        Extra.PostId := Post.Id + 1000;
        Extra.Author := 'Other';
        Extra.Body := 'elsewhere';
        Extra.Save(FDb);
      finally
        Extra.Free;
      end;

      L := AllModels(TComment, Post.HasMany(FDb, TComment).OrderBy('id'));
      try
        CheckEquals(2, L.Count, 'only this post''s comments');
        CheckEquals('Castalia', TComment(L.Model(0)).Author);
        CheckEquals('Jos' + #$C3#$A9, TComment(L.Model(1)).Author);
        CheckEquals(Post.Id, TComment(L.Model(1)).PostId);
        Parent := L.Model(1).BelongsTo(FDb, TPost);
        try
          Check(Parent <> nil, 'parent found');
          CheckEquals(Post.Id, TPost(Parent).Id);
        finally
          Parent.Free;
        end;
      finally
        L.Free;
      end;
      CheckEquals(2, Post.HasMany(FDb, TComment).Count);
      C := TComment(Post.HasOne(FDb, TComment));
      try
        Check(C <> nil, 'has one');
      finally
        C.Free;
      end;
    finally
      Post.Free;
    end;
  finally
    Seeds.Free;
    M.Free;
  end;
end;

function TSqliteMigrationTests.Connect: IConnection;
begin
  Result := ConnectSQLite(':memory:', SqliteLibrary);
end;

function TFirebirdMigrationTests.Connect: IConnection;
begin
  Result := ConnectFirebird(Env('CASTALIA_FB_HOST', 'localhost'),
    GetEnvironmentVariable('CASTALIA_FB_DB'), Env('CASTALIA_FB_USER', 'SYSDBA'),
    Env('CASTALIA_FB_PASSWORD', 'masterkey'));
end;

{ ---- factory ---- }

function TZeosFactoryTests.MakeConfig(const ADriver, ADatabase: string): TCastaliaConfig;
begin
  Result := TCastaliaConfig.Create;
  Result.SetValue('db.driver', ADriver);
  Result.SetValue('db.database', ADatabase);
  Result.SetValue('db.library', SqliteLibrary);
end;

procedure TZeosFactoryTests.PerRequestConnectionFromConfig;
var
  Config: TCastaliaConfig;
  Container: TCastaliaContainer;
  Scope: TCastaliaScope;
  Db: IConnection;
begin
  Config := MakeConfig('SQLite', ':memory:');
  Container := TCastaliaContainer.Create;
  try
    AddZeosDatabase(Container, Config);
    Scope := TCastaliaScope.Create(Container);
    try
      Db := Database(Scope);
      Db.Execute('create table t (id integer not null primary key)', []);
      Table(Db, 't').InsertNoKey(['id', 1]);
      CheckEquals(1, Table(Db, 't').Count);
      Check(Db = Database(Scope), 'same scope, same connection');
      Db := nil;
    finally
      Scope.Free;
    end;
  finally
    Container.Free;
    Config.Free;
  end;
end;

procedure TZeosFactoryTests.ScopesDoNotShareAMemoryDatabase;
var
  Config: TCastaliaConfig;
  Container: TCastaliaContainer;
  S1, S2: TCastaliaScope;
  A, B: IConnection;
begin
  Config := MakeConfig('sqlite', ':memory:');
  Container := TCastaliaContainer.Create;
  try
    AddZeosDatabase(Container, Config);
    S1 := TCastaliaScope.Create(Container);
    S2 := TCastaliaScope.Create(Container);
    try
      A := Database(S1);
      B := Database(S2);
      A.Execute('create table t (id integer)', []);
      { a second table with the same name works only if B is a different database }
      B.Execute('create table t (id integer)', []);
      A := nil;
      B := nil;
    finally
      S1.Free;
      S2.Free;
    end;
  finally
    Container.Free;
    Config.Free;
  end;
end;

procedure TZeosFactoryTests.UnknownDriverRaisesAtRegistration;
var
  Config: TCastaliaConfig;
  Container: TCastaliaContainer;
begin
  Config := MakeConfig('oracle', 'x');
  Container := TCastaliaContainer.Create;
  try
    try
      AddZeosDatabase(Container, Config);
      Fail('unknown driver must raise');
    except
      on EDataError do ;
    end;
  finally
    Container.Free;
    Config.Free;
  end;
end;

procedure TZeosFactoryTests.MissingDatabaseRaisesAtRegistration;
var
  Config: TCastaliaConfig;
  Container: TCastaliaContainer;
begin
  Config := MakeConfig('sqlite', '');
  Container := TCastaliaContainer.Create;
  try
    try
      AddZeosDatabase(Container, Config);
      Fail('missing database must raise');
    except
      on EDataError do ;
    end;
  finally
    Container.Free;
    Config.Free;
  end;
end;

initialization
  RegisterTest(TSqliteAdapterTests.Suite);
  RegisterTest(TSqliteMigrationTests.Suite);
  RegisterTest(TZeosFactoryTests.Suite);
  if GetEnvironmentVariable('CASTALIA_FB_DB') <> '' then
    begin
      RegisterTest(TFirebirdAdapterTests.Suite);
      RegisterTest(TFirebirdMigrationTests.Suite);
    end;

end.
