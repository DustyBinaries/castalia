# Castalia

A Laravel-inspired web framework for **Delphi 7**. Routing, middleware, controllers,
validation, sessions, authentication, templates, a database layer with migrations and models,
and a command line tool: all in the Delphi 7 language subset (no generics, no anonymous
methods), served by Indy 10.

```pascal
App := TCastaliaApp.Create(8080);
App.Router.Get('/hello/:name(alpha)', Pages.Greet);
App.Start;
```

> **Status.** Early. Castalia targets **Delphi 7 on Windows only**: newer Delphi versions are
> not supported and `Castalia.inc` stops the build with a message. Phases 0 to 8 of the
> [roadmap](ROADMAP.md) are built (HTTP kernel, router, sessions, auth, validation, Glass Bead
> templates, Magister, the data layer, caching, mail, queues, compile-time Muses, TLS, logging and
> metrics); runtime plugins and CI are not. See the [changelog](CHANGELOG.md).

## Contents

- [Requirements](#requirements) · [Compatibility](#compatibility)
- [Quick start](#quick-start)
- [Features](#features): [routing](#routing-and-middleware) · [controllers](#controllers) ·
  [validation](#validation) · [config](#configuration) · [container](#service-container) ·
  [sessions](#sessions) · [auth and CSRF](#authentication-and-csrf) ·
  [templates](#glass-bead-templates) · [static files](#static-files) · [uploads](#uploads) ·
  [database](#database) · [models](#models) · [migrations](#migrations-and-seeders) ·
  [Magister](#magister-cli) · [service](#windows-service) · [testing](#testing)
- [Examples](#examples) · [Documentation](#documentation) · [Versioning](#versioning) ·
  [Project layout](#project-layout)

## Requirements

- Delphi 7 (command-line compiler `dcc32`). Windows.
- [Indy 10](https://github.com/IndySockets/Indy), a recent revision (PUT/PATCH/DELETE bodies).
- `Jsons.pas` from json4delphi (all JSON goes through it); the sample setup takes it from the ACBr
  tree under `%COMPONENTES%`.
- Optional: Zeos 7.2.4 and a 32-bit `sqlite3.dll` or Firebird 2.5 for the database layer; DUnit
  for the test suite.

The build scripts read `%COMPONENTES%` (Indy under `%COMPONENTES%\Indy10`, json4delphi and
`ACBr.inc` under `%COMPONENTES%\ACBr`). See [`CLAUDE.md`](CLAUDE.md) for the details and gotchas.

### Compatibility

| Castalia | Delphi | Indy 10 | Zeos | OpenSSL (TLS) | SQLite | Firebird |
|----------|--------|---------|------|---------------|--------|----------|
| 0.1.x    | 7 (only) | recent revision | 7.2.4 | 1.0.x, 32-bit DLLs | 32-bit `sqlite3.dll` | 2.5 |

Other Delphi versions are refused by `Castalia.inc`. Zeos, OpenSSL, SQLite and Firebird are only
needed for the features that use them. A new row is added when a release changes this table.

## Quick start

Build Magister once, then scaffold, build and run an app:

```
cd magister && make                 :: builds build\Magister.exe, put it on PATH
magister new Shop
cd Shop
magister serve                      :: compiles, then http://localhost:8080
```

`new` writes `Shop.dpr` (a home page, `/hello/:name`, `/health`), `shop.ini` and `magister.ini`
(which Castalia checkout to build against). `magister route:list` shows the routes.
See [Magister](docs/magister.md).

## Features

Each example is minimal; the linked page has the full story.

### Routing and middleware

Handlers and middleware are plain `procedure of object`. First matching route wins; `HEAD` falls
back to `GET`. [Docs](docs/router.md)

```pascal
App.Router.Get('/users/:id(int)', Users.Show).Named('users.show');   // :id must be an integer
App.Router.Get('/files/*path', Files.Serve);                         // wildcard: rest of the path

App.Router.Group('/api');
  App.Router.Post('/users', Users.Store);                            // POST /api/users
App.Router.EndGroup;

Url := Req.UrlFor('users.show', ['id', '7']);                        // '/users/7'
```

```pascal
procedure TGuard.Handle(Req: TCastaliaRequest; Res: TCastaliaResponse; var Proceed: Boolean);
begin
  if Req.Header('X-API-Key') <> FKey then
  begin
    Res.Error(401, 'Missing or invalid API key');
    Proceed := False;                     // stop the pipeline
  end;
end;

App.Router.Use(Guard.Handle);             // runs in registration order, before the handler
App.Router.Use(App.CorsMiddleware);       // built in; also App.LogMiddleware and App.Health
```

### Controllers

Published `procedure Name;` methods are the actions (Delphi 7 stores no parameter RTTI, so that is
the only allowed shape). A new controller is created per request; route parameters bind into
same-named published properties. [Docs](docs/controllers.md)

```pascal
type
  TUserController = class(TCastaliaController)
  private
    FId: Integer;
  published
    property Id: Integer read FId write FId;      // from /users/:id
    procedure Index;
    procedure Show;
  end;

procedure TUserController.Show;
begin
  Respond(200, '{"id":' + IntToStr(Id) + '}');
end;

Router.Resource('/users', TUserController);       // Index, Show, Store, Update, Delete
```

### Validation

Rule strings; no regular expressions on Delphi 7, so the rules are a fixed set of named checks.
[Docs](docs/validation.md)

```pascal
procedure TSignupController.Store;
begin
  if not Validate('name=required|max:50;email=required|email;age=integer|between:13,120') then
    Exit;                                   // a 422 with the field messages is already written
  ...
end;
```

### Configuration

INI file plus environment overrides: `[database] host=...` is read as `database.host` and can be
overridden by `CASTALIA_DATABASE_HOST`. [Docs](docs/configuration.md)

```pascal
Config := TCastaliaConfig.Create;
Config.LoadFromFile('app.ini');
Port := Config.GetInt('app.port', 8080);
```

### Service container

Interface-based dependency injection (GUID keys, factory methods) with singleton, scoped and
transient lifetimes. Every request gets its own scope as `Req.Scope`. [Docs](docs/container.md)

```pascal
App.Container.AddSingleton(IClock, MakeClock);        // one instance
App.Container.AddScoped(IGreeter, MakeGreeter);       // one per request

Req.Scope.Require(IGreeter, Greeter);                 // in a handler
```

### Sessions

Server-side sessions behind a signed, HttpOnly cookie, lazy (a request that never touches the
session gets no cookie), with flash messages and fixation protection. [Docs](docs/sessions.md)

```pascal
Sessions := TSessionManager.Create(TFileSessionStore.Create('sessions', 7200), AppKey);
App.Router.Use(Sessions.Middleware);
App.AddFinisher(Sessions.Finish);

SessionOf(Req).Put('user_id', '42');
SessionOf(Req).Flash('notice', 'Saved');              // visible on the next request only
```

### Authentication and CSRF

PBKDF2-HMAC-SHA256 password hashes, login and logout, protected path prefixes, a login throttle
and CSRF tokens. Order matters: sessions, then CSRF, then auth. [Docs](docs/auth.md)

```pascal
Auth := TCastaliaAuth.Create(MyUserProvider);         // you implement IUserProvider
Auth.Protect('/admin');                               // everything under /admin needs a login

App.Router.Use(Sessions.Middleware);
App.Router.Use(Csrf.Middleware);                      // forms carry Csrf.HiddenField(Req)
App.Router.Use(Auth.Middleware);

case Auth.Attempt(Req, Req.Form('email'), Req.Form('password')) of
  arSuccess:   Res.Redirect(Auth.IntendedUrl(Req, '/admin'));
  arThrottled: Res.Error(429, 'Too many attempts');
else
  Res.Error(401, 'Wrong e-mail or password');
end;

Hash := HashPassword('secret');                       // 'pbkdf2-sha256$120000$salt$hash'
```

### Glass Bead templates

A Blade-style engine: `{{ }}` escapes, `{!! !!}` is raw, `@if`, `@foreach`, layouts and includes.
Templates are parsed once and can be rendered from any thread. [Docs](docs/glassbead.md)

```
@extends('layouts.main')
@section('body')
  @foreach(todos as todo)
    <li>{{ todo.title }}</li>
  @empty
    <li>Nothing to do</li>
  @endforeach
@endsection
```

```pascal
Engine := TGlassEngine.Create('views');                    // views\pages\home.html is 'pages.home'
Data := TGlassValue.Create(gkMap);
Data.SetStr('title', 'My <todos>');                        // escaped on output
Data.NewList('todos').AddMap.SetStr('title', 'Buy milk');
RespondView(Res, Engine, 'pages.home', Data, 200);
```

### Static files

Serves a folder through a wildcard route, with ETag/304 and path-traversal protection.
[Docs](docs/static.md)

```pascal
Static := TCastaliaStaticFiles.Create('public');
App.Router.Get('/api/health', App.Health);                // your routes first
Static.Mount(App.Router, '');                             // then the files
```

### Uploads

`multipart/form-data` is parsed for you; client-supplied names are untrusted, so use the safe
accessors. [Docs](docs/http.md)

```pascal
F := Req.UploadedFile('doc');
if (F = nil) or (F.Size = 0) then
  raise EHttpError.Create(422, 'Choose a file to upload');
F.SaveTo('uploads\' + IntToStr(NewId) + F.Extension);     // name it yourself, never trust the client's
```

### Database

A driver-neutral `IConnection` (Firebird 2.5 and SQLite through Zeos), a fluent query builder with
validated identifiers and parameters only, and one lazily opened connection per request.
[Docs](docs/data.md)

```pascal
AddZeosDatabase(App.Container, Config);                   // db.driver, db.database, ...

Db := Database(Req.Scope);
Rows := Table(Db, 'posts')
  .Where('published', '=', True)
  .OrderBy('created_at', 'desc')
  .Limit(10)
  .Get;                                                   // caller frees

Id := Table(Db, 'posts').Insert(['title', 'Hi', 'slug', 'hi']);
Table(Db, 'posts').Where('id', Id).Update(['title', 'Hello']);

Tx := Db.BeginTransaction;                                // rolls back if released uncommitted
Table(Db, 'posts').Where('id', Id).Delete;
Tx.Commit;
```

### Models

Active-record style: the published properties of a `TCastaliaModel` are the columns.
Relations, and eager loading to avoid one query per row. [Docs](docs/data.md)

```pascal
type
  TPost = class(TCastaliaModel)
  private
    FId: Integer; FTitle: TCString;
  published
    property Id: Integer read FId write FId;              // 0 = not saved yet
    property Title: TCString read FTitle write FTitle;
  end;                                                    // table: posts

Post := TPost.Create;
Post.Title := 'Hi';
Post.Save(Db);                                            // INSERT, sets Id
Post := TPost(FindModel(Db, TPost, 7));                   // nil when absent

Comments := AllModels(TComment, Post.HasMany(Db, TComment).OrderBy('id'));

Posts := AllModels(TPost, ModelQuery(Db, TPost));         // all posts' comments in one query
ByPost := EagerHasMany(Db, Posts, TComment);
List := ByPost.ForKey(Posts.Model(0).KeyValue);
```

### Migrations and seeders

A portable schema builder that writes the right DDL per database, a versioned history table with
batches, and repeatable seeders. [Docs](docs/data.md)

```pascal
procedure TCreatePosts.Up(ASchema: TSchema);
begin
  ASchema.CreateTable('posts').Id.Str('slug', 120).NotNull.Unique.Str('title', 200).Run;
end;

Migrator := TMigrator.Create(Db);
Migrator.Add(TCreatePosts.Create);
if RunMigrationCommand(Migrator) then Exit;               // lets `magister migrate` drive it
```

### Magister (CLI)

```
magister new Shop                     scaffold a project
magister build                        compile it (finds Delphi 7 through the registry)
magister serve [--port=9000]          build and run
magister route:list                   print the routes
magister make:controller Order -r     make:middleware, make:model, make:migration, make:seeder
magister migrate | migrate:rollback | migrate:status | db:seed
```

[Docs](docs/magister.md)

### Windows Service

The same executable runs as a console program or as a Windows Service. [Docs](docs/service.md)

```pascal
Host := TCastaliaServiceHost.Create('MyApp', 'My application', Server.Start, Server.Stop);
ExitCode := Host.Run;                  // service if the SCM started it, else console
```

```
MyApp.exe -install      (elevated prompt)      MyApp.exe -uninstall      MyApp.exe -console
```

### Testing

Requests can be built without a server, so routes, middleware and handlers are unit tested with
DUnit. The suite itself is in [`tests/`](tests/).

```pascal
Req := TCastaliaRequest.Create('GET', '/users/7');
Res := TCastaliaResponse.Create;
try
  Router.Dispatch(Req, Res);
  CheckEquals(200, Res.Status);
finally
  Res.Free;
  Req.Free;
end;
```

```
cd tests
make test
```

Use `TFakeConnection` (`CastaliaDataFake`) to test code that talks to the database without one.

## Examples

| Example | Shows |
|---------|-------|
| [`examples/hello`](examples/hello/README.md) | console program and Windows Service in one exe, uploads, gzip |
| [`examples/users-api`](examples/users-api/README.md) | REST resource controller, CORS and API-key middleware |
| [`examples/todo-app`](examples/todo-app/README.md) | login, CSRF, sessions, Glass Bead pages, JSON file storage |
| [`examples/blog`](examples/blog/README.md) | the data layer: models, relations, migrations, seeders, admin area |

## Documentation

[`docs/`](docs/README.md) has one page per component. [`ROADMAP.md`](ROADMAP.md) is the design
source of truth and tracks what is done. [`CLAUDE.md`](CLAUDE.md) holds build instructions, unit
by unit architecture notes and the Delphi 7 constraints, which are worth reading before you
contribute.

## Versioning

Castalia follows [Semantic Versioning](https://semver.org/): `MAJOR.MINOR.PATCH`, recorded in
`src/CastaliaVersion.pas` (`magister --version` prints it) and in [`CHANGELOG.md`](CHANGELOG.md).
Releases are git tags named `vMAJOR.MINOR.PATCH`.

- **Before 1.0** the API is not stable. A MINOR release may contain breaking changes, and the
  changelog lists them under "Changed" or "Removed". A PATCH release only fixes bugs.
- **From 1.0** a breaking change to the public API (published unit interfaces, config keys,
  Magister commands and generated code, the `Name=Value` header and `TCString` conventions)
  needs a MAJOR release, new features a MINOR release, fixes a PATCH release.
- Not part of the public API: anything in a unit's `implementation` section, test units,
  and the `examples/`.

## Project layout

```
src/        the framework units (Castalia*.pas, Castalia.inc)
magister/   the command line tool (RTL only, no Indy)
examples/   hello, users-api, todo-app, blog
tests/      DUnit suite (make test)
docs/       one page per component
```

Ground rules: core code stays in the Delphi 7 subset, every unit starts with
`{$I Castalia.inc}`, public APIs use `TCString` (UTF-8 inside), and Indy stays behind
`CastaliaHttp`/`CastaliaApp`. Indy serves one thread per connection, so no global mutable state.
