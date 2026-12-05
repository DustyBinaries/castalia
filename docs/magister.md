# Magister (command line)

`magister/` holds the Castalia CLI. It uses only the Delphi RTL (no Indy, no
framework units) and builds with `make` in that folder (`build\Magister.exe`).

    magister route:list [app.exe]
    magister make:controller <Name> [--resource|-r] [--dir=<folder>] [--force]
    magister make:middleware <Name> [--dir=<folder>] [--force]
    magister help

Exit codes: 0 ok, 1 the command failed, 2 usage error.

Planned (ROADMAP phase 4): `new`, `serve`, `build`, `make:model`,
`make:migration`, `migrate`. Only the commands above exist.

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

Generated files use CRLF line breaks. `MagisterGenerators` is pure text-in/text-out
(`ControllerSource`, `ControllerBaseName`, ...) and `MagisterCommands.RunCommand`
returns its messages in a `TStrings`, which is how `tests/TestMagister.pas` drives
them.
