# Data layer (Phase 5)

Status: **steps 1 to 6 built** (seeders: `CastaliaSeed`) (models: `CastaliaModel`, `TCastaliaModel`) (migrations: `CastaliaSchema`, `CastaliaMigrate`, Magister `make:migration`/`migrate*`) (`CastaliaData`, `CastaliaDataFake`, `CastaliaDataGlass`, `CastaliaQuery`, `CastaliaDataZeos`). Query tests in `tests/TestCastaliaQuery.pas` need no database; adapter tests in `tests/TestCastaliaDataAdapters.pas` run against SQLite and Firebird 2.5 (`make test-data`, below). Not built yet: eager loading, many-to-many, dirty tracking. Decisions taken: Zeos 7.2 as the adapter, Firebird 2.5 as the baseline, rows (`TCastaliaRow`) before models.

## Goals and non-goals

- The blog MVP needs Firebird; the roadmap exit needs one more database. SQLite is the second one, and it also lets the test suite run without a server.
- Every value reaches the database as a bound parameter. There is no API that concatenates a value into SQL.
- D7 subset: no generics, no closures. The fluent builder must not leak without them, which decides the ownership model below.
- Out of scope for the first slice: active-record models, schema builder, joins beyond a plain `Join`, connection-pool tuning.

## Units

| Unit | Contents | Depends on |
|---|---|---|
| `CastaliaData` | `IConnection`, `IResultSet`, `ITransaction`, `TDialect`, `EDataError`/`EQueryError`, `TCastaliaRow`/`TCastaliaRows`, `TRowsResultSet` | `CastaliaStrings` only (no DB components) |
| `CastaliaQuery` | `IQuery`, `TQueryBuilder`, SQL generation per dialect | `CastaliaData` |
| `CastaliaDataZeos` (built) | `ConnectSQLite(file, lib)`, `ConnectFirebird(host, db, user, password)`; ZDbc layer only, no `TDataSet` | Zeos 7.2.4 |
| `CastaliaDatabase` (built) | per-request connection factory: `AddDatabase`, `UseDatabase`, `Database(Req.Scope)` | `CastaliaContainer`, `CastaliaData` |
| `CastaliaDataFake` | `TFakeConnection` recording SQL and returning canned rows (tests) | `CastaliaData` |
| `CastaliaDataGlass` | `RowsToGlass`/`RowToGlass`: rows to a `TGlassValue` list/map for `@foreach` | `CastaliaData`, `CastaliaGlassBead` |

`CastaliaData` and `CastaliaQuery` must not `uses` Zeos, IBX or `DB`, the same way `CastaliaHttp` keeps Indy out. The adapter is the only unit that knows a component set. IBX/ADO adapters can follow without touching the rest.

## IConnection

```pascal
TDialect = (dFirebird, dSQLite);          // drives SQL generation only

IResultSet = interface
  function Next: Boolean;                 // advances; False when exhausted (no Eof/First dance)
  function FieldCount: Integer;
  function FieldName(I: Integer): TCString;
  function IsNull(const Field: TCString): Boolean;
  function AsString(const Field: TCString): TCString;      // UTF-8 (TCString) already
  function AsInteger(const Field: TCString): Int64;
  function AsFloat(const Field: TCString): Double;
  function AsBoolean(const Field: TCString): Boolean;
  function AsDateTime(const Field: TCString): TDateTime;
  function AsVariant(const Field: TCString): Variant;
  function ToRows: TCastaliaRows;         // reads everything; caller owns the list
end;

ITransaction = interface
  procedure Commit;
  procedure Rollback;                     // also what Release does if neither was called
end;

IConnection = interface
  function Dialect: TDialect;
  function Query(const Sql: TCString; const Params: array of Variant): IResultSet;
  function Execute(const Sql: TCString; const Params: array of Variant): Integer;  // rows affected
  function BeginTransaction: ITransaction; // nested call raises (no savepoints in v1)
  function InTransaction: Boolean;
end;
```

Decisions:

- **Positional `?` parameters in the interface.** The adapter rewrites them to whatever the component wants (`:p1`, `?`). The builder only ever emits `?`, so SQL text and values stay separate.
- **`array of Variant` for params.** D7 has `Variant`, and `array of const` loses `NULL` and `TDateTime`. A `Null` Variant binds SQL NULL. Strings are `TCString` (UTF-8 on D7); the adapter converts at the edge and sets the connection charset to UTF8, per the strings rule.
- **Interfaces, refcounted.** A connection or result set is held in an interface variable, like `ISessionStore`. A transaction rolls back when its last reference goes away without `Commit`, so an exception cannot leave one open:

  ```pascal
  Tx := Db.BeginTransaction;
  Table(Db, 'posts').Insert(...);
  Tx.Commit;                              // exception before this line = rollback
  ```
- **Rows plus a Glass Bead bridge.** `TCastaliaRow` is an ordered `Name=Variant` map (names match ignoring case). `RowsToGlass(Rows)` in `CastaliaDataGlass` builds the `TGlassValue` list a view loops over, so `@foreach(posts as p)` works with no copying code in the controller. The Firebird adapter should lower-case the names it reports.
- **No `LastInsertId`.** It does not exist on Firebird. `Insert` uses `RETURNING id` (Firebird 2.1+, SQLite 3.35+) and returns the key; the dialect knows the syntax.
- **Errors:** `EDataError` (not `EDatabaseError`, which is `DB`'s) with `SqlState`/`ErrorCode` and the SQL text (never the params, which may hold passwords). The 500 page already hides details unless `Debug` is on.

## Lifetime and threads (built: `CastaliaDatabase`)

Indy runs one thread per connection and a DB connection is not thread safe, so each request gets its own:

```pascal
// startup, before App.Start
AddZeosDatabase(App.Container, Config);       // db.driver, db.database, db.host, db.user, db.password, db.library
// or, for any other adapter:  AddDatabase(App.Container, MyApp.OpenDb);   // function: IConnection of object

// in a controller / handler
Db := Database(Req.Scope);
Rows := Table(Db, 'posts').Get;
```

- `IConnection` is registered as a **scoped** service, so it is opened lazily on the first `Database(...)` call of a request (requests that never touch the database never connect) and closed when the request's scope is freed. `IConnectionFactory` is also registered, for code that needs a connection outside a request (a migration run, a background job): `Container.Require(IConnectionFactory, F); Db := F.Open;`.
- `AddZeosDatabase` reads the settings once at registration and raises `EDataError` right away for a missing or unknown `db.driver` or a missing `db.database`, so a typo shows at startup. Each key can be overridden by its `CASTALIA_` variable (`CASTALIA_DB_PASSWORD`). Connection failures show up on the first request that needs one.
- v1 opens a new connection per request. A pool would be another `TConnectionFactory` behind the same registration; measure Firebird connect time before building it. Firebird connect cost is the thing to check.
- Never keep a connection beyond the request. D7 gotcha: an interface returned by a function call whose result you ignore stays alive until the end of the procedure, so `Database(Req.Scope);` as a statement can delay closing; assign it to a variable.
- SQLite `:memory:` is one private database per connection, so under this factory each request sees an empty database. Use a file for anything shared.

## Schema and migrations (built: `CastaliaSchema`, `CastaliaMigrate`)

`TSchema` writes portable DDL through a table builder (types: `Id`, `Str(n)`, `Text`, `Int`, `BigInt`, `Float`, `Bool`, `Date`, `Timestamp`; modifiers `NotNull`, `Unique`, `Default(value)`, `DefaultNow`), plus `AlterTable` (add columns), `DropTable`, `CreateIndex`/`DropIndex`, `HasTable` and `Execute` for anything else. `Id` is an auto-numbered integer key: SQLite `AUTOINCREMENT`, on Firebird 2.5 a generator `GEN_<TABLE>_<COLUMN>` and a trigger `<TABLE>_BI` (names are limited to 31 characters, `DropTable` drops the default generator). DDL cannot take parameters, so `Default` values are escaped into literals and names are validated like in the query builder. Not covered: dropping or changing columns, renames (SQLite 3.8 cannot; use `Execute`).

A migration is a class compiled into the app (Delphi cannot load classes at run time):

```pascal
TCreatePosts = class(TMigration)
  function Name: TCString; override;          // '2026_12_04_000001_create_posts_table'
  procedure Up(ASchema: TSchema); override;
  procedure Down(ASchema: TSchema); override;
end;

Migrator := TMigrator.Create(Db);              // Db: IConnection
Migrator.Add(TCreatePosts.Create);             // owned; names must be unique, letters/digits/_
Migrator.Migrate;                              // runs the pending ones as one batch
Migrator.Rollback;                             // undoes the last batch (Rollback(N): N batches)
Migrator.Status(Lines);                        // "[x] name (batch 1)" / "[ ] name" / "[?] unknown"
```

- **History:** the table `castalia_migrations` (`migration`, `batch`, `ran_at`) is created on first use. One `Migrate` call is one batch; `Rollback` runs `Down` newest first.
- **Atomic per migration:** each runs in its own transaction with its history row; a failure rolls that one back, stops the run and raises `EMigrationError` naming it (earlier ones stay applied). A `Down` you did not write raises. Rolling back needs every applied migration's class to be registered, and checks that before undoing anything.
- **Firebird:** objects created by DDL are usable only after the transaction commits, so do not create a table and fill it in the same migration. `Text` columns are `BLOB SUB_TYPE TEXT` there and read back as UTF-8 strings.
- **Ordering:** pending migrations run in name order, even if a later one already ran.
- **Command line:** the app calls `RunMigrationCommand(Migrator)` before `Start`; `-castalia-migrate`, `-castalia-migrate-rollback[=N]` and `-castalia-migrate-status` print the result and exit with 1 on error. `magister migrate`, `migrate:rollback --steps=N` and `migrate:status` run the app with those switches; `magister make:migration <name>` generates the class (`docs/magister.md`).
- **Tests:** `TestCastaliaSchema` (SQL for both dialects, fake connection, in `make test`) and the migration tests in `TestCastaliaDataAdapters` (real SQLite and Firebird, `make test-data`).
- **Not built:** savepoints, `migrate:fresh`/`reset`, a lock against two apps migrating at once.

## Seeders (built: `CastaliaSeed`)

A seeder is a class compiled into the app that fills tables with starter or demo rows:

```pascal
TWelcomePostSeeder = class(TSeeder)
  function Name: TCString; override;                 // 'WelcomePostSeeder'
  procedure Run(const ADb: IConnection); override;   // use ModelQuery / Table / models
end;

Seeds := TSeederRunner.Create(Db);
Seeds.Add(TWelcomePostSeeder.Create);                // owned; names unique (any case), letters/digits/_
Seeds.Run;                                           // every seeder, in the order added
Seeds.Run('WelcomePostSeeder');                      // one, by name (any case)
```

- **No history.** Unlike migrations, nothing records that a seeder ran, so running it twice runs it twice. Write `Run` to be repeatable: look a row up before inserting it (the blog's seeder checks the slug).
- **Order.** The order added is the run order, so add a seeder that creates users before one that creates their posts.
- **Atomic per seeder.** Each runs in its own transaction; an exception rolls that seeder back, stops the run and raises `ESeedError` naming it (earlier seeders stay committed).
- **Command line.** The app calls `RunSeedCommand(Seeds)` before `Start`; `-castalia-seed` runs all and `-castalia-seed=Name` one. `magister db:seed [--class=Name] [app.exe]` runs the app with that switch; `magister make:seeder <Name>` generates the class. Run `magister migrate` first: seeding does not create tables.
- **Blog.** `BlogSeeders` adds a welcome post; `db.auto_seed=true` (`CASTALIA_DB_AUTO_SEED`) runs the seeders at start, after the auto migrations.
- **Tests.** `TestCastaliaSeed` (fake connection: order, transactions, failure, names) and `BlogSeederIsRepeatable` in `TestCastaliaDataAdapters` (SQLite and Firebird).
- **Not built:** a production guard, seeder dependencies or `migrate --seed`, factories for fake data.

## Query builder

`Table(Db, 'posts')` (a function in `CastaliaQuery`; `IConnection` cannot carry it without a unit cycle) returns an **`IQuery`** (an interface), so a chain frees itself with no `try/finally`. Each call mutates and returns the same object; it is not a value type. Reusing one chain twice is therefore a bug, and the doc says so.

```pascal
Rows := Table(Db, 'posts')
  .Where('published', '=', True)
  .Where('created_at', '>', Cutoff)
  .OrderBy('created_at', 'desc')
  .Limit(10).Offset(20)
  .Get;                                   // TCastaliaRows, caller frees

Post := Table(Db, 'posts').Where('slug', '=', Slug).First;   // nil when absent
Id   := Table(Db, 'posts').Insert(['title', T, 'slug', S]);  // alternating name, value
N    := Table(Db, 'posts').Where('id', Id).Update(['title', T]); // rows affected
Table(Db, 'posts').Where('id', Id).Delete;
```

Surface for the first slice: `Select(cols)`, `Where`, `OrWhere`, `WhereIn(col, values)`, `WhereNull`, `WhereNotNull`, `OrderBy`, `Limit`, `Offset`, `Join(table, a, op, b)`, `Get`, `First`, `Count`, `Exists`, `Insert`, `Update`, `Delete`, `Paginate(Page, PerPage, out Total)` (for blog index pages), `Key(col)` (column Insert returns, default `id`), `InsertNoKey`, `UpdateAll`/`DeleteAll`, `ToSql`/`ParamCount`/`Param` (for tests and debugging). `Where(col, Null)` becomes `IS NULL`, `<>` with Null `IS NOT NULL`; an unassigned Variant raises. `OR` binds looser than `AND`, so group with `WhereRaw`. No aggregate `Select` yet (`Count` covers the common case).

Safety rules enforced in `CastaliaQuery`:

- **Identifiers** (table, column, `table.col`, alias) are validated against `[A-Za-z_][A-Za-z0-9_$]*` and quoted by the dialect. A bad name raises `EQueryError` when the call is made, as bad rule strings do in validation.
- **Operators** come from a whitelist: `= <> != < <= > >= like not like`. `OrderBy` direction is `asc`/`desc` only. `Limit`/`Offset` are integers.
- **Values** are always parameters. `Where('age','>',18)` produces `"AGE" > ?` with `18` bound.
- **`WhereRaw(sql, params)`** is the only escape hatch. It still takes parameters, its name makes it greppable in review, and `Delete`/`Update` without any `Where` raise unless you call `DeleteAll`/`UpdateAll` on purpose.
- Empty `WhereIn([])` generates `1 = 0`, not invalid SQL.

Dialect differences handled in one `TSqlGrammar` per dialect:

| Concern | Firebird | SQLite |
|---|---|---|
| Limit/offset | `ROWS m TO n` (2.x) | `LIMIT n OFFSET m` |
| Identifier quoting | `"NAME"` and fold to upper case when unquoted, so quote the case the schema was created with | `"name"` |
| Insert key | `RETURNING ID` (generator or identity set by the migration) | `RETURNING id` |
| Booleans | no BOOLEAN before FB 3, so `SMALLINT` 0/1; the adapter maps `True`/`False` | 0/1 |

Open point: Firebird upper-cases unquoted names. The proposal is that migrations create tables with unquoted names (stored upper-case) and the grammar upper-cases validated identifiers before quoting, so `Table('posts')` just works. Result fields are matched case-insensitively.

## Models (built: `CastaliaModel`)

A model is a class with published properties, one per column:

    type
      TPost = class(TCastaliaModel)
      private
        FId: Integer; FTitle: TCString; FPublishedAt: TDateTime;
      published
        property Id: Integer read FId write FId;
        property Title: TCString read FTitle write FTitle;
        property PublishedAt: TDateTime read FPublishedAt write FPublishedAt;
      end;

    Post := TPost.Create;  Post.Title := 'Hi';  Post.Save(Db);     // INSERT, sets Id
    Post := TPost(FindModel(Db, TPost, 7));                         // nil when absent
    Post.Title := 'New';  Post.Save(Db);                            // UPDATE ... WHERE id = ?
    Post.Delete(Db);
    List := AllModels(TPost, ModelQuery(Db, TPost).Where('title', 'Hi').OrderBy('id'));
    Post := TPost(FirstModel(TPost, ModelQuery(Db, TPost).Where('slug', S)));

- **Mapping.** Published, writable properties of plain types (Integer, Int64, Float, `TDateTime`, Boolean, string, enumerations as ordinals) are columns, named in snake_case (`PublishedAt` is `published_at`). The table is the class name without the `T`, snake_case and pluralised (`TBlogPost` is `blog_posts`, `TCategory` is `categories`). Override the class functions `TableName`, `KeyProperty` (default `Id`) or `ColumnFor` to change that. A read-only published property (a computed `Date`) is not a column but templates can read it.
- **Key.** `Id = 0` means not saved. `Save` inserts then, and stores the new key (through `RETURNING` or `last_insert_rowid()`), else updates by key. `Delete` removes by key and resets it to 0; `Refresh(Db)` reloads.
- **Values.** Booleans are stored as 1/0 (Firebird 2.5 has no boolean). A `TDateTime` of 0 is written as NULL. A NULL column leaves the property at its default. If the class has `CreatedAt`/`UpdatedAt` `TDateTime` properties, `Save` stamps them (`CreatedAt` only on insert and only if still 0).
- **Ownership.** Finders return `TCastaliaModel` (D7 has no generics), so you cast. The caller frees models; `TModelList` owns its items. `ModelsToGlass(List)` makes a Glass Bead list that refers to the models, so keep the list alive until the view is rendered.
- **Mass assignment.** Never implicit: `Post.Fill(Source, 'title,body', Errors)` (or the controller's `Bind(Post, 'title,body')`) sets only the names you list.
- **D7 gotcha.** RTTI lists published properties alphabetically, not in declaration order, so the column order in generated SQL is alphabetical. Do not depend on it.
- **Relations.** Three calls on a model, with the foreign key as an ordinary published Integer/Int64 property on the child:

  ```pascal
  Post := TPost(FindModel(Db, TPost, 7));
  Comments := AllModels(TComment, Post.HasMany(Db, TComment).OrderBy('created_at'));
  N := Post.HasMany(Db, TComment).Count;                  // HasMany returns an IQuery
  First := TComment(Post.HasOne(Db, TComment));           // nil when none
  Owner := TPost(Comment.BelongsTo(Db, TPost));           // nil when PostId = 0 or the row is gone
  ```

  Defaults: `HasMany`/`HasOne` filter the child on `<OwnClass>Id` (`TPost` gives `TComment.PostId`, column `post_id`), `BelongsTo` reads `<ParentClass>Id` on the model (`TPost.CategoryId` for a `TCategory`). Pass the property name as the last argument to use another (`'AuthorId'`). A missing or non-integer property, or `HasMany` on a model that was never saved, raises `EModelError` (no query runs until you load). Because `HasMany` is a query you can chain `Where`, `OrderBy`, `Limit`, `Paginate`, `Count`. The blog's post page lists comments this way (`BlogComment`).
- **Eager loading.** A loop calling `HasMany` per post is one query each (N+1). `EagerHasMany` and `EagerBelongsTo` load for a whole list in one query per 500 keys and return a `TRelatedModels` that owns what it loaded:

  ```pascal
  Posts := AllModels(TPost, ModelQuery(Db, TPost).OrderBy('id'));
  Comments := EagerHasMany(Db, Posts, TComment, '', 'created_at');   // fk default, order column
  for I := 0 to Posts.Count - 1 do
    List := Comments.ForKey(Posts.Model(I).KeyValue);                // TModelList, never nil

  Owners := EagerBelongsTo(Db, Comments2, TPost);                    // Owners.First(Comment.PostId)
  ```

  Same defaults and errors as `HasMany`/`BelongsTo` (every parent must be saved; a foreign key of 0 is skipped). The optional last argument of `EagerHasMany` is a child column that orders each group. An empty list runs no query. Lists passed in must hold one class. Free the `TRelatedModels` after the models you read from it are no longer needed; the lists from `ForKey` belong to it. Constraining the loaded rows (a `Where` on the children) is not supported yet.
- **Not built.** Many-to-many and pivot tables, cascading deletes (delete children yourself, or use a foreign key in the migration), dirty tracking (update writes every mapped column except the key and `CreatedAt`), soft deletes, events, casting beyond the types above. A model class needs `{$M+}` only if it does not descend from `TCastaliaModel` (which is a `TPersistent`).
- `magister make:model` writes a `TCastaliaModel` subclass (adding an `Id` key if `--fields` has none). The blog's `TPost` (`examples/blog/BlogPost.pas`) is the reference.

## Testing plan

- `TestQuery.pas`: SQL text and bound-parameter list for every builder call and both dialects, driven by `TFakeConnection` (no database). Includes injection cases: hostile identifiers and operators must raise, hostile values must appear only in the params array.
- `TestDataSqlite.pas`: the real adapter against an in-memory SQLite database, so `make test` needs no server. Covers NULL, UTF-8 round trip, transactions (commit, rollback on release, nested raises), `RETURNING`.
- A Firebird run is a separate make target that skips with a message when `CASTALIA_FB_DSN` is unset. Run it by hand before calling the exit check done.

## Build order

1. ~~`CastaliaData` + `TFakeConnection` + `CastaliaQuery` with the SQL-generation tests (no DB needed).~~ Done.
2. ~~`CastaliaDataZeos` with SQLite tests, then Firebird.~~ Done.
3. ~~`Req.Scope` factory registration~~ Done. ~~a small example (`examples/blog` skeleton)~~ Done (`examples/blog`).
4. ~~Migrations (`make:migration`, `migrate`, `migrate:rollback`).~~ Done.
5. ~~Models (`CastaliaModel`).~~ Done.

## Zeos adapter notes

- **Version:** Zeos **7.2.4** (`%COMPONENTES%\zeos-7.2.4-stable`), the last line that compiles on D7; 8.x does not. Put `src\core;dbc;parsesql;plain` on the unit path and `src` (for `Zeos.inc`) on the include path. Only the ZDbc units are used, so no VCL `DB` dependency. `CastaliaDataZeos` uses the SQLite and Firebird driver units, so both link in.
- **SQLite needs a 32-bit `sqlite3.dll`.** Point `CASTALIA_SQLITE_LIB` at one (Delphi Studio 21.0 ships `bin\sqlite3.dll`, SQLite 3.8.10.2), or put one next to the exe. Windows' own `winsqlite3.dll` crashes Zeos 7.2 on `Open`.
- **No `RETURNING` on SQLite.** That DLL is far older than 3.35, so for SQLite `Insert` runs the INSERT and then `SELECT last_insert_rowid()` (the key must be the `INTEGER PRIMARY KEY`), or returns the key the caller passed. Firebird uses `RETURNING`.
- **Firebird:** `fbclient.dll` (32-bit) must be on the path. Text is UTF-8 (`codepage=UTF8`), field names come back lower-cased, `NUMERIC/DECIMAL` arrive as `Double`, booleans bind as 0/1.
- **Running the adapter tests:** `make test-data` in `tests\` builds `build\data\CastaliaDataTests.exe`. It always runs the SQLite suite. Set `CASTALIA_FB_DB` (server-side path of an existing UTF-8 database; plus `CASTALIA_FB_HOST`, `CASTALIA_FB_USER`, `CASTALIA_FB_PASSWORD`) to run the same 11 tests on Firebird 2.5. The tests create and drop one table, `CASTALIA_T`.
- **Still open:** nothing pools connections.
