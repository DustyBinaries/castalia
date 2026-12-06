unit TestCastaliaQuery;

{$I ..\src\Castalia.inc}

interface

uses
  SysUtils, Variants, TestFramework, CastaliaStrings, CastaliaData,
  CastaliaDataFake, CastaliaDataGlass, CastaliaGlassBead, CastaliaQuery;

type
  TTestCastaliaQuery = class(TTestCase)
  private
    FFake: TFakeConnection;
    FDb: IConnection;
    procedure UseDialect(ADialect: TDialect);
    procedure CheckRaises(const AMsg: string; const ATable, AColumn: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure SelectAllFirebird;
    procedure SelectAllSQLite;
    procedure WhereBindsValuesNotText;
    procedure WhereTwoArgsMeansEquals;
    procedure NullBecomesIsNull;
    procedure OrWhereAndNotEquals;
    procedure WhereInAndEmptyIn;
    procedure WhereRawChecksPlaceholders;
    procedure SelectColumnsAndAlias;
    procedure JoinBuildsQualifiedNames;
    procedure OrderByAndDirectionWhitelist;
    procedure LimitOffsetFirebird;
    procedure LimitOffsetSQLite;
    procedure HostileIdentifiersRaise;
    procedure HostileOperatorRaises;
    procedure HostileValueStaysInParams;
    procedure UnassignedValueRaises;
    procedure GetReturnsRows;
    procedure FirstReturnsRowOrNil;
    procedure CountAndExists;
    procedure PaginateCountsThenPages;
    procedure InsertReturnsKey;
    procedure InsertNoKeyExecutes;
    procedure InsertSQLiteUsesLastRowid;
    procedure InsertBadPairsRaise;
    procedure UpdateBindsSetBeforeWhere;
    procedure UpdateAndDeleteNeedWhere;
    procedure UpdateAllDeleteAllAllowed;
    procedure TransactionRollsBackWhenReleased;
    procedure TransactionCommit;
    procedure NestedTransactionRaises;
    procedure RowAccessors;
    procedure GlassBridgeRendersRows;
  end;

implementation

procedure TTestCastaliaQuery.SetUp;
begin
  UseDialect(dFirebird);
end;

procedure TTestCastaliaQuery.TearDown;
begin
  FDb := nil;
  FFake := nil;
end;

procedure TTestCastaliaQuery.UseDialect(ADialect: TDialect);
begin
  FDb := nil;
  FFake := TFakeConnection.Create(ADialect);
  FDb := FFake;
end;

procedure TTestCastaliaQuery.CheckRaises(const AMsg: string; const ATable, AColumn: string);
var
  Raised: Boolean;
begin
  Raised := False;
  try
    Table(FDb, ATable).Where(AColumn, '=', 1);
  except
    on EQueryError do Raised := True;
  end;
  Check(Raised, AMsg);
end;

procedure TTestCastaliaQuery.SelectAllFirebird;
begin
  CheckEquals('SELECT * FROM "POSTS"', Table(FDb, 'posts').ToSql);
end;

procedure TTestCastaliaQuery.SelectAllSQLite;
begin
  UseDialect(dSQLite);
  CheckEquals('SELECT * FROM "posts"', Table(FDb, 'posts').ToSql);
end;

procedure TTestCastaliaQuery.WhereBindsValuesNotText;
var
  Q: IQuery;
begin
  Q := Table(FDb, 'users').Where('age', '>', 18).Where('name', 'like', 'a%');
  CheckEquals('SELECT * FROM "USERS" WHERE "AGE" > ? AND "NAME" LIKE ?', Q.ToSql);
  CheckEquals(2, Q.ParamCount);
  CheckEquals(18, Integer(Q.Param(0)));
  CheckEquals('a%', VarToStr(Q.Param(1)));
end;

procedure TTestCastaliaQuery.WhereTwoArgsMeansEquals;
begin
  CheckEquals('SELECT * FROM "T" WHERE "A" = ?', Table(FDb, 't').Where('a', 5).ToSql);
end;

procedure TTestCastaliaQuery.NullBecomesIsNull;
var
  Q: IQuery;
begin
  Q := Table(FDb, 't').Where('a', '=', Null).Where('b', '<>', Null);
  CheckEquals('SELECT * FROM "T" WHERE "A" IS NULL AND "B" IS NOT NULL', Q.ToSql);
  CheckEquals(0, Q.ParamCount);
  Q := Table(FDb, 't').WhereNull('c').WhereNotNull('d');
  CheckEquals('SELECT * FROM "T" WHERE "C" IS NULL AND "D" IS NOT NULL', Q.ToSql);
  try
    Table(FDb, 't').Where('a', '>', Null);
    Fail('NULL with > must raise');
  except
    on EQueryError do ;
  end;
end;

procedure TTestCastaliaQuery.OrWhereAndNotEquals;
begin
  CheckEquals('SELECT * FROM "T" WHERE "A" = ? OR "B" <> ?',
    Table(FDb, 't').Where('a', '=', 1).OrWhere('b', '!=', 2).ToSql);
end;

procedure TTestCastaliaQuery.WhereInAndEmptyIn;
var
  Q: IQuery;
begin
  Q := Table(FDb, 't').WhereIn('id', [1, 2, 3]);
  CheckEquals('SELECT * FROM "T" WHERE "ID" IN (?, ?, ?)', Q.ToSql);
  CheckEquals(3, Q.ParamCount);
  CheckEquals('SELECT * FROM "T" WHERE 1 = 0', Table(FDb, 't').WhereIn('id', []).ToSql);
end;

procedure TTestCastaliaQuery.WhereRawChecksPlaceholders;
var
  Q: IQuery;
begin
  Q := Table(FDb, 't').WhereRaw('a = ? OR b = ?', [1, 2]);
  CheckEquals('SELECT * FROM "T" WHERE (a = ? OR b = ?)', Q.ToSql);
  CheckEquals(2, Q.ParamCount);
  { a '?' inside a literal is not a placeholder }
  Table(FDb, 't').WhereRaw('a = ''?'' AND b = ?', [1]);
  try
    Table(FDb, 't').WhereRaw('a = ?', []);
    Fail('missing parameter must raise');
  except
    on EQueryError do ;
  end;
end;

procedure TTestCastaliaQuery.SelectColumnsAndAlias;
begin
  CheckEquals('SELECT "ID", "P"."TITLE" AS "T", "P".* FROM "POSTS"',
    Table(FDb, 'posts').Select('id, p.title as t, p.*').ToSql);
  try
    Table(FDb, 'posts').Select('id; drop table posts');
    Fail('hostile column list must raise');
  except
    on EQueryError do ;
  end;
end;

procedure TTestCastaliaQuery.JoinBuildsQualifiedNames;
begin
  CheckEquals('SELECT * FROM "POSTS" INNER JOIN "USERS" ON "USERS"."ID" = "POSTS"."USER_ID"' +
    ' LEFT JOIN "TAGS" ON "TAGS"."POST_ID" = "POSTS"."ID"',
    Table(FDb, 'posts').Join('users', 'users.id', '=', 'posts.user_id')
      .LeftJoin('tags', 'tags.post_id', '=', 'posts.id').ToSql);
end;

procedure TTestCastaliaQuery.OrderByAndDirectionWhitelist;
begin
  CheckEquals('SELECT * FROM "T" ORDER BY "A" DESC, "B" ASC',
    Table(FDb, 't').OrderBy('a', 'DESC').OrderBy('b').ToSql);
  try
    Table(FDb, 't').OrderBy('a', 'desc; drop table t');
    Fail('bad direction must raise');
  except
    on EQueryError do ;
  end;
end;

procedure TTestCastaliaQuery.LimitOffsetFirebird;
begin
  CheckEquals('SELECT * FROM "T" ROWS 10', Table(FDb, 't').Limit(10).ToSql);
  CheckEquals('SELECT * FROM "T" ROWS 21 TO 30', Table(FDb, 't').Limit(10).Offset(20).ToSql);
  CheckEquals('SELECT * FROM "T" ROWS 6 TO 2147483647', Table(FDb, 't').Offset(5).ToSql);
end;

procedure TTestCastaliaQuery.LimitOffsetSQLite;
begin
  UseDialect(dSQLite);
  CheckEquals('SELECT * FROM "t" LIMIT 10', Table(FDb, 't').Limit(10).ToSql);
  CheckEquals('SELECT * FROM "t" LIMIT 10 OFFSET 20', Table(FDb, 't').Limit(10).Offset(20).ToSql);
  CheckEquals('SELECT * FROM "t" LIMIT -1 OFFSET 5', Table(FDb, 't').Offset(5).ToSql);
  try
    Table(FDb, 't').Limit(0);
    Fail('Limit 0 must raise');
  except
    on EQueryError do ;
  end;
end;

procedure TTestCastaliaQuery.HostileIdentifiersRaise;
begin
  CheckRaises('quote', 'posts', 'a"b');
  CheckRaises('semicolon', 'posts', 'a; drop table x');
  CheckRaises('space', 'posts', 'a b');
  CheckRaises('empty segment', 'posts', 'a..b');
  CheckRaises('leading digit', 'posts', '1a');
  CheckRaises('empty', 'posts', '');
  CheckRaises('comment', 'posts', 'a--');
  CheckRaises('star in where', 'posts', 'a*');
  CheckRaises('hostile table', 'posts"; drop', 'a');
  CheckRaises('table with space', 'posts p', 'a');
end;

procedure TTestCastaliaQuery.HostileOperatorRaises;
begin
  try
    Table(FDb, 't').Where('a', '= 1 OR 1=1 --', 1);
    Fail('hostile operator must raise');
  except
    on EQueryError do ;
  end;
end;

procedure TTestCastaliaQuery.HostileValueStaysInParams;
var
  Q: IQuery;
  Evil: string;
begin
  Evil := '''; DROP TABLE users; --';
  Q := Table(FDb, 'users').Where('name', '=', Evil);
  CheckEquals('SELECT * FROM "USERS" WHERE "NAME" = ?', Q.ToSql);
  CheckEquals(Evil, VarToStr(Q.Param(0)));
end;

procedure TTestCastaliaQuery.UnassignedValueRaises;
var
  V: Variant;
begin
  V := Unassigned;
  try
    Table(FDb, 't').Where('a', '=', V);
    Fail('unassigned must raise');
  except
    on EQueryError do ;
  end;
end;

procedure TTestCastaliaQuery.GetReturnsRows;
var
  Rows: TCastaliaRows;
begin
  FFake.EnqueueRow(['id', 1, 'title', 'Hello']);
  Rows := Table(FDb, 'posts').Where('id', 1).Get;
  try
    CheckEquals(1, Rows.Count);
    CheckEquals('Hello', Rows.Row(0).AsString('TITLE'));
  finally
    Rows.Free;
  end;
  CheckEquals('SELECT * FROM "POSTS" WHERE "ID" = ?', FFake.LastSql);
  CheckEquals(1, Integer(FFake.LastParams[0]));
end;

procedure TTestCastaliaQuery.FirstReturnsRowOrNil;
var
  Row: TCastaliaRow;
begin
  FFake.EnqueueRow(['id', 7]);
  Row := Table(FDb, 'posts').OrderBy('id').First;
  try
    CheckNotNull(Row);
    CheckEquals(7, Row.AsInteger('id'));
  finally
    Row.Free;
  end;
  CheckEquals('SELECT * FROM "POSTS" ORDER BY "ID" ASC ROWS 1', FFake.LastSql);
  Row := Table(FDb, 'posts').First;
  CheckNull(Row);
end;

procedure TTestCastaliaQuery.CountAndExists;
begin
  FFake.EnqueueRow(['c', 42]);
  CheckEquals(42, Table(FDb, 'posts').Where('published', True).OrderBy('id').Limit(5).Count);
  CheckEquals('SELECT COUNT(*) AS C FROM "POSTS" WHERE "PUBLISHED" = ?', FFake.LastSql);
  FFake.EnqueueRow(['c', 0]);
  Check(not Table(FDb, 'posts').Exists);
  FFake.EnqueueRow(['c', 1]);
  Check(Table(FDb, 'posts').Exists);
end;

procedure TTestCastaliaQuery.PaginateCountsThenPages;
var
  Rows: TCastaliaRows;
  Total: Int64;
begin
  FFake.EnqueueRow(['c', 95]);
  Rows := Table(FDb, 'posts').OrderBy('id').Paginate(3, 10, Total);
  try
    CheckEquals(95, Total);
  finally
    Rows.Free;
  end;
  CheckEquals(2, FFake.StatementCount);
  CheckEquals('SELECT COUNT(*) AS C FROM "POSTS"', FFake.SqlAt(0));
  CheckEquals('SELECT * FROM "POSTS" ORDER BY "ID" ASC ROWS 21 TO 30', FFake.SqlAt(1));
end;

procedure TTestCastaliaQuery.InsertReturnsKey;
begin
  FFake.EnqueueRow(['ID', 12]);
  CheckEquals(12, Table(FDb, 'posts').Insert(['title', 'Hi', 'body', Null]));
  CheckEquals('INSERT INTO "POSTS" ("TITLE", "BODY") VALUES (?, ?) RETURNING "ID"', FFake.LastSql);
  CheckEquals('Hi', VarToStr(FFake.LastParams[0]));
  Check(VarIsNull(FFake.LastParams[1]));
  FFake.EnqueueRow(['post_id', 3]);
  CheckEquals(3, Table(FDb, 'posts').Key('post_id').Insert(['title', 'x']));
  CheckEquals('INSERT INTO "POSTS" ("TITLE") VALUES (?) RETURNING "POST_ID"', FFake.LastSql);
end;

procedure TTestCastaliaQuery.InsertSQLiteUsesLastRowid;
begin
  UseDialect(dSQLite);
  FFake.EnqueueRow(['id', 9]);
  CheckEquals(9, Table(FDb, 'posts').Insert(['title', 'Hi']));
  CheckEquals(2, FFake.StatementCount);
  CheckEquals('INSERT INTO "posts" ("title") VALUES (?)', FFake.SqlAt(0));
  CheckEquals('SELECT last_insert_rowid() AS id', FFake.SqlAt(1));
  { a key the caller supplied is returned as is, with no second statement }
  CheckEquals(40, Table(FDb, 'posts').Insert(['id', 40, 'title', 'x']));
  CheckEquals(3, FFake.StatementCount);
end;

procedure TTestCastaliaQuery.InsertNoKeyExecutes;
begin
  Table(FDb, 'tags').InsertNoKey(['post_id', 1, 'name', 'delphi']);
  CheckEquals('INSERT INTO "TAGS" ("POST_ID", "NAME") VALUES (?, ?)', FFake.LastSql);
  CheckEquals(2, Length(FFake.LastParams));
end;

procedure TTestCastaliaQuery.InsertBadPairsRaise;
begin
  try
    Table(FDb, 't').Insert(['a']);
    Fail('odd pairs must raise');
  except
    on EQueryError do ;
  end;
  try
    Table(FDb, 't').Insert([1, 2]);
    Fail('non-string name must raise');
  except
    on EQueryError do ;
  end;
  try
    Table(FDb, 't').Insert(['a"b', 2]);
    Fail('hostile column must raise');
  except
    on EQueryError do ;
  end;
  try
    Table(FDb, 't').Where('a', 1).Insert(['a', 2]);
    Fail('Insert with Where must raise');
  except
    on EQueryError do ;
  end;
  CheckEquals(0, FFake.StatementCount);
end;

procedure TTestCastaliaQuery.UpdateBindsSetBeforeWhere;
begin
  FFake.Affected := 1;
  CheckEquals(1, Table(FDb, 'posts').Where('id', 9).Update(['title', 'New', 'views', 3]));
  CheckEquals('UPDATE "POSTS" SET "TITLE" = ?, "VIEWS" = ? WHERE "ID" = ?', FFake.LastSql);
  CheckEquals('New', VarToStr(FFake.LastParams[0]));
  CheckEquals(3, Integer(FFake.LastParams[1]));
  CheckEquals(9, Integer(FFake.LastParams[2]));
end;

procedure TTestCastaliaQuery.UpdateAndDeleteNeedWhere;
begin
  try
    Table(FDb, 'posts').Update(['a', 1]);
    Fail('Update without Where must raise');
  except
    on EQueryError do ;
  end;
  try
    Table(FDb, 'posts').Delete;
    Fail('Delete without Where must raise');
  except
    on EQueryError do ;
  end;
  try
    Table(FDb, 'posts').Where('a', 1).Limit(1).Delete;
    Fail('Delete with Limit must raise');
  except
    on EQueryError do ;
  end;
  CheckEquals(0, FFake.StatementCount);
end;

procedure TTestCastaliaQuery.UpdateAllDeleteAllAllowed;
begin
  Table(FDb, 'posts').UpdateAll(['a', 1]);
  CheckEquals('UPDATE "POSTS" SET "A" = ?', FFake.LastSql);
  Table(FDb, 'posts').DeleteAll;
  CheckEquals('DELETE FROM "POSTS"', FFake.LastSql);
  Table(FDb, 'posts').Where('id', 4).Delete;
  CheckEquals('DELETE FROM "POSTS" WHERE "ID" = ?', FFake.LastSql);
end;

procedure TTestCastaliaQuery.TransactionRollsBackWhenReleased;
var
  Tx: ITransaction;
begin
  Tx := FDb.BeginTransaction;
  Check(FDb.InTransaction);
  Tx := nil;
  Check(not FDb.InTransaction);
  CheckEquals(1, FFake.Rollbacks);
  CheckEquals(0, FFake.Commits);
end;

procedure TTestCastaliaQuery.TransactionCommit;
var
  Tx: ITransaction;
begin
  Tx := FDb.BeginTransaction;
  Tx.Commit;
  Tx := nil;
  CheckEquals(1, FFake.Commits);
  CheckEquals(0, FFake.Rollbacks);
  Check(not FDb.InTransaction);
end;

procedure TTestCastaliaQuery.NestedTransactionRaises;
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
  Tx.Commit;
end;

procedure TTestCastaliaQuery.RowAccessors;
var
  Row: TCastaliaRow;
begin
  Row := TCastaliaRow.Create;
  try
    Row.Add('ID', 5);
    Row.Add('NAME', 'Ana');
    Row.Add('NOTE', Null);
    Row.Add('PRICE', 2.5);
    Row.Add('OK', True);
    CheckEquals(5, Row.AsInteger('id'));
    CheckEquals('Ana', Row.AsString('name'));
    Check(Row.IsNull('note'));
    CheckEquals('', Row.AsString('note'));
    CheckEquals(2.5, Row.AsFloat('price'), 0.0001);
    Check(Row.AsBoolean('ok'));
    Check(not Row.Has('nope'));
    try
      Row.Get('nope');
      Fail('unknown field must raise');
    except
      on EDataError do ;
    end;
  finally
    Row.Free;
  end;
end;

procedure TTestCastaliaQuery.GlassBridgeRendersRows;
var
  Rows: TCastaliaRows;
  Data: TGlassValue;
begin
  FFake.EnqueueRow(['TITLE', 'A & B']);
  Rows := Table(FDb, 'posts').Get;
  try
    Data := TGlassValue.Create(gkMap);
    try
      Data.Put('posts', RowsToGlass(Rows));
      CheckEquals('[A &amp; B]',
        GlassRender('@foreach(posts as p)[{{ p.title }}]@endforeach', Data));
    finally
      Data.Free;
    end;
  finally
    Rows.Free;
  end;
end;

initialization
  RegisterTest(TTestCastaliaQuery.Suite);

end.
