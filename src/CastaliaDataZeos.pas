unit CastaliaDataZeos;

{$I Castalia.inc}

{ IConnection over ZeosLib 7.2 (ZDbc layer only: no VCL TDataSet involved).

  Needs the Zeos source folders on the unit path (core, dbc, parsesql, plain) and
  its Zeos.inc on the include path; see docs/data.md. Zeos 7.2.4 is the last line that
  builds on Delphi 7. Native client libraries are loaded at connect time:
  fbclient.dll (Firebird) or sqlite3.dll (SQLite; pass ALibrary to use another file,
  e.g. winsqlite3.dll).

  Text travels as UTF-8 (controls_cp=CP_UTF8; Firebird gets codepage=UTF8). Results are
  read completely into memory when the query runs. Firebird field names are reported
  in lower case. Booleans bind as 0/1 (Firebird 2.5 has no BOOLEAN). NUMERIC/DECIMAL
  columns come back as Double for now. One connection serves one thread at a time. }

interface

uses
  SysUtils, Classes, Variants, CastaliaStrings, CastaliaData, CastaliaConfig,
  CastaliaContainer, CastaliaDatabase, ZDbcIntfs;

{ ':memory:' or a file name. }
function ConnectSQLite(const AFileName: string; const ALibrary: string = ''): IConnection;

{ AHost may be '' for a local server through the default protocol. }
function ConnectFirebird(const AHost, ADatabase, AUser, APassword: string;
  const ALibrary: string = ''): IConnection;

{ Opens a connection from config keys (each can be overridden by its CASTALIA_ variable,
  e.g. CASTALIA_DB_PASSWORD):
    db.driver    sqlite | firebird            (required)
    db.database  file name, or ':memory:' for SQLite; server-side path for Firebird
    db.host      Firebird server (default localhost)
    db.user, db.password   Firebird login
    db.library   full path of the native client library (optional)
  Raises EDataError for a missing or unknown driver. }
function ConnectFromConfig(AConfig: TCastaliaConfig): IConnection;

{ Registers the per-request connection factory built from the same config keys. The
  settings are read now, so later config changes do not affect it. Unknown settings
  fail at the first connection, not here, except a missing/unknown db.driver, which
  raises immediately so a typo shows at startup. }
procedure AddZeosDatabase(AContainer: TCastaliaContainer; AConfig: TCastaliaConfig);

implementation

uses
  ZCompatibility, ZSysUtils,
  ZDbcSqLite, ZDbcInterbase6;   { each registers its driver in its initialization }

type
  TZeosConnection = class(TInterfacedObject, IConnection)
  private
    FConn: IZConnection;
    FDialect: TDialect;
    FInTx: Boolean;
    procedure RunPlain(const ASql: string);
    function Prepare(const ASql: TCString; const AParams: array of Variant): IZPreparedStatement;
    procedure Bind(const AStmt: IZPreparedStatement; AIndex: Integer; const AValue: Variant);
    function ReadRows(const ARs: IZResultSet): TCastaliaRows;
    function ReadValue(const ARs: IZResultSet; AColumn: Integer; AType: TZSQLType): Variant;
  public
    constructor Create(const AConn: IZConnection; ADialect: TDialect);
    destructor Destroy; override;
    function Dialect: TDialect;
    function Query(const ASql: TCString; const AParams: array of Variant): IResultSet;
    function Execute(const ASql: TCString; const AParams: array of Variant): Integer;
    function BeginTransaction: ITransaction;
    function InTransaction: Boolean;
    procedure Finish(ACommit: Boolean);
  end;

  TZeosTransaction = class(TInterfacedObject, ITransaction)
  private
    FOwner: TZeosConnection;
    FDone: Boolean;
  public
    constructor Create(AOwner: TZeosConnection);
    destructor Destroy; override;
    procedure Commit;
    procedure Rollback;
  end;

function Wrap(E: Exception; const ASql: TCString): EDataError;
var
  Code: Integer;
  State: string;
begin
  Code := 0;
  State := '';
  if E is EZSQLException then
  begin
    Code := EZSQLException(E).ErrorCode;
    State := EZSQLException(E).StatusCode;
  end;
  Result := EDataError.CreateSql(E.Message, ASql, Code, State);
end;

function OpenConnection(const AUrl: string; ADialect: TDialect;
  const AUser, APassword, ALibrary: string; AInfo: TStrings): IConnection;
var
  Z: IZConnection;
begin
  try
    AInfo.Values['controls_cp'] := 'CP_UTF8';
    if AUser <> '' then AInfo.Values['username'] := AUser;
    if APassword <> '' then AInfo.Values['password'] := APassword;
    if ALibrary <> '' then AInfo.Values['LibLocation'] := ALibrary;
    Z := DriverManager.GetConnectionWithParams(AUrl, AInfo);
    Z.Open;
    Z.SetAutoCommit(True);
  except
    on E: Exception do
      raise Wrap(E, '');
  end;
  Result := TZeosConnection.Create(Z, ADialect);
end;

function ConnectSQLite(const AFileName: string; const ALibrary: string): IConnection;
var
  Info: TStringList;
begin
  Info := TStringList.Create;
  try
    Result := OpenConnection('zdbc:sqlite-3://localhost/' + AFileName, dSQLite,
      '', '', ALibrary, Info);
  finally
    Info.Free;
  end;
end;

function ConnectFirebird(const AHost, ADatabase, AUser, APassword: string;
  const ALibrary: string): IConnection;
var
  Info: TStringList;
  Host: string;
begin
  Info := TStringList.Create;
  try
    Info.Values['codepage'] := 'UTF8';
    Info.Values['dialect'] := '3';
    Host := AHost;
    if Host = '' then Host := 'localhost';
    Result := OpenConnection('zdbc:firebird-2.5://' + Host + '/' + ADatabase, dFirebird,
      AUser, APassword, ALibrary, Info);
  finally
    Info.Free;
  end;
end;

{ ---- TZeosConnection ---- }

constructor TZeosConnection.Create(const AConn: IZConnection; ADialect: TDialect);
begin
  inherited Create;
  FConn := AConn;
  FDialect := ADialect;
end;

destructor TZeosConnection.Destroy;
begin
  try
    if (FConn <> nil) and not FConn.IsClosed then FConn.Close;
  except
    { never raise from a destructor }
  end;
  FConn := nil;
  inherited;
end;

function TZeosConnection.Dialect: TDialect;
begin
  Result := FDialect;
end;

procedure TZeosConnection.Bind(const AStmt: IZPreparedStatement; AIndex: Integer;
  const AValue: Variant);
begin
  case VarType(AValue) and varTypeMask of
    varNull, varEmpty:
      AStmt.SetNull(AIndex, stString);
    varBoolean:
      if AValue then AStmt.SetInt(AIndex, 1) else AStmt.SetInt(AIndex, 0);
    varByte, varShortInt, varSmallint, varWord, varInteger:
      AStmt.SetInt(AIndex, AValue);
    varLongWord, varInt64:
      AStmt.SetLong(AIndex, AValue);
    varSingle, varDouble:
      AStmt.SetDouble(AIndex, AValue);
    varCurrency:
      AStmt.SetCurrency(AIndex, AValue);
    varDate:
      AStmt.SetTimestamp(AIndex, AValue);
    varString:
      AStmt.SetUTF8String(AIndex, CStrToUtf8(AValue));
    varOleStr:
      AStmt.SetUTF8String(AIndex, Utf8Encode(WideString(AValue)));
  else
    raise EDataError.Create('Unsupported parameter type (Variant type ' +
      IntToStr(VarType(AValue)) + ')');
  end;
end;

function TZeosConnection.Prepare(const ASql: TCString;
  const AParams: array of Variant): IZPreparedStatement;
var
  I: Integer;
begin
  Result := FConn.PrepareStatement(ASql);
  for I := 0 to High(AParams) do
    Bind(Result, I + 1, AParams[I]);
end;

function TZeosConnection.ReadValue(const ARs: IZResultSet; AColumn: Integer;
  AType: TZSQLType): Variant;
var
  L: Int64;
begin
  if ARs.IsNull(AColumn) then
  begin
    Result := Null;
    Exit;
  end;
  case AType of
    stBoolean:
      Result := ARs.GetBoolean(AColumn);
    stByte, stShort, stWord, stSmall, stLongWord, stInteger, stULong, stLong:
      begin
        L := ARs.GetLong(AColumn);
        if (L >= Low(Integer)) and (L <= High(Integer)) then
          Result := Integer(L)
        else
          Result := L;
      end;
    stFloat, stDouble, stBigDecimal:
      Result := ARs.GetDouble(AColumn);
    stCurrency:
      Result := ARs.GetCurrency(AColumn);
    stDate, stTime, stTimestamp:
      Result := VarFromDateTime(ARs.GetTimestamp(AColumn));
    stBytes, stBinaryStream:
      Result := ARs.GetRawByteString(AColumn);
  else
    Result := Utf8ToCStr(ARs.GetUTF8String(AColumn));
  end;
end;

function TZeosConnection.ReadRows(const ARs: IZResultSet): TCastaliaRows;
var
  Meta: IZResultSetMetadata;
  Row: TCastaliaRow;
  I, N: Integer;
  Names: array of string;
  Types: array of TZSQLType;
begin
  Meta := ARs.GetMetadata;
  N := Meta.GetColumnCount;
  SetLength(Names, N);
  SetLength(Types, N);
  for I := 0 to N - 1 do
  begin
    Names[I] := Meta.GetColumnLabel(I + 1);
    if FDialect = dFirebird then Names[I] := LowerCase(Names[I]);
    Types[I] := Meta.GetColumnType(I + 1);
  end;
  Result := TCastaliaRows.Create;
  try
    while ARs.Next do
    begin
      Row := TCastaliaRow.Create;
      Result.Add(Row);
      for I := 0 to N - 1 do
        Row.Add(Names[I], ReadValue(ARs, I + 1, Types[I]));
    end;
  except
    Result.Free;
    raise;
  end;
end;

function TZeosConnection.Query(const ASql: TCString;
  const AParams: array of Variant): IResultSet;
var
  Stmt: IZPreparedStatement;
  Rs: IZResultSet;
begin
  try
    Stmt := Prepare(ASql, AParams);
    Rs := Stmt.ExecuteQueryPrepared;
    try
      Result := TRowsResultSet.Create(ReadRows(Rs));
    finally
      Rs.Close;
    end;
    Stmt.Close;
  except
    on E: EDataError do raise;
    on E: Exception do raise Wrap(E, ASql);
  end;
end;

function TZeosConnection.Execute(const ASql: TCString;
  const AParams: array of Variant): Integer;
var
  Stmt: IZPreparedStatement;
begin
  try
    Stmt := Prepare(ASql, AParams);
    Result := Stmt.ExecuteUpdatePrepared;
    Stmt.Close;
  except
    on E: EDataError do raise;
    on E: Exception do raise Wrap(E, ASql);
  end;
end;

{ SQLite transactions are plain BEGIN/COMMIT/ROLLBACK statements: Zeos 7.2.4 keeps one
  prepared BEGIN and re-steps it after every COMMIT, which fails with "SQL logic error"
  once the schema has changed inside the transaction (CREATE INDEX does that). }
procedure TZeosConnection.RunPlain(const ASql: string);
var
  Stmt: IZStatement;
begin
  Stmt := FConn.CreateStatement;
  Stmt.ExecuteUpdate(ASql);
  Stmt.Close;
end;

function TZeosConnection.BeginTransaction: ITransaction;
begin
  if FInTx then raise EDataError.Create('A transaction is already open');
  try
    if FDialect = dSQLite then
      RunPlain('BEGIN')
    else
      FConn.SetAutoCommit(False);
  except
    on E: Exception do raise Wrap(E, '');
  end;
  FInTx := True;
  Result := TZeosTransaction.Create(Self);
end;

function TZeosConnection.InTransaction: Boolean;
begin
  Result := FInTx;
end;

procedure TZeosConnection.Finish(ACommit: Boolean);
begin
  FInTx := False;
  try
    if FDialect = dSQLite then
    begin
      if ACommit then RunPlain('COMMIT') else RunPlain('ROLLBACK');
      Exit;
    end;
    try
      if ACommit then FConn.Commit else FConn.Rollback;
    finally
      FConn.SetAutoCommit(True);
    end;
  except
    on E: Exception do raise Wrap(E, '');
  end;
end;

{ ---- TZeosTransaction ---- }

constructor TZeosTransaction.Create(AOwner: TZeosConnection);
begin
  inherited Create;
  FOwner := AOwner;
end;

destructor TZeosTransaction.Destroy;
begin
  if not FDone then
    try
      Rollback;
    except
      { never raise from a destructor }
    end;
  inherited;
end;

procedure TZeosTransaction.Commit;
begin
  if FDone then raise EDataError.Create('Transaction already finished');
  FDone := True;
  FOwner.Finish(True);
end;

procedure TZeosTransaction.Rollback;
begin
  if FDone then raise EDataError.Create('Transaction already finished');
  FDone := True;
  FOwner.Finish(False);
end;

{ ---- config ---- }

type
  TZeosSettings = record
    Driver, Database, Host, User, Password, Library_: string;
  end;

  TConfigConnectionFactory = class(TConnectionFactory)
  private
    FSettings: TZeosSettings;
  public
    constructor Create(const ASettings: TZeosSettings);
    function Open: IConnection; override;
  end;

function ReadSettings(AConfig: TCastaliaConfig): TZeosSettings;
begin
  Result.Driver := LowerCase(Trim(AConfig.Get('db.driver')));
  Result.Database := AConfig.Get('db.database');
  Result.Host := AConfig.Get('db.host');
  Result.User := AConfig.Get('db.user');
  Result.Password := AConfig.Get('db.password');
  Result.Library_ := AConfig.Get('db.library');
  if (Result.Driver <> 'sqlite') and (Result.Driver <> 'firebird') then
    raise EDataError.Create('db.driver must be sqlite or firebird');
  if Result.Database = '' then
    raise EDataError.Create('db.database is not set');
end;

function OpenSettings(const S: TZeosSettings): IConnection;
begin
  if S.Driver = 'sqlite' then
    Result := ConnectSQLite(S.Database, S.Library_)
  else
    Result := ConnectFirebird(S.Host, S.Database, S.User, S.Password, S.Library_);
end;

function ConnectFromConfig(AConfig: TCastaliaConfig): IConnection;
begin
  Result := OpenSettings(ReadSettings(AConfig));
end;

constructor TConfigConnectionFactory.Create(const ASettings: TZeosSettings);
begin
  inherited Create;
  FSettings := ASettings;
end;

function TConfigConnectionFactory.Open: IConnection;
begin
  Result := OpenSettings(FSettings);
end;

procedure AddZeosDatabase(AContainer: TCastaliaContainer; AConfig: TCastaliaConfig);
begin
  UseDatabase(AContainer, TConfigConnectionFactory.Create(ReadSettings(AConfig)));
end;

end.
