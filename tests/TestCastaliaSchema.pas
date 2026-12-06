unit TestCastaliaSchema;

{$I ..\src\Castalia.inc}

interface

uses
  SysUtils, Variants, TestFramework, CastaliaStrings, CastaliaData, CastaliaDataFake,
  CastaliaQuery, CastaliaSchema;

type
  TTestCastaliaSchema = class(TTestCase)
  private
    FFake: TFakeConnection;
    FDb: IConnection;
    FSchema: TSchema;
    procedure UseDialect(ADialect: TDialect);
    procedure CheckBuilderRaises(const AMsg: string; ABuild: ITableBuilder);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure SQLiteTable;
    procedure FirebirdTableWithGeneratorAndTrigger;
    procedure TypesPerDialect;
    procedure DefaultsAreEscapedLiterals;
    procedure DefaultNowForDatesOnly;
    procedure ModifiersNeedAColumn;
    procedure IdRules;
    procedure HostileNamesRaise;
    procedure EmptyTableRaises;
    procedure FirebirdNameLengthIsChecked;
    procedure AlterAddsOneStatementPerColumn;
    procedure AlterSQLiteRules;
    procedure RunExecutesInOrder;
    procedure IndexStatements;
    procedure DropTableDropsTheFirebirdGenerator;
    procedure HasTableQueries;
    procedure LiteralsFromVariants;
  end;

implementation

procedure TTestCastaliaSchema.SetUp;
begin
  UseDialect(dSQLite);
end;

procedure TTestCastaliaSchema.TearDown;
begin
  FSchema.Free;
  FDb := nil;
  FFake := nil;
end;

procedure TTestCastaliaSchema.UseDialect(ADialect: TDialect);
begin
  FSchema.Free;
  FDb := nil;
  FFake := TFakeConnection.Create(ADialect);
  FDb := FFake;
  FSchema := TSchema.Create(FDb);
end;

procedure TTestCastaliaSchema.CheckBuilderRaises(const AMsg: string; ABuild: ITableBuilder);
begin
  try
    ABuild.ToSql;
    Fail(AMsg);
  except
    on EQueryError do ;
  end;
end;

procedure TTestCastaliaSchema.SQLiteTable;
begin
  CheckEquals('create table "posts" ("id" integer primary key autoincrement, ' +
    '"slug" varchar(120) not null unique, "title" varchar(200) not null, "body" text not null, ' +
    '"published" smallint default 1 not null, "created_at" timestamp not null)',
    FSchema.CreateTable('posts').Id
      .Str('slug', 120).NotNull.Unique
      .Str('title', 200).NotNull
      .Text('body').NotNull
      .Bool('published').Default(True).NotNull
      .Timestamp('created_at').NotNull.ToSql);
end;

procedure TTestCastaliaSchema.FirebirdTableWithGeneratorAndTrigger;
begin
  UseDialect(dFirebird);
  CheckEquals('create table "POSTS" ("ID" integer not null primary key, ' +
    '"SLUG" varchar(120) not null unique, "BODY" blob sub_type text);' + #10 +
    'create generator "GEN_POSTS_ID";' + #10 +
    'create trigger "POSTS_BI" for "POSTS" active before insert position 0 as begin ' +
    'if (new."ID" is null) then new."ID" = gen_id("GEN_POSTS_ID", 1); end',
    FSchema.CreateTable('posts').Id.Str('slug', 120).NotNull.Unique.Text('body').ToSql);
end;

procedure TTestCastaliaSchema.TypesPerDialect;
const
  Sql = 'create table "T" ("A" integer, "B" bigint, "C" double precision, "D" smallint, ' +
    '"E" date, "F" timestamp)';
begin
  CheckEquals('create table "t" ("a" integer, "b" bigint, "c" double precision, ' +
    '"d" smallint, "e" date, "f" timestamp)',
    FSchema.CreateTable('t').Int('a').BigInt('b').Float('c').Bool('d').Date('e').Timestamp('f').ToSql);
  UseDialect(dFirebird);
  CheckEquals(Sql, FSchema.CreateTable('t').Int('a').BigInt('b').Float('c').Bool('d')
    .Date('e').Timestamp('f').ToSql);
end;

procedure TTestCastaliaSchema.DefaultsAreEscapedLiterals;
begin
  CheckEquals('create table "t" ("a" varchar(10) default ''it''''s'' not null, ' +
    '"b" integer default -3, "c" double precision default 2.500000, "d" integer default null)',
    FSchema.CreateTable('t').Str('a', 10).Default('it''s').NotNull
      .Int('b').Default(-3).Float('c').Default(2.5).Int('d').Default(Null).ToSql);
  try
    FSchema.CreateTable('t').Str('a').Default('x' + #10 + 'y');
    Fail('control characters must raise');
  except
    on EQueryError do ;
  end;
end;

procedure TTestCastaliaSchema.DefaultNowForDatesOnly;
begin
  CheckEquals('create table "t" ("a" timestamp default current_timestamp not null, ' +
    '"b" date default current_date)',
    FSchema.CreateTable('t').Timestamp('a').DefaultNow.NotNull.Date('b').DefaultNow.ToSql);
  try
    FSchema.CreateTable('t').Int('a').DefaultNow;
    Fail('DefaultNow on an integer must raise');
  except
    on EQueryError do ;
  end;
end;

procedure TTestCastaliaSchema.ModifiersNeedAColumn;
begin
  try
    FSchema.CreateTable('t').NotNull;
    Fail('NotNull with no column must raise');
  except
    on EQueryError do ;
  end;
  try
    FSchema.CreateTable('t').Id.NotNull;
    Fail('NotNull on Id must raise');
  except
    on EQueryError do ;
  end;
end;

procedure TTestCastaliaSchema.IdRules;
begin
  CheckEquals('create table "t" ("pk" integer primary key autoincrement)',
    FSchema.CreateTable('t').Id('pk').ToSql);
  try
    FSchema.CreateTable('t').Id.Id('other');
    Fail('two Id columns must raise');
  except
    on EQueryError do ;
  end;
  try
    FSchema.AlterTable('t').Id;
    Fail('Id in ALTER must raise');
  except
    on EQueryError do ;
  end;
end;

procedure TTestCastaliaSchema.HostileNamesRaise;
begin
  try
    FSchema.CreateTable('t"; drop table x; --');
    Fail('hostile table must raise');
  except
    on EQueryError do ;
  end;
  try
    FSchema.CreateTable('t').Int('a b');
    Fail('hostile column must raise');
  except
    on EQueryError do ;
  end;
  try
    FSchema.CreateTable('t').Str('a', 0);
    Fail('bad length must raise');
  except
    on EQueryError do ;
  end;
  try
    FSchema.CreateIndex('i', 't', 'a, b"c');
    Fail('hostile index column must raise');
  except
    on EQueryError do ;
  end;
  CheckEquals(0, FFake.StatementCount);
end;

procedure TTestCastaliaSchema.EmptyTableRaises;
begin
  CheckBuilderRaises('no columns', FSchema.CreateTable('t'));
end;

procedure TTestCastaliaSchema.FirebirdNameLengthIsChecked;
begin
  UseDialect(dFirebird);
  CheckBuilderRaises('generator name over 31', FSchema.CreateTable('a_very_long_table_name_here').Id);
end;

procedure TTestCastaliaSchema.AlterAddsOneStatementPerColumn;
begin
  CheckEquals('alter table "posts" add "subtitle" varchar(100);' + #10 +
    'alter table "posts" add "views" integer default 0 not null',
    FSchema.AlterTable('posts').Str('subtitle', 100).Int('views').Default(0).NotNull.ToSql);
end;

procedure TTestCastaliaSchema.AlterSQLiteRules;
begin
  CheckBuilderRaises('unique', FSchema.AlterTable('t').Str('a').Unique);
  CheckBuilderRaises('not null without default', FSchema.AlterTable('t').Int('a').NotNull);
  UseDialect(dFirebird);
  CheckEquals('alter table "T" add "A" varchar(255) not null unique',
    FSchema.AlterTable('t').Str('a').NotNull.Unique.ToSql);
end;

procedure TTestCastaliaSchema.RunExecutesInOrder;
begin
  UseDialect(dFirebird);
  FSchema.CreateTable('posts').Id.Str('slug').Run;
  CheckEquals(3, FFake.StatementCount);
  Check(Pos('create table', FFake.SqlAt(0)) = 1);
  Check(Pos('create generator', FFake.SqlAt(1)) = 1);
  Check(Pos('create trigger', FFake.SqlAt(2)) = 1);
end;

procedure TTestCastaliaSchema.IndexStatements;
begin
  FSchema.CreateIndex('posts_created', 'posts', 'created_at');
  CheckEquals('create index "posts_created" on "posts" ("created_at")', FFake.LastSql);
  FSchema.CreateIndex('u', 'posts', 'a, b', True);
  CheckEquals('create unique index "u" on "posts" ("a", "b")', FFake.LastSql);
  FSchema.DropIndex('u');
  CheckEquals('drop index "u"', FFake.LastSql);
end;

procedure TTestCastaliaSchema.DropTableDropsTheFirebirdGenerator;
begin
  FSchema.DropTable('posts');
  CheckEquals(1, FFake.StatementCount);
  CheckEquals('drop table "posts"', FFake.LastSql);
  UseDialect(dFirebird);
  FFake.EnqueueRow(['c', 1]);                 { the generator exists }
  FSchema.DropTable('posts');
  CheckEquals('drop table "POSTS"', FFake.SqlAt(0));
  CheckEquals('drop generator "GEN_POSTS_ID"', FFake.LastSql);
  FFake.EnqueueRow(['c', 0]);                 { no generator: nothing more }
  FSchema.DropTable('other');
  Check(Pos('drop generator', FFake.LastSql) = 0, 'no generator, no drop generator');
end;

procedure TTestCastaliaSchema.HasTableQueries;
begin
  FFake.EnqueueRow(['c', 1]);
  Check(FSchema.HasTable('posts'));
  CheckEquals('SELECT COUNT(*) AS C FROM "sqlite_master" WHERE "type" = ? AND "name" = ?', FFake.LastSql);
  UseDialect(dFirebird);
  FFake.EnqueueRow(['c', 0]);
  Check(not FSchema.HasTable('posts'));
  CheckEquals('POSTS', VarToStr(FFake.LastParams[0]));
end;

procedure TTestCastaliaSchema.LiteralsFromVariants;
begin
  CheckEquals('1', SqlLiteral(True));
  CheckEquals('0', SqlLiteral(False));
  CheckEquals('null', SqlLiteral(Null));
  CheckEquals('12', SqlLiteral(12));
  CheckEquals('''a''''b''', SqlLiteral('a''b'));
  try
    SqlLiteral(Now);
    Fail('dates are not supported as defaults');
  except
    on EQueryError do ;
  end;
end;

initialization
  RegisterTest(TTestCastaliaSchema.Suite);

end.
