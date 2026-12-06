# Castalia Roadmap

> Progress: tick `- [x]` when an item is done (verified, not just written). A phase is complete when its **Exit** box is ticked.

## Foundational decisions (settle before writing code)

- [x] **1. The Delphi 7 floor defines the whole design.** Delphi 7 has no generics, anonymous methods, attributes, class helpers, `for..in`, or Unicode strings. Those only arrive in D2005 through D2010. So the core must be written in the D7 subset:

- Handlers are `procedure of object` or plain procedures, not closures.
- Controllers are discovered through `published` methods and `TObject.MethodAddress`, which works in D7.
- The DI container is interface-based (GUIDs) with factory function pointers.
- Collections are typed wrapper classes over `TObjectList`/`TStringList`.
- Modern conveniences (anonymous route handlers, generic repositories) go in an opt-in layer behind `{$IFDEF CASTALIA_MODERN}`, which you enable using `CompilerVersion`.

- [ ] **2. Strings.** Define one alias (`TCString`) and fix a convention: UTF-8 internally, `AnsiString` on D7 and `UnicodeString` on 2009+. Convert at the edges (Indy, DB, templates). Deciding this late is very expensive.

- [x] **3. Indy version.** D7 ships Indy 9, which is too limited. Require **Indy 10** (located at `%COMPONENTES%\Indy10`) as the minimum (installable on D7) and build on `TIdHTTPServer`/`TIdContext`. Wrap Indy completely behind Castalia's own `IRequest`/`IResponse` so you can swap the server layer later. For TLS, plan on `IdSSLOpenSSL`, and look at TaurusTLS for newer OpenSSL support.

- [ ] **4. Concurrency model.** Indy is thread-per-connection. That means no global mutable state, a request-scoped container, and thread-safe singletons. Recommend running behind nginx or Caddy for TLS and static files.

- [ ] **5. Test infrastructure.** DUnit (works on D7) plus CI that compiles with `dcc32` on at least D7, D2007, D2010, and one modern version.

---

## Phase 0: Foundations
- [ ] Repo layout: `src/core`, `src/http`, `src/glassbead`, `src/magister`, `src/muses`, `tests`, `skeleton`
- [x] Compatibility include file (`castalia.inc`) with version defines
- [ ] Core utilities: string helpers, UTF-8, dates, logging interface
- [x] JSON via json4delphi (`%COMPONENTES%\ACBr\Fontes\Terceiros\json4delphi\src`; wrap it, don't write our own parser): `CastaliaJson` wrapper
- [ ] Config loader (`.ini`/JSON plus environment overrides)
- [ ] Service container and service provider interface
- [ ] **Exit:** the whole core compiles on D7 and a modern Delphi, with unit tests passing

## Phase 1: HTTP kernel
- [x] `IRequest`/`IResponse` over Indy: headers, query, form, multipart, JSON body, cookies, uploads (as `TCastaliaRequest`/`TCastaliaResponse`: `Input`, `UploadedFile`, `RawBody`; `docs/http.md`)
- [x] Response helpers: `Json`, `Redirect`, `View` (`RespondView`), `Download`, `Html`, `Text`, status codes
- [x] Static file serving, gzip (responses; static files left to nginx/Caddy), keep-alive tuning (`KeepAlive`, `ReadTimeoutMs`, `MaxConnections`, `MaxBodyBytes`)
- [x] Exception handler producing proper 404/500 pages (HTML for browsers, JSON for APIs, `OnRenderError`, `ErrorViews`, `Debug`)
- [x] **Exit:** a "Hello World" server runs as a console app and as a Windows Service (`examples/hello`, `docs/service.md`; verified with install, start, stop, uninstall)

## Phase 2: Routing, middleware, controllers
- [x] Router: verbs, parameters (`/users/:id`), constraints, named routes, groups, prefixes
- [x] Middleware pipeline (`IMiddleware.Handle(Req, Res, Next)` next to the `Proceed` procedures; `Router.UseMiddleware`)
- [x] Controllers with published actions and automatic parameter binding (Delphi 7 form: published `procedure Name;` actions, route parameters bound into published properties, body fields via allowlisted `Bind`; see `docs/controllers.md`)
- [x] Route caching so the table isn't rebuilt on every start (routes are registered in code, so: `Router.Freeze`, a first-segment lookup index that also locks the table; called by `App.Start`)
- [x] **Exit:** a small REST API works end-to-end with auth middleware (`examples/users-api`, `tests/TestUsersApi.pas`)

## Phase 3: Glass Bead (templating)
- [x] **Lexer, parser, AST, then an interpreter**, with no runtime Pascal compilation (`CastaliaGlassBead`, `docs/glassbead.md`)
- [x] Blade-like syntax: `{{ escaped }}`, `{!! raw !!}`, `@if/@else`, `@foreach`, `@extends/@section/@yield`, `@include`, comments
- [x] Value model based on `Variant` (available in D7) plus object/property access through published RTTI
- [x] Auto-escaping by default, with filters (`upper`, `lower`, `trim`, `length`, `default`; more such as `date` can be added)
- [ ] Compiled-template cache on disk, invalidated by file time (in-memory parsed-view cache keyed on file time is done: `TGlassEngine`)
- [ ] Custom directives registered by plugins
- [x] Error messages with template file and line number
- [ ] **Exit:** layouts, partials, and loops render correctly, with a benchmark baseline
- *Later option:* have Magister compile templates to `.pas` units for maximum speed

## Phase 4: Magister (CLI)
- [x] Console tool that works without a particular IDE version installed (RTL only, `magister/`)
- [x] `magister new <app>` scaffolds `.dpr`, `<app>.ini`, `magister.ini`, `.gitignore` (no `.dof/.cfg`/`.dproj` yet: the compiler gets its search paths from `magister build`, an IDE needs them set by hand)
- [x] `magister serve` (build and run), `magister build --delphi=7|2007|…` (done: registry lookup of 2005..12 and `dcc32`, XE2+ unit scopes; verified on Delphi 7 only, no `msbuild`, modern compilers stop in the framework itself; `docs/magister.md`)
- [ ] Generators: `make:controller`, `make:middleware`, `make:model` and `make:migration` (done, `docs/magister.md`), `make:muse`
- [ ] `route:list` (done: the app prints its table via `RunRouteListCommand`, Magister runs it), `migrate`, `migrate:rollback` and `migrate:status` (done: Magister runs the app with `-castalia-migrate*`, the app calls `RunMigrationCommand`), `glassbead:compile`
- [x] **Exit:** a new project goes from zero to running with three commands (`magister new Shop`, `cd Shop`, `magister serve`, on Delphi 7)

## Phase 5: Data layer
- [x] An abstract `IConnection` driver interface so Castalia isn't tied to one component set (done: `CastaliaData`; the Zeos 7.2.4 adapter `CastaliaDataZeos` covers Firebird 2.5 and SQLite, IBX/ADO adapters are still open; per-request connections through `CastaliaDatabase`; `docs/data.md`)
- [x] Query builder (fluent, no generics): `Table(Db, 'users').Where('age','>',18).Get` (done: `CastaliaQuery`, refcounted `IQuery`, validated identifiers, Firebird 2.5 and SQLite grammars)
- [x] Active-record-style models via published properties (`CastaliaModel`, with `BelongsTo`/`HasMany`/`HasOne`; `EagerHasMany`/`EagerBelongsTo` load relations for a list in one query; many-to-many and dirty tracking are not built)
- [x] Migrations with a versioned history table, plus seeders (`CastaliaSchema` portable DDL, `CastaliaMigrate` with batches and per-migration transactions, `CastaliaSeed`; tested on Firebird 2.5 and SQLite)
- [x] Transactions, parameterized queries only (SQL injection safety by default) (done: `BeginTransaction` rolls back when released uncommitted; values are always bound parameters, nested transactions and savepoints are not supported yet)
- [x] **Exit:** CRUD plus migrations on Firebird and one other database (CRUD, migrations, models and seeders are done and tested on both, see `examples/blog`)

## Phase 6: Application services
- [x] Sessions (memory/file stores done, DB store arrives with the data layer), cookies with signing; see `docs/sessions.md`
- [x] Validation (rule strings like `required|email|min:3`, error bags; see `docs/validation.md`)
- [x] Authentication and CSRF protection (password hashing, login/logout, path guard, login throttle, CSRF tokens; see `docs/auth.md`)
- [ ] Cache interface, events/listeners, mail (`TIdSMTP`), scheduler, simple job queue
- [x] **Exit:** a login-protected CRUD app with forms works without extra libraries (`examples/todo-app`)

## Phase 7: Muses (plugins)
Two tiers, shipped in this order:
- [ ] **Compile-time muses (primary):** a muse is a unit implementing `IMuse` (register services, routes, directives, commands). Each muse has a manifest, `magister muse:install` regenerates a registry unit, and everything links statically. This is the most reliable approach across Delphi versions.
- [ ] **Runtime muses (optional, later):** DLLs with a pure-interface ABI (not BPLs, which are tied to an exact compiler version) for hot-pluggable extensions.

First-party muses make good dogfooding: Auth, Mailer, Admin scaffolding, OpenAPI generator.

## Phase 8: Production hardening
- [ ] TLS, request limits, timeouts, graceful shutdown
- [ ] Structured logging, health endpoint, metrics hooks
- [ ] Windows Service and Linux (FPC/Delphi Linux) deployment notes
- [ ] Load tests and profiling, memory-leak checks (FastMM in full-debug mode)
- [ ] Security review: headers, path traversal in static files, upload handling

## Phase 9: Docs and 1.0
- [x] `README.md` with an overview and a minimal example per feature
- [ ] Documentation site (rendered with Glass Bead itself), a "Getting Started" tutorial, and a skeleton repo
- [ ] Semantic versioning, changelog, and a published compatibility matrix per Delphi version

---

## Main risks
- **Scope creep:** Phases 0–4 are the real MVP, because with routing, templates, and the CLI it is already usable. Don't start the ORM before that.
- **Compiler-specific bugs:** D7 and modern compilers differ in subtle ways, so multi-compiler CI from day one is non-negotiable.
- **Indy quirks:** keep it isolated behind your own interfaces.
- **ORM ambition:** without generics or attributes, keep it small and explicit.

## Suggested MVP milestone
A "blog" demo app: routes, controller, Glass Bead layout, Firebird query builder, built and served via Magister, compiled on D7 and a modern Delphi.

**Status:** `examples/blog` is a working skeleton (public list and posts, signed-in admin to create, edit and delete, SQLite or Firebird 2.5, tested). Its schema is now a migration (`magister migrate`). Still missing for the milestone: building and serving it through Magister (`serve`/`build`), a compile on a modern Delphi (no CI yet), and comments or tags if you want them.

If you'd like, I can turn this into a more detailed document (a Word or Markdown file) or expand any phase, for example the Glass Bead grammar or the `IMuse` interface design.