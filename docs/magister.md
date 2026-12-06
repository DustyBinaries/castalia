# Magister (command line)

`magister/` holds the Castalia CLI. It uses only the Delphi RTL (no Indy, no
framework units) and builds with `make` in that folder (`build\Magister.exe`).

    magister new <App> [--dir=<folder>] [--castalia=<src folder>] [--force]
    magister build [--delphi=<version>] [--dcc=<dcc32.exe>]
    magister serve [--port=N] [--no-build] [--delphi=<version>] [--dcc=<dcc32.exe>]
    magister route:list [app.exe]
    magister make:controller <Name> [--resource|-r] [--dir=<folder>] [--force]
    magister make:middleware <Name> [--dir=<folder>] [--force]
    magister make:model <Name> [--fields=name:string,age:int,...] [--dir=<folder>] [--force]
    magister make:migration <name> [--dir=<folder>] [--force]
    magister migrate [app.exe]
    magister migrate:rollback [--steps=N] [app.exe]
    magister migrate:status [app.exe]
    magister make:seeder <Name> [--dir=<folder>] [--force]
    magister db:seed [--class=Name] [app.exe]
    magister help

Exit codes: 0 ok, 1 the command failed, 2 usage error.

Planned (ROADMAP phase 4): `glassbead:compile`, `make:muse`. Only the commands above exist.

## new, build, serve

    magister new Shop
    cd Shop
    magister serve

`new <App>` creates `<App>` (under `--dir`, default the current directory) with:

- `<App>.dpr`: a console program with a home page, `/hello/:name` and `/health`, config from
  `<app>.ini` (port, debug), and the `RunRouteListCommand` hook, so `magister route:list` works
  at once. Units are listed without `in` clauses: the compiler finds them on the search path.
- `<app>.ini`: `[app] port=8080`, `debug=false` (environment variables override, e.g.
  `CASTALIA_APP_PORT`).
- `magister.ini`: `[project] app=`, `castalia=` (the Castalia `src` folder), `delphi=` (a version
  label), and `[paths] units=`/`include=` for extra search folders.
- `.gitignore`.

The name must be a plain identifier (it is the program name) and may not equal a unit the
starter uses (`SysUtils`, `CastaliaApp`, ...). The `src` folder is `--castalia`, else
`CASTALIA_HOME\src`, else the one found above `magister.exe`; it is stored relative to the project
when that is at most three levels up, absolute otherwise. Nothing is overwritten without `--force`
(the check happens before anything is written).

`build` runs in the project folder (it needs `magister.ini`) and compiles `<App>.dpr` into `.uild`
with `dcc32 -Q -N -E -U -I`. Search paths mirror the example Makefiles: the `src` folder,
`[paths]`, json4delphi and the ACBr include folder under `%COMPONENTES%`, and for Delphi 7 Indy 10
under `%COMPONENTES%\Indy10` (set `CASTALIA_INDY` to a semicolon list to replace it, which is how
other versions point at their own Indy). The compiler is, in order: `--dcc`; the version in
`--delphi` or `magister.ini`; Delphi 7; `dcc32` from PATH. Versions are looked up in the registry
(HKCU, then HKLM, both views): `7`, `2005`, `2006`, `2007`, `2009`, `2010`, `xe`, `xe2`..`xe8`, `10`
(Seattle), `10.1`..`10.4`, `11`, `12`. XE2 and later get `-NSSystem;System.Win;Winapi`.
Exit code 1 when the compile fails (the compiler's output is shown).

`serve` builds (unless `--no-build`), sets `CASTALIA_APP_PORT` when `--port` is given, runs
`build\<App>.exe` in the project folder sharing the console and waits. The starter stops on Enter;
Ctrl+C stops both. It prints directly rather than through the command's output list, because it
runs until the app exits. Stop a running app before the next build: Windows locks the exe.

Only Delphi 7 has been exercised end to end. The registry lookup works for any listed version
(checked against Delphi 10.4 here), but the framework's modern-compiler branch does not compile yet
(`CastaliaCrypto` stops it), so builds with newer versions fail until that is done.

## route:list

Routes are registered by running code, so Magister cannot read them from source.
The app prints its own table when started with `-castalia-routes`. Add one line to
the program after the routes are registered and before `App.Start`:

```pascal
uses CastaliaRouteList;
...
  Users.RegisterRoutes(App.Router);
  if RunRouteListCommand(App.Router) then Exit;
  App.Start;
```

`magister route:list` then runs the app with that switch and shows the table:

```
METHOD  URI                      NAME          ACTION
GET     /api/todos               todos.index   TTodoController@Index
GET     /api/todos/:id(int:1..)  todos.show    TTodoController@Show
GET     /*path                                 TCastaliaStaticFiles
```

- With no argument it runs the only `.exe` in `.\build`; with several, name one.
- The app runs in the **current directory**, so relative config files resolve as
  they do when you start it by hand. Start it from the app's own folder.
- The app's startup code runs up to the hook (config loading, services, anything
  printed). Output before the table is dropped. If the app prints no table
  (the hook is missing) Magister says so and shows what the app printed.
- ACTION is `Controller@Action` for controller routes. For a plain handler it is
  `Class.Method` when the method is published, else just `Class`: Delphi 7 keeps
  no names for other methods.
- Middleware is global in Castalia and is not listed per route.
- `CastaliaRouteList` also exports `FormatRouteTable(Router)` and
  `DescribeRouteHandler(Route)` for your own tooling; `TCastaliaRouter` gained
  `RouteCount` / `RouteAt(Index)`.

## make:controller

    magister make:controller User
    magister make:controller Order --resource --dir=src\controllers

Writes `<Name>Controller.pas` with `T<Name>Controller = class(TCastaliaController)`
(see [Controllers](controllers.md)). `user`, `User`, `UserController` and
`TUserController` all mean `User`. The name must be a plain identifier (ASCII
letters, digits, `_`, not starting with a digit), so it cannot point outside the
target folder.

- Default: one published action, `Index`.
- `--resource` / `-r`: `Index`, `Show`, `Store`, `Update`, `Delete` and the
  route-bound `Id` property. The bodies are stubs that answer JSON.
- `--dir` defaults to the current directory and is created when missing.
- An existing file is never overwritten unless `--force` is given.
- Afterwards it prints the line to register it, e.g.
  `Router.Resource('/order', TOrderController);` (the path is just the lower-cased
  name; there is no pluralising, edit it). Adding the unit to the `.dpr` is yours.

## make:middleware

    magister make:middleware Auth --dir=src\middleware

Writes `AuthMiddleware.pas` with a plain class `TAuthMiddleware` (not a controller)
whose `Handle(Req, Res, var Proceed)` matches `TMiddlewareProc`. The body is a
stub that lets every request through, with a commented example of stopping one
(`Res.Error(401, ...); Proceed := False;`). `auth`, `AuthMiddleware` and
`TAuthMiddleware` all mean `Auth`. Same name rules, `--dir` and `--force`
behaviour as `make:controller`; `--resource` is rejected.

It prints how to wire it up (you free the object when the app stops):

```pascal
Auth := TAuthMiddleware.Create;
Router.Use(Auth.Handle);
```

Middleware is global and runs in registration order, so register it before the
routes it should guard and after anything that must run first (for example CORS
before an auth check).

## make:model

    magister make:model Product --fields=name,price:money,stock:int,active:bool

Writes `ProductModel.pas` with `TProduct = class(TCastaliaModel)` and one published
property per field (private field `FName`, `property Name: TCString read FName write
FName;`, ...). An `Id: Integer` key is added first when `--fields` has none. Each
published property is a column (`CreatedAt` is `created_at`) and the table is the plural
snake_case class name (`products`); see [Data layer](data.md). Glass Bead templates read
its published properties and a controller fills it from a request body with
`Bind(Model, 'name,price')` (an allowlist, see [Controllers](controllers.md)). `product`, `ProductModel` and
`TProductModel` all mean `Product`; the class is `T<Name>`, the unit `<Name>Model`.

Without `--fields` the model has one `Id: Integer`. Each field is `name` or
`name:type`; no type means string. Types (any case):

| Type | Delphi type |
|------|-------------|
| `string`, `str`, `text` | `TCString` (UTF-8, see [Strings](strings.md)); adds `CastaliaStrings` to `uses` |
| `int`, `integer` | `Integer` |
| `int64`, `bigint` | `Int64` |
| `bool`, `boolean` | `Boolean` |
| `float`, `double`, `real` | `Double` |
| `date`, `datetime` | `TDateTime` |
| `currency`, `money`, `decimal` | `Currency` |

Field names get an upper-case first letter. Magister refuses a field that is
invalid, a Pascal reserved word (`end`, `label`, `class`, ...), would hide a member
every object has (`Free`, `ClassName`, ...), is listed twice (any case), has an
unknown type, or leaves an empty entry (`a,,b`, trailing comma). Nothing is written
in that case. `--dir`, `--force` and the overwrite rule are as for `make:controller`.

Generated files use CRLF line breaks. `MagisterGenerators` is pure text-in/text-out
(`ControllerSource`, `ControllerBaseName`, ...) and `MagisterCommands.RunCommand`
returns its messages in a `TStrings`, which is how `tests/TestMagister.pas` drives
them.

## make:migration, migrate, migrate:rollback, migrate:status

`make:migration create_posts_table` writes `CreatePostsTableMigration.pas`: class
`TCreatePostsTable` (a `TMigration`) named `<yyyy_mm_dd_hhnnss>_create_posts_table`,
with `Up`/`Down` stubs. `create_posts_table`, `CreatePostsTable` and
`TCreatePostsTableMigration` are the same name. It prints the `uses` entry and the
`Migrator.Add(TCreatePostsTable.Create);` line to paste next to the other migrations.
`--dir` and `--force` work as for `make:controller`.

`migrate`, `migrate:rollback` and `migrate:status` run the app (like `route:list`: the
only `.exe` in `.\build`, or the one you name) with `-castalia-migrate`,
`-castalia-migrate-rollback[=N]` or `-castalia-migrate-status` and show what it prints.
The app must call `RunMigrationCommand(Migrator)` (unit `CastaliaMigrate`) after it
registers its migrations and before `Start`; an app that does not gets a hint. Run them
from the app's folder: the app reads its config (`blog.ini`, `CASTALIA_*`) from there.
The exit code is the app's (1 when a migration fails). `--steps=N` is for
`migrate:rollback` only. See `docs/data.md`.

## make:seeder, db:seed

`make:seeder post` writes `PostSeeder.pas`: class `TPostSeeder` (a `TSeeder`, name
`PostSeeder`) with a `Run(ADb)` stub. `post`, `PostSeeder` and `TPostSeeder` are the same
name. It prints the `Seeds.Add(TPostSeeder.Create);` line to register it.

`db:seed` runs the app (like `migrate`) with `-castalia-seed`, or `-castalia-seed=Name`
for `--class=Name`, and shows what it prints. The app must call `RunSeedCommand(Seeds)`
(unit `CastaliaSeed`) after registering its seeders and before `Start`. Seeders leave no
history, so write them to be repeatable. The exit code is the app's. See `docs/data.md`.
