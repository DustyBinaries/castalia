unit CastaliaQuery;

{$I Castalia.inc}

{ Fluent query builder (ROADMAP phase 5, see docs/data.md).

    Rows := Table(Db, 'posts').Where('published', '=', True)
              .OrderBy('created_at', 'desc').Limit(10).Get;

  IQuery is an interface, so a chain frees itself. A chain is single use.

  Safety: identifiers are validated and quoted, operators and directions come from
  whitelists, Limit/Offset are integers, and values are always bound parameters.
  WhereRaw is the one escape hatch and still takes parameters. Update/Delete without
  a Where raise unless you call UpdateAll/DeleteAll. OR binds looser than AND, as in
  SQL: a.Where(..).OrWhere(..).Where(..) is (x AND y) OR z, so use WhereRaw to group. }

interface

uses
  SysUtils, Classes, Variants, CastaliaStrings, CastaliaData;

type
  IQuery = interface
    ['{9E4B7A10-3C52-4D8F-A6B1-2D5E8F0C1A71}']
    function Select(const AColumns: TCString): IQuery;
    function Where(const AColumn, AOp: TCString; const AValue: Variant): IQuery; overload;
    function Where(const AColumn: TCString; const AValue: Variant): IQuery; overload;
    function OrWhere(const AColumn, AOp: TCString; const AValue: Variant): IQuery;
    function WhereIn(const AColumn: TCString; const AValues: array of Variant): IQuery;
    function WhereNull(const AColumn: TCString): IQuery;
    function WhereNotNull(const AColumn: TCString): IQuery;
    function WhereRaw(const ASql: TCString; const AParams: array of Variant): IQuery;
    function Join(const ATable, ALeft, AOp, ARight: TCString): IQuery;
    function LeftJoin(const ATable, ALeft, AOp, ARight: TCString): IQuery;
    function OrderBy(const AColumn: TCString; const ADirection: TCString = 'asc'): IQuery;
    function Limit(N: Integer): IQuery;
    function Offset(N: Integer): IQuery;
    { Column Insert returns through RETURNING (default 'id'). }
    function Key(const AColumn: TCString): IQuery;

    { The caller frees the rows. }
    function Get: TCastaliaRows;
    { nil when there is none; the caller frees the row. }
    function First: TCastaliaRow;
    function Count: Int64;
    function Exists: Boolean;
    { One page (1-based) and the total number of matching rows. }
    function Paginate(APage, APerPage: Integer; out ATotal: Int64): TCastaliaRows;

    { Pairs are alternating column name and value: Insert(['title', T, 'slug', S]).
      Returns the new key. }
    function Insert(const APairs: array of Variant): Int64;
    procedure InsertNoKey(const APairs: array of Variant);
    { Rows affected. }
    function Update(const APairs: array of Variant): Integer;
    function UpdateAll(const APairs: array of Variant): Integer;
    function Delete: Integer;
    function DeleteAll: Integer;

    { The SELECT this chain would run and its parameters, for tests and debugging. }
    function ToSql: TCString;
    function ParamCount: Integer;
    function Param(AIndex: Integer): Variant;
  end;

function Table(const ADb: IConnection; const AName: TCString): IQuery;

{ Validates a (possibly dotted) identifier and quotes it for the dialect.
  Raises EQueryError. Firebird upper-cases (it folds unquoted names that way). }
function QuoteIdentifier(ADialect: TDialect; const AName: TCString): TCString;

implementation

type
  TQueryBuilder = class(TInterfacedObject, IQuery)
  private
    FDb: IConnection;
    FDialect: TDialect;
    FTable: TCString;         { already quoted }
    FColumns: TCString;       { already quoted, '' = * }
    FJoins: TCString;
    FWhere: TCString;
    FParams: TVariantArray;
    FOrder: TCString;
    FLimit: Integer;          { 0 = none }
    FOffset: Integer;
    FKey: TCString;           { already quoted }

    procedure AddParam(const AValue: Variant);
    procedure AddClause(const AConnector, AFragment: TCString);
    function AddCondition(const AConnector, AColumn, AOp: TCString;
      const AValue: Variant): IQuery;
    function AddJoin(const AKind, ATable, ALeft, AOp, ARight: TCString): IQuery;
    function LimitSql: TCString;
    function BuildSelect(ACount: Boolean): TCString;
    procedure CheckPairs(const APairs: array of Variant);
    procedure CheckWriteable(const AWhat: string; AAllowAll: Boolean);
    function RunInsert(const APairs: array of Variant; AWithKey: Boolean): Int64;
    function RunUpdate(const APairs: array of Variant; AAllowAll: Boolean): Integer;
    function RunDelete(AAllowAll: Boolean): Integer;
  public
    constructor Create(const ADb: IConnection; const ATable: TCString);

    function Select(const AColumns: TCString): IQuery;
    function Where(const AColumn, AOp: TCString; const AValue: Variant): IQuery; overload;
    function Where(const AColumn: TCString; const AValue: Variant): IQuery; overload;
    function OrWhere(const AColumn, AOp: TCString; const AValue: Variant): IQuery;
    function WhereIn(const AColumn: TCString; const AValues: array of Variant): IQuery;
    function WhereNull(const AColumn: TCString): IQuery;
    function WhereNotNull(const AColumn: TCString): IQuery;
    function WhereRaw(const ASql: TCString; const AParams: array of Variant): IQuery;
    function Join(const ATable, ALeft, AOp, ARight: TCString): IQuery;
    function LeftJoin(const ATable, ALeft, AOp, ARight: TCString): IQuery;
    function OrderBy(const AColumn: TCString; const ADirection: TCString = 'asc'): IQuery;
    function Limit(N: Integer): IQuery;
    function Offset(N: Integer): IQuery;
    function Key(const AColumn: TCString): IQuery;

    function Get: TCastaliaRows;
    function First: TCastaliaRow;
    function Count: Int64;
    function Exists: Boolean;
    function Paginate(APage, APerPage: Integer; out ATotal: Int64): TCastaliaRows;

    function Insert(const APairs: array of Variant): Int64;
    procedure InsertNoKey(const APairs: array of Variant);
    function Update(const APairs: array of Variant): Integer;
    function UpdateAll(const APairs: array of Variant): Integer;
    function Delete: Integer;
    function DeleteAll: Integer;

    function ToSql: TCString;
    function ParamCount: Integer;
    function Param(AIndex: Integer): Variant;
  end;

{ ---- identifiers ---- }

function IsIdentStart(C: Char): Boolean;
begin
  Result := (C in ['A'..'Z', 'a'..'z', '_']);
end;

function IsIdentChar(C: Char): Boolean;
begin
  Result := (C in ['A'..'Z', 'a'..'z', '0'..'9', '_', '$']);
end;

function AsciiUp(const S: string): string;
var
  I: Integer;
begin
  Result := S;
  for I := 1 to Length(Result) do
    if Result[I] in ['a'..'z'] then Dec(Result[I], 32);
end;

function QuoteSegment(ADialect: TDialect; const ASeg: string): string;
var
  I: Integer;
begin
  if ASeg = '' then
    raise EQueryError.Create('Empty identifier');
  if not IsIdentStart(ASeg[1]) then
    raise EQueryError.Create('Invalid identifier: ' + ASeg);
  for I := 2 to Length(ASeg) do
    if not IsIdentChar(ASeg[I]) then
      raise EQueryError.Create('Invalid identifier: ' + ASeg);
  if ADialect = dFirebird then
    Result := '"' + AsciiUp(ASeg) + '"'
  else
    Result := '"' + ASeg + '"';
end;

{ Splits on one character, keeping empty pieces (no D7 DelimitedText: it also splits
  on spaces and honours quotes). }
procedure SplitOn(const S: string; ASep: Char; AParts: TStrings);
var
  I, Start: Integer;
begin
  Start := 1;
  for I := 1 to Length(S) do
    if S[I] = ASep then
    begin
      AParts.Add(Copy(S, Start, I - Start));
      Start := I + 1;
    end;
  AParts.Add(Copy(S, Start, MaxInt));
end;

{ AAllowStar: the last segment may be '*' (t.* or *). }
function QuoteName(ADialect: TDialect; const AName: string; AAllowStar: Boolean): string;
var
  Parts: TStringList;
  I: Integer;
begin
  if AName = '' then
    raise EQueryError.Create('Empty identifier');
  if AAllowStar and (AName = '*') then
  begin
    Result := '*';
    Exit;
  end;
  Parts := TStringList.Create;
  try
    SplitOn(AName, '.', Parts);
    Result := '';
    for I := 0 to Parts.Count - 1 do
    begin
      if I > 0 then Result := Result + '.';
      if AAllowStar and (I = Parts.Count - 1) and (I > 0) and (Parts[I] = '*') then
        Result := Result + '*'
      else
        Result := Result + QuoteSegment(ADialect, Parts[I]);
    end;
  finally
    Parts.Free;
  end;
end;

function QuoteIdentifier(ADialect: TDialect; const AName: TCString): TCString;
begin
  Result := QuoteName(ADialect, AName, False);
end;

{ One select item: name, name.*, *, or "name AS alias". }
function QuoteColumnItem(ADialect: TDialect; const AItem: string): string;
var
  S, Low: string;
  P: Integer;
begin
  S := Trim(AItem);
  Low := LowerCase(S);
  P := Pos(' as ', Low);
  if P > 0 then
    Result := QuoteName(ADialect, Trim(Copy(S, 1, P - 1)), True) + ' AS ' +
      QuoteName(ADialect, Trim(Copy(S, P + 4, MaxInt)), False)
  else
    Result := QuoteName(ADialect, S, True);
end;

function QuoteColumnList(ADialect: TDialect; const AList: string): string;
var
  Items: TStringList;
  I: Integer;
begin
  Items := TStringList.Create;
  try
    SplitOn(AList, ',', Items);
    Result := '';
    for I := 0 to Items.Count - 1 do
    begin
      if I > 0 then Result := Result + ', ';
      Result := Result + QuoteColumnItem(ADialect, Items[I]);
    end;
  finally
    Items.Free;
  end;
end;

function NormalizeOp(const AOp: string): string;
var
  S: string;
begin
  S := LowerCase(Trim(AOp));
  if (S = '=') or (S = '<') or (S = '<=') or (S = '>') or (S = '>=') then
    Result := S
  else if (S = '<>') or (S = '!=') then
    Result := '<>'
  else if S = 'like' then
    Result := 'LIKE'
  else if S = 'not like' then
    Result := 'NOT LIKE'
  else
    raise EQueryError.Create('Operator not allowed: ' + AOp);
end;

{ '?' outside single-quoted literals }
function CountPlaceholders(const ASql: string): Integer;
var
  I: Integer;
  InStr: Boolean;
begin
  Result := 0;
  InStr := False;
  for I := 1 to Length(ASql) do
    if ASql[I] = '''' then
      InStr := not InStr
    else if (ASql[I] = '?') and not InStr then
      Inc(Result);
end;

function Table(const ADb: IConnection; const AName: TCString): IQuery;
begin
  Result := TQueryBuilder.Create(ADb, AName);
end;

{ ---- TQueryBuilder ---- }

constructor TQueryBuilder.Create(const ADb: IConnection; const ATable: TCString);
begin
  inherited Create;
  FDb := ADb;
  FDialect := ADb.Dialect;
  FTable := QuoteName(FDialect, ATable, False);
end;

procedure TQueryBuilder.AddParam(const AValue: Variant);
begin
  if VarIsEmpty(AValue) then
    raise EQueryError.Create('Unassigned value (use Null for SQL NULL)');
  SetLength(FParams, Length(FParams) + 1);
  FParams[High(FParams)] := AValue;
end;

procedure TQueryBuilder.AddClause(const AConnector, AFragment: TCString);
begin
  if FWhere <> '' then
    FWhere := FWhere + ' ' + AConnector + ' ';
  FWhere := FWhere + AFragment;
end;

function TQueryBuilder.AddCondition(const AConnector, AColumn, AOp: TCString;
  const AValue: Variant): IQuery;
var
  Col, Op: string;
begin
  Col := QuoteName(FDialect, AColumn, False);
  Op := NormalizeOp(AOp);
  if VarIsNull(AValue) then
  begin
    if Op = '=' then
      AddClause(AConnector, Col + ' IS NULL')
    else if Op = '<>' then
      AddClause(AConnector, Col + ' IS NOT NULL')
    else
      raise EQueryError.Create('NULL only works with = and <>');
  end
  else
  begin
    AddParam(AValue);
    AddClause(AConnector, Col + ' ' + Op + ' ?');
  end;
  Result := Self;
end;

function TQueryBuilder.AddJoin(const AKind, ATable, ALeft, AOp, ARight: TCString): IQuery;
var
  Op: string;
begin
  Op := NormalizeOp(AOp);
  if (Op = 'LIKE') or (Op = 'NOT LIKE') then
    raise EQueryError.Create('Join needs a comparison operator');
  FJoins := FJoins + ' ' + AKind + ' JOIN ' + QuoteName(FDialect, ATable, False) +
    ' ON ' + QuoteName(FDialect, ALeft, False) + ' ' + Op + ' ' +
    QuoteName(FDialect, ARight, False);
  Result := Self;
end;

function TQueryBuilder.Select(const AColumns: TCString): IQuery;
begin
  FColumns := QuoteColumnList(FDialect, AColumns);
  Result := Self;
end;

function TQueryBuilder.Where(const AColumn, AOp: TCString; const AValue: Variant): IQuery;
begin
  Result := AddCondition('AND', AColumn, AOp, AValue);
end;

function TQueryBuilder.Where(const AColumn: TCString; const AValue: Variant): IQuery;
begin
  Result := AddCondition('AND', AColumn, '=', AValue);
end;

function TQueryBuilder.OrWhere(const AColumn, AOp: TCString; const AValue: Variant): IQuery;
begin
  Result := AddCondition('OR', AColumn, AOp, AValue);
end;

function TQueryBuilder.WhereIn(const AColumn: TCString;
  const AValues: array of Variant): IQuery;
var
  Col, Marks: string;
  I: Integer;
begin
  Col := QuoteName(FDialect, AColumn, False);
  if Length(AValues) = 0 then
    AddClause('AND', '1 = 0')
  else
  begin
    Marks := '';
    for I := 0 to High(AValues) do
    begin
      if VarIsNull(AValues[I]) then
        raise EQueryError.Create('WhereIn does not take NULL');
      AddParam(AValues[I]);
      if I > 0 then Marks := Marks + ', ';
      Marks := Marks + '?';
    end;
    AddClause('AND', Col + ' IN (' + Marks + ')');
  end;
  Result := Self;
end;

function TQueryBuilder.WhereNull(const AColumn: TCString): IQuery;
begin
  AddClause('AND', QuoteName(FDialect, AColumn, False) + ' IS NULL');
  Result := Self;
end;

function TQueryBuilder.WhereNotNull(const AColumn: TCString): IQuery;
begin
  AddClause('AND', QuoteName(FDialect, AColumn, False) + ' IS NOT NULL');
  Result := Self;
end;

function TQueryBuilder.WhereRaw(const ASql: TCString;
  const AParams: array of Variant): IQuery;
var
  I: Integer;
begin
  if CountPlaceholders(ASql) <> Length(AParams) then
    raise EQueryError.Create('WhereRaw: placeholder count does not match parameters');
  for I := 0 to High(AParams) do
    AddParam(AParams[I]);
  AddClause('AND', '(' + ASql + ')');
  Result := Self;
end;

function TQueryBuilder.Join(const ATable, ALeft, AOp, ARight: TCString): IQuery;
begin
  Result := AddJoin('INNER', ATable, ALeft, AOp, ARight);
end;

function TQueryBuilder.LeftJoin(const ATable, ALeft, AOp, ARight: TCString): IQuery;
begin
  Result := AddJoin('LEFT', ATable, ALeft, AOp, ARight);
end;

function TQueryBuilder.OrderBy(const AColumn, ADirection: TCString): IQuery;
var
  Dir: string;
begin
  Dir := LowerCase(Trim(ADirection));
  if (Dir <> 'asc') and (Dir <> 'desc') then
    raise EQueryError.Create('Direction must be asc or desc');
  if FOrder <> '' then FOrder := FOrder + ', ';
  FOrder := FOrder + QuoteName(FDialect, AColumn, False) + ' ' + UpperCase(Dir);
  Result := Self;
end;

function TQueryBuilder.Limit(N: Integer): IQuery;
begin
  if N < 1 then raise EQueryError.Create('Limit must be at least 1');
  FLimit := N;
  Result := Self;
end;

function TQueryBuilder.Offset(N: Integer): IQuery;
begin
  if N < 0 then raise EQueryError.Create('Offset cannot be negative');
  FOffset := N;
  Result := Self;
end;

function TQueryBuilder.Key(const AColumn: TCString): IQuery;
begin
  FKey := QuoteName(FDialect, AColumn, False);
  Result := Self;
end;

function TQueryBuilder.LimitSql: TCString;
begin
  Result := '';
  if (FLimit = 0) and (FOffset = 0) then Exit;
  if FDialect = dFirebird then
  begin
    { Firebird 2.5: ROWS <first> TO <last>, 1-based }
    if FOffset = 0 then
      Result := ' ROWS ' + IntToStr(FLimit)
    else if FLimit = 0 then
      Result := ' ROWS ' + IntToStr(FOffset + 1) + ' TO 2147483647'
    else
      Result := ' ROWS ' + IntToStr(FOffset + 1) + ' TO ' + IntToStr(FOffset + FLimit);
  end
  else
  begin
    if FLimit = 0 then
      Result := ' LIMIT -1 OFFSET ' + IntToStr(FOffset)
    else if FOffset = 0 then
      Result := ' LIMIT ' + IntToStr(FLimit)
    else
      Result := ' LIMIT ' + IntToStr(FLimit) + ' OFFSET ' + IntToStr(FOffset);
  end;
end;

function TQueryBuilder.BuildSelect(ACount: Boolean): TCString;
begin
  if ACount then
    Result := 'SELECT COUNT(*) AS C'
  else if FColumns = '' then
    Result := 'SELECT *'
  else
    Result := 'SELECT ' + FColumns;
  Result := Result + ' FROM ' + FTable + FJoins;
  if FWhere <> '' then
    Result := Result + ' WHERE ' + FWhere;
  if not ACount then
  begin
    if FOrder <> '' then
      Result := Result + ' ORDER BY ' + FOrder;
    Result := Result + LimitSql;
  end;
end;

function TQueryBuilder.Get: TCastaliaRows;
var
  Rs: IResultSet;
begin
  Rs := FDb.Query(BuildSelect(False), FParams);
  Result := Rs.ToRows;
end;

function TQueryBuilder.First: TCastaliaRow;
var
  Rows: TCastaliaRows;
begin
  FLimit := 1;
  Rows := Get;
  try
    if Rows.Count = 0 then
      Result := nil
    else
      Result := TCastaliaRow(Rows.Extract(Rows.Row(0)));
  finally
    Rows.Free;
  end;
end;

function TQueryBuilder.Count: Int64;
var
  Rs: IResultSet;
begin
  Rs := FDb.Query(BuildSelect(True), FParams);
  if Rs.Next then Result := Rs.AsInteger('C') else Result := 0;
end;

function TQueryBuilder.Exists: Boolean;
begin
  Result := Count > 0;
end;

function TQueryBuilder.Paginate(APage, APerPage: Integer; out ATotal: Int64): TCastaliaRows;
begin
  if APerPage < 1 then raise EQueryError.Create('PerPage must be at least 1');
  if APage < 1 then APage := 1;
  ATotal := Count;
  FLimit := APerPage;
  FOffset := (APage - 1) * APerPage;
  Result := Get;
end;

procedure TQueryBuilder.CheckPairs(const APairs: array of Variant);
var
  I: Integer;
begin
  if (Length(APairs) = 0) or (Length(APairs) mod 2 <> 0) then
    raise EQueryError.Create('Pairs must be column, value, column, value...');
  I := 0;
  while I < High(APairs) do
  begin
    if not VarIsStr(APairs[I]) then
      raise EQueryError.Create('Column name expected at position ' + IntToStr(I));
    if VarIsEmpty(APairs[I + 1]) then
      raise EQueryError.Create('Unassigned value (use Null for SQL NULL)');
    Inc(I, 2);
  end;
end;

procedure TQueryBuilder.CheckWriteable(const AWhat: string; AAllowAll: Boolean);
begin
  if (FJoins <> '') or (FOrder <> '') or (FLimit <> 0) or (FOffset <> 0) or (FColumns <> '') then
    raise EQueryError.Create(AWhat + ' does not support Select/Join/OrderBy/Limit/Offset');
  if (FWhere = '') and not AAllowAll then
    raise EQueryError.Create(AWhat + ' without a Where would change every row; use ' +
      AWhat + 'All if that is intended');
end;

function TQueryBuilder.RunInsert(const APairs: array of Variant; AWithKey: Boolean): Int64;
var
  Cols, Marks, Sql, KeyCol: string;
  Values: TVariantArray;
  I, N: Integer;
  Rs: IResultSet;
begin
  CheckPairs(APairs);
  if (FWhere <> '') or (FJoins <> '') or (FOrder <> '') or (FLimit <> 0) or (FOffset <> 0) then
    raise EQueryError.Create('Insert does not support Where/Join/OrderBy/Limit/Offset');
  N := Length(APairs) div 2;
  SetLength(Values, N);
  Cols := '';
  Marks := '';
  for I := 0 to N - 1 do
  begin
    if I > 0 then
    begin
      Cols := Cols + ', ';
      Marks := Marks + ', ';
    end;
    Cols := Cols + QuoteName(FDialect, VarToStr(APairs[I * 2]), False);
    Marks := Marks + '?';
    Values[I] := APairs[I * 2 + 1];
  end;
  Sql := 'INSERT INTO ' + FTable + ' (' + Cols + ') VALUES (' + Marks + ')';
  Result := 0;
  if not AWithKey then
  begin
    FDb.Execute(Sql, Values);
    Exit;
  end;
  if FKey = '' then KeyCol := QuoteName(FDialect, 'id', False) else KeyCol := FKey;
  if FDialect = dFirebird then
  begin
    Rs := FDb.Query(Sql + ' RETURNING ' + KeyCol, Values);
    if Rs.Next then Result := Rs.AsInteger(Rs.FieldName(0));
  end
  else
  begin
    { SQLite: RETURNING needs 3.35 and the DLLs in the wild are older, so use the
      connection's last rowid (the key column must be the INTEGER PRIMARY KEY), or the
      key the caller gave. }
    FDb.Execute(Sql, Values);
    for I := 0 to N - 1 do
      if SameText(QuoteName(FDialect, VarToStr(APairs[I * 2]), False), KeyCol) then
      begin
        Result := Values[I];
        Exit;
      end;
    Rs := FDb.Query('SELECT last_insert_rowid() AS id', []);
    if Rs.Next then Result := Rs.AsInteger('id');
  end;
end;

function TQueryBuilder.Insert(const APairs: array of Variant): Int64;
begin
  Result := RunInsert(APairs, True);
end;

procedure TQueryBuilder.InsertNoKey(const APairs: array of Variant);
begin
  RunInsert(APairs, False);
end;

function TQueryBuilder.RunUpdate(const APairs: array of Variant; AAllowAll: Boolean): Integer;
var
  SetSql, Sql: string;
  Values: TVariantArray;
  I, N: Integer;
begin
  CheckPairs(APairs);
  CheckWriteable('Update', AAllowAll);
  N := Length(APairs) div 2;
  SetLength(Values, N + Length(FParams));
  SetSql := '';
  for I := 0 to N - 1 do
  begin
    if I > 0 then SetSql := SetSql + ', ';
    SetSql := SetSql + QuoteName(FDialect, VarToStr(APairs[I * 2]), False) + ' = ?';
    Values[I] := APairs[I * 2 + 1];
  end;
  for I := 0 to High(FParams) do
    Values[N + I] := FParams[I];
  Sql := 'UPDATE ' + FTable + ' SET ' + SetSql;
  if FWhere <> '' then Sql := Sql + ' WHERE ' + FWhere;
  Result := FDb.Execute(Sql, Values);
end;

function TQueryBuilder.Update(const APairs: array of Variant): Integer;
begin
  Result := RunUpdate(APairs, False);
end;

function TQueryBuilder.UpdateAll(const APairs: array of Variant): Integer;
begin
  Result := RunUpdate(APairs, True);
end;

function TQueryBuilder.RunDelete(AAllowAll: Boolean): Integer;
var
  Sql: string;
begin
  CheckWriteable('Delete', AAllowAll);
  Sql := 'DELETE FROM ' + FTable;
  if FWhere <> '' then Sql := Sql + ' WHERE ' + FWhere;
  Result := FDb.Execute(Sql, FParams);
end;

function TQueryBuilder.Delete: Integer;
begin
  Result := RunDelete(False);
end;

function TQueryBuilder.DeleteAll: Integer;
begin
  Result := RunDelete(True);
end;

function TQueryBuilder.ToSql: TCString;
begin
  Result := BuildSelect(False);
end;

function TQueryBuilder.ParamCount: Integer;
begin
  Result := Length(FParams);
end;

function TQueryBuilder.Param(AIndex: Integer): Variant;
begin
  Result := FParams[AIndex];
end;

end.
