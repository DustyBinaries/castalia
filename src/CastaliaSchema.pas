unit CastaliaSchema;

{$I Castalia.inc}

{ Portable DDL for migrations (ROADMAP phase 5, see docs/data.md): a table builder that
  writes the CREATE/ALTER statements for the connection's dialect (Firebird 2.5 or
  SQLite), so a migration is written once.

    S := TSchema.Create(Db);
    S.CreateTable('posts')
      .Id
      .Str('slug', 120).NotNull.Unique
      .Str('title', 200).NotNull
      .Text('body').NotNull
      .Bool('published').Default(True).NotNull
      .Timestamp('created_at').NotNull
      .Run;
    S.CreateIndex('posts_created', 'posts', 'created_at');

  Column calls start a column; NotNull, Unique, Default and DefaultNow modify the
  column just started. Id is an auto-numbered integer primary key (SQLite
  AUTOINCREMENT; Firebird 2.5 has no identity columns, so a generator named
  GEN_<TABLE>_<COLUMN> and a before-insert trigger <TABLE>_BI are created with it).
  Identifiers are validated and quoted like in the query builder. DDL cannot take
  parameters, so Default values are escaped into literals (numbers, text, booleans as
  1/0, null); text must not hold control characters.

  AlterTable adds columns (one ALTER per column). SQLite cannot add a UNIQUE column or a
  NOT NULL column without a default, so those raise EQueryError before anything runs.
  Dropping columns, renaming and changing types are not covered: write the SQL with
  Execute for your database. Types: Str(n) VARCHAR, Text (SQLite TEXT, Firebird
  BLOB SUB_TYPE TEXT), Int, BigInt, Float (double precision), Bool (SMALLINT 0/1),
  Date, Timestamp. }

interface

uses
  SysUtils, Classes, Variants, CastaliaStrings, CastaliaData, CastaliaQuery;

type
  ITableBuilder = interface
    ['{2F7C41B8-93D5-4A6E-B018-6E4D2A9C7F53}']
    function Id(const AName: TCString = 'id'): ITableBuilder;
    function Str(const AName: TCString; ALength: Integer = 255): ITableBuilder;
    function Text(const AName: TCString): ITableBuilder;
    function Int(const AName: TCString): ITableBuilder;
    function BigInt(const AName: TCString): ITableBuilder;
    function Float(const AName: TCString): ITableBuilder;
    function Bool(const AName: TCString): ITableBuilder;
    function Date(const AName: TCString): ITableBuilder;
    function Timestamp(const AName: TCString): ITableBuilder;
    { These modify the column just started; they raise EQueryError when there is none. }
    function NotNull: ITableBuilder;
    function Unique: ITableBuilder;
    function Default(const AValue: Variant): ITableBuilder;
    function DefaultNow: ITableBuilder;
    { Executes the statements. }
    procedure Run;
    { The statements joined by ';' and a line break, for tests and debugging. }
    function ToSql: TCString;
  end;

  TSchema = class
  private
    FDb: IConnection;
  public
    constructor Create(ADb: IConnection);
    function CreateTable(const AName: TCString): ITableBuilder;
    function AlterTable(const AName: TCString): ITableBuilder;
    procedure DropTable(const AName: TCString);
    procedure CreateIndex(const AName, ATable, AColumns: TCString; AUnique: Boolean = False);
    procedure DropIndex(const AName: TCString);
    function HasTable(const AName: TCString): Boolean;
    { Anything else, in your database's own SQL. }
    procedure Execute(const ASql: TCString);
    property Db: IConnection read FDb;
  end;

{ A value as a SQL literal for a DEFAULT clause; raises EQueryError for unsupported types. }
function SqlLiteral(const AValue: Variant): TCString;

implementation

const
  MaxFirebirdName = 31;

function SqlLiteral(const AValue: Variant): TCString;
var
  S: string;
  I: Integer;
  I64: Int64;
  D: Double;
begin
  case VarType(AValue) and varTypeMask of
    varNull:
      Result := 'null';
    varBoolean:
      if AValue then Result := '1' else Result := '0';
    varByte, varShortInt, varSmallint, varWord, varInteger, varLongWord, varInt64:
      begin
        I64 := AValue;
        Result := IntToStr(I64);
      end;
    varSingle, varDouble, varCurrency:
      begin
        D := AValue;
        Str(D:0:6, S);                  { System.Str: always '.' as the separator }
        Result := Trim(S);
      end;
    varString, varOleStr:
      begin
        S := CStrToUtf8(VarToStr(AValue));
        for I := 1 to Length(S) do
          if S[I] < ' ' then
            raise EQueryError.Create('Control characters are not allowed in a default value');
        Result := '''' + StringReplace(S, '''', '''''', [rfReplaceAll]) + '''';
      end;
  else
    raise EQueryError.Create('Unsupported default value type');
  end;
end;

type
  TTableBuilder = class(TInterfacedObject, ITableBuilder)
  private
    FSchema: TSchema;
    FDialect: TDialect;
    FTable: string;           { as given, validated }
    FQuoted: string;
    FAlter: Boolean;
    FDefs: TStringList;       { finished column definitions }
    FAfter: TStringList;      { statements that follow CREATE TABLE }
    FHasId: Boolean;
    { the column being built }
    FActive: Boolean;
    FName, FType, FDefault: string;
    FIsId, FNotNull, FUnique: Boolean;
    procedure Flush;
    procedure Start(const AName, AType: string; AIsId: Boolean);
    procedure NeedColumn(const AWhat: string);
    function ColumnName: string;
    function Statements: TStringList;
  public
    constructor Create(ASchema: TSchema; const ATable: string; AAlter: Boolean);
    destructor Destroy; override;
    function Id(const AName: TCString = 'id'): ITableBuilder;
    function Str(const AName: TCString; ALength: Integer = 255): ITableBuilder;
    function Text(const AName: TCString): ITableBuilder;
    function Int(const AName: TCString): ITableBuilder;
    function BigInt(const AName: TCString): ITableBuilder;
    function Float(const AName: TCString): ITableBuilder;
    function Bool(const AName: TCString): ITableBuilder;
    function Date(const AName: TCString): ITableBuilder;
    function Timestamp(const AName: TCString): ITableBuilder;
    function NotNull: ITableBuilder;
    function Unique: ITableBuilder;
    function Default(const AValue: Variant): ITableBuilder;
    function DefaultNow: ITableBuilder;
    procedure Run;
    function ToSql: TCString;
  end;

function UpperAscii(const S: string): string;
var
  I: Integer;
begin
  Result := S;
  for I := 1 to Length(Result) do
    if Result[I] in ['a'..'z'] then Dec(Result[I], 32);
end;

function FirebirdName(const AName: string): string;
begin
  Result := UpperAscii(AName);
  if Length(Result) > MaxFirebirdName then
    raise EQueryError.Create('Firebird names are limited to 31 characters: ' + Result);
end;

{ ---- TTableBuilder ---- }

constructor TTableBuilder.Create(ASchema: TSchema; const ATable: string; AAlter: Boolean);
begin
  inherited Create;
  FSchema := ASchema;
  FDialect := ASchema.Db.Dialect;
  FTable := ATable;
  FQuoted := QuoteIdentifier(FDialect, ATable);
  FAlter := AAlter;
  FDefs := TStringList.Create;
  FAfter := TStringList.Create;
end;

destructor TTableBuilder.Destroy;
begin
  FAfter.Free;
  FDefs.Free;
  inherited;
end;

function TTableBuilder.ColumnName: string;
begin
  Result := QuoteIdentifier(FDialect, FName);
end;

procedure TTableBuilder.Flush;
var
  Def, Gen: string;
begin
  if not FActive then Exit;
  if FIsId then
  begin
    if FDialect = dSQLite then
      Def := ColumnName + ' integer primary key autoincrement'
    else
    begin
      Def := ColumnName + ' integer not null primary key';
      Gen := 'GEN_' + FirebirdName(FTable) + '_' + FirebirdName(FName);
      if Length(Gen) > MaxFirebirdName then
        raise EQueryError.Create('Firebird generator name too long: ' + Gen);
      FAfter.Add('create generator ' + QuoteIdentifier(dFirebird, Gen));
      FAfter.Add('create trigger ' + QuoteIdentifier(dFirebird, FirebirdName(FTable) + '_BI') +
        ' for ' + FQuoted + ' active before insert position 0 as begin if (new.' +
        ColumnName + ' is null) then new.' + ColumnName + ' = gen_id(' +
        QuoteIdentifier(dFirebird, Gen) + ', 1); end');
    end;
  end
  else
  begin
    Def := ColumnName + ' ' + FType;
    if FDefault <> '' then Def := Def + ' default ' + FDefault;
    if FNotNull then Def := Def + ' not null';
    if FUnique then Def := Def + ' unique';
    if FAlter and (FDialect = dSQLite) then
    begin
      if FUnique then
        raise EQueryError.Create('SQLite cannot add a UNIQUE column to an existing table: ' + FName);
      if FNotNull and (FDefault = '') then
        raise EQueryError.Create('SQLite needs a default to add a NOT NULL column: ' + FName);
    end;
  end;
  FDefs.Add(Def);
  FActive := False;
  FDefault := '';
  FIsId := False;
  FNotNull := False;
  FUnique := False;
end;

procedure TTableBuilder.Start(const AName, AType: string; AIsId: Boolean);
begin
  Flush;
  QuoteIdentifier(FDialect, AName);          { validates now, at the call }
  if AIsId then
  begin
    if FAlter then raise EQueryError.Create('Id cannot be added to an existing table');
    if FHasId then raise EQueryError.Create('A table has one Id column');
    FHasId := True;
  end;
  FName := AName;
  FType := AType;
  FIsId := AIsId;
  FActive := True;
end;

procedure TTableBuilder.NeedColumn(const AWhat: string);
begin
  if not FActive then
    raise EQueryError.Create(AWhat + ' needs a column before it');
  if FIsId then
    raise EQueryError.Create(AWhat + ' does not apply to the Id column');
end;

function TTableBuilder.Id(const AName: TCString): ITableBuilder;
begin
  Start(AName, '', True);
  Result := Self;
end;

function TTableBuilder.Str(const AName: TCString; ALength: Integer): ITableBuilder;
begin
  if (ALength < 1) or (ALength > 8000) then
    raise EQueryError.Create('Str length must be between 1 and 8000');
  Start(AName, 'varchar(' + IntToStr(ALength) + ')', False);
  Result := Self;
end;

function TTableBuilder.Text(const AName: TCString): ITableBuilder;
begin
  if FDialect = dSQLite then Start(AName, 'text', False)
  else Start(AName, 'blob sub_type text', False);
  Result := Self;
end;

function TTableBuilder.Int(const AName: TCString): ITableBuilder;
begin
  Start(AName, 'integer', False);
  Result := Self;
end;

function TTableBuilder.BigInt(const AName: TCString): ITableBuilder;
begin
  Start(AName, 'bigint', False);
  Result := Self;
end;

function TTableBuilder.Float(const AName: TCString): ITableBuilder;
begin
  Start(AName, 'double precision', False);
  Result := Self;
end;

function TTableBuilder.Bool(const AName: TCString): ITableBuilder;
begin
  Start(AName, 'smallint', False);
  Result := Self;
end;

function TTableBuilder.Date(const AName: TCString): ITableBuilder;
begin
  Start(AName, 'date', False);
  Result := Self;
end;

function TTableBuilder.Timestamp(const AName: TCString): ITableBuilder;
begin
  Start(AName, 'timestamp', False);
  Result := Self;
end;

function TTableBuilder.NotNull: ITableBuilder;
begin
  NeedColumn('NotNull');
  FNotNull := True;
  Result := Self;
end;

function TTableBuilder.Unique: ITableBuilder;
begin
  NeedColumn('Unique');
  FUnique := True;
  Result := Self;
end;

function TTableBuilder.Default(const AValue: Variant): ITableBuilder;
begin
  NeedColumn('Default');
  FDefault := SqlLiteral(AValue);
  Result := Self;
end;

function TTableBuilder.DefaultNow: ITableBuilder;
begin
  NeedColumn('DefaultNow');
  if (FType <> 'timestamp') and (FType <> 'date') then
    raise EQueryError.Create('DefaultNow is for Date and Timestamp columns');
  FDefault := 'current_timestamp';
  if FType = 'date' then FDefault := 'current_date';
  Result := Self;
end;

function TTableBuilder.Statements: TStringList;
var
  I: Integer;
begin
  Flush;
  if FDefs.Count = 0 then
    raise EQueryError.Create('No columns for ' + FTable);
  Result := TStringList.Create;
  try
    if FAlter then
      for I := 0 to FDefs.Count - 1 do
        Result.Add('alter table ' + FQuoted + ' add ' + FDefs[I])
    else
    begin
      { the definitions are joined by ', ' (not Delimiter: D7 quotes items with spaces) }
      Result.Add('');
      for I := 0 to FDefs.Count - 1 do
      begin
        if I > 0 then Result[0] := Result[0] + ', ';
        Result[0] := Result[0] + FDefs[I];
      end;
      Result[0] := 'create table ' + FQuoted + ' (' + Result[0] + ')';
      for I := 0 to FAfter.Count - 1 do
        Result.Add(FAfter[I]);
    end;
  except
    Result.Free;
    raise;
  end;
end;

procedure TTableBuilder.Run;
var
  L: TStringList;
  I: Integer;
begin
  L := Statements;
  try
    for I := 0 to L.Count - 1 do
      FSchema.Db.Execute(L[I], []);
  finally
    L.Free;
  end;
end;

function TTableBuilder.ToSql: TCString;
var
  L: TStringList;
  I: Integer;
begin
  L := Statements;
  try
    Result := '';
    for I := 0 to L.Count - 1 do
    begin
      if I > 0 then Result := Result + ';' + #10;
      Result := Result + L[I];
    end;
  finally
    L.Free;
  end;
end;

{ ---- TSchema ---- }

constructor TSchema.Create(ADb: IConnection);
begin
  inherited Create;
  FDb := ADb;
end;

function TSchema.CreateTable(const AName: TCString): ITableBuilder;
begin
  Result := TTableBuilder.Create(Self, AName, False);
end;

function TSchema.AlterTable(const AName: TCString): ITableBuilder;
begin
  Result := TTableBuilder.Create(Self, AName, True);
end;

procedure TSchema.DropTable(const AName: TCString);
var
  Gen: string;
begin
  FDb.Execute('drop table ' + QuoteIdentifier(FDb.Dialect, AName), []);
  if FDb.Dialect = dFirebird then
  begin
    { the generator Id made (the default column name), when it is still there }
    Gen := UpperAscii('GEN_' + AName + '_ID');
    if (Length(Gen) <= MaxFirebirdName) and
       Table(FDb, 'rdb$generators').Where('rdb$generator_name', Gen).Exists then
      FDb.Execute('drop generator ' + QuoteIdentifier(dFirebird, Gen), []);
  end;
end;

procedure TSchema.CreateIndex(const AName, ATable, AColumns: TCString; AUnique: Boolean);
var
  Cols, Sql: string;
  Start, I: Integer;

  procedure AddCol(const S: string);
  begin
    if Cols <> '' then Cols := Cols + ', ';
    Cols := Cols + QuoteIdentifier(FDb.Dialect, Trim(S));
  end;

begin
  Cols := '';
  Start := 1;
  for I := 1 to Length(AColumns) do
    if AColumns[I] = ',' then
    begin
      AddCol(Copy(AColumns, Start, I - Start));
      Start := I + 1;
    end;
  AddCol(Copy(AColumns, Start, MaxInt));
  Sql := 'create ';
  if AUnique then Sql := Sql + 'unique ';
  Sql := Sql + 'index ' + QuoteIdentifier(FDb.Dialect, AName) + ' on ' +
    QuoteIdentifier(FDb.Dialect, ATable) + ' (' + Cols + ')';
  FDb.Execute(Sql, []);
end;

procedure TSchema.DropIndex(const AName: TCString);
begin
  FDb.Execute('drop index ' + QuoteIdentifier(FDb.Dialect, AName), []);
end;

function TSchema.HasTable(const AName: TCString): Boolean;
begin
  QuoteIdentifier(FDb.Dialect, AName);        { validates }
  if FDb.Dialect = dFirebird then
    Result := Table(FDb, 'rdb$relations').Where('rdb$relation_name', UpperAscii(AName)).Exists
  else
    Result := Table(FDb, 'sqlite_master').Where('type', 'table').Where('name', AName).Exists;
end;

procedure TSchema.Execute(const ASql: TCString);
begin
  FDb.Execute(ASql, []);
end;

end.
