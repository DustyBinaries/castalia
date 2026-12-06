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
  SysUtils, Variants, TestFramework, CastaliaStrings, CastaliaData,
  Classes, CastaliaConfig, CastaliaContainer, CastaliaDatabase,
  CastaliaQuery, CastaliaDataZeos, BlogSchema;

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
    procedure BlogSchemaCreatesAndAssignsKeys;
  end;

  TSqliteAdapterTests = class(TAdapterTests)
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

procedure TAdapterTests.BlogSchemaCreatesAndAssignsKeys;
var
  A, B: Int64;
  Row: TCastaliaRow;
  Raised: Boolean;
begin
  try
    EnsureSchema(FDb);
    EnsureSchema(FDb);                        { running it again is harmless }
    A := Table(FDb, 'posts').Insert(['slug', 'one', 'title', 'One', 'body', 'b',
      'published', 1, 'created_at', Now]);
    B := Table(FDb, 'posts').Insert(['slug', 'two', 'title', 'Two', 'body', 'b',
      'published', 0, 'created_at', Now]);
    Check(A > 0, 'the database assigns a key');
    Check(B > A, 'keys increase');
    Row := Table(FDb, 'posts').Where('slug', 'two').First;
    try
      CheckEquals(B, Row.AsInteger('id'));
      CheckEquals(0, Row.AsInteger('published'));
    finally
      Row.Free;
    end;
    Raised := False;
    try
      Table(FDb, 'posts').InsertNoKey(['slug', 'one', 'title', 'dup', 'body', 'b',
        'created_at', Now]);
    except
      on EDataError do Raised := True;
    end;
    Check(Raised, 'slug is unique');
  finally
    try FDb.Execute('drop table posts', []); except on EDataError do ; end;
    if FDb.Dialect = dFirebird then
      try FDb.Execute('drop generator gen_posts_id', []); except on EDataError do ; end;
  end;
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
  RegisterTest(TZeosFactoryTests.Suite);
  if GetEnvironmentVariable('CASTALIA_FB_DB') <> '' then
    RegisterTest(TFirebirdAdapterTests.Suite);

end.
