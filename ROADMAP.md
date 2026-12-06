# Castalia Roadmap

> Progress: tick `- [x]` when an item is done (verified, not just written). A phase is complete when its **Exit** box is ticked.

## Foundational decisions (settle before writing code)

- [x] **1. Castalia targets Delphi 7 only (decided 2026-12-04).** Earlier plans also covered Delphi 2007 through current releases; that was dropped, so there is no `CASTALIA_MODERN` layer and no multi-compiler CI. Delphi 7 has no generics, anonymous methods, attributes, class helpers, `for..in`, or Unicode strings, so the code is written in that subset and `Castalia.inc` refuses any other compiler:

- Handlers are `procedure of object` or plain procedures, not closures.
- Controllers are discovered through `published` methods and `TObject.MethodAddress`, which works in D7.
- The DI container is interface-based (GUIDs) with factory function pointers.
- Collections are typed wrapper classes over `TObjectList`/`TStringList`.
- Nothing newer is used or planned: no closures, no generic repositories.

- [x] **2. Strings.** One alias (`TCString`, an `AnsiString` holding UTF-8 internally); convert at the edges (Indy, DB, files, templates). Done: `CastaliaStrings`.

- [x] **3. Indy version.** D7 ships Indy 9, which is too limited. Require **Indy 10** (located at `%COMPONENTES%\Indy10`) as the minimum (installable on D7) and build on `TIdHTTPServer`/`TIdContext`. Wrap Indy completely behind Castalia's own `IRequest`/`IResponse` so you can swap the server layer later. For TLS, plan on `IdSSLOpenSSL`, and look at TaurusTLS for newer OpenSSL support.

- [ ] **4. Concurrency model.** Indy is thread-per-connection. That means no global mutable state, a request-scoped container, and thread-safe singletons. Recommend running behind nginx or Caddy for TLS and static files.

- [x] **5. Test infrastructure.** DUnit (works on D7) is in place (`make test`). CI: `scripts/ci.ps1` does a clean Delphi 7 build and runs the suite, and `.github/workflows/ci.yml` runs it on a self-hosted Windows runner (the script is verified; the runner still has to be registered, see `docs/ci.md`).

---

## Phase 0: Foundations
- [x] Repo layout: kept flat instead of the planned `src/core`, `src/http`, `src/glassbead` split: `src/` (about 50 units, each named for its component), `magister/`, `muses/`, `examples/`, `tests/`, `docs/`. Subfolders would change every unit path in the `.dpr` files, Makefiles, the `castalia=` setting in generated projects and the docs, for no gain with a flat, prefixed unit naming. `skeleton` is `magister new`
- [x] Compatibility include file (`castalia.inc`) with version defines
- [x] Core utilities: string helpers and UTF-8 (`CastaliaStrings`), dates (`CastaliaDates`: UTC now, Unix time, HTTP dates, ISO 8601; `docs/dates.md`), logging (`CastaliaLog`)
- [x] JSON via json4delphi (`%COMPONENTES%\ACBr\Fontes\Terceiros\json4delphi\src`; wrap it, don't write our own parser): `CastaliaJson` wrapper
- [x] Config loader (`CastaliaConfig`: `.ini` plus `CASTALIA_*` environment overrides; JSON config was dropped, one format is enough)
- [x] Service container and service provider interface (`CastaliaContainer`; the provider role is `IMuse.Register` in `CastaliaMuse`)
- [x] **Exit:** the whole core compiles on D7 with unit tests passing (`scripts/ci.ps1`: clean build, 985 tests)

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
- [x] `magister serve` (build and run) and `magister build` (done: finds Delphi 7's `dcc32` in the registry, `--dcc` names another; `docs/magister.md`)
- [x] Generators: `make:controller`, `make:middleware`, `make:model`, `make:migration`, `make:seeder` and `make:muse` (`docs/magister.md`, `docs/muses.md`)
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
- [x] Cache interface, events/listeners and scheduler (done: `CastaliaCache` memory cache with TTL, `CastaliaEvents`, `CastaliaScheduler` with every/hourly/daily tasks, no cron strings; `docs/services.md`), mail (done: `CastaliaMail`, `CastaliaMailSmtp` over `TIdSMTP`, STARTTLS and implicit TLS with certificate checks through OpenSSL 1.0.x; `docs/mail.md`), simple job queue (done: `CastaliaQueue` memory store and worker with retries, `CastaliaQueueDb` table store; `docs/queue.md`)
- [x] **Exit:** a login-protected CRUD app with forms works without extra libraries (`examples/todo-app`)

## Phase 7: Muses (plugins)
Two tiers, shipped in this order:
- [x] **Compile-time muses (primary; done except directives and commands, which come when a muse needs them; `CastaliaMuse`, `magister muse:*`, first muse `muses/mailer`, `docs/muses.md`):** a muse is a unit implementing `IMuse` (register services, routes, directives, commands). Each muse has a manifest, `magister muse:install` regenerates a registry unit, and everything links statically. This is the most reliable approach across Delphi versions.
- [ ] **Runtime muses (optional, later):** DLLs with a pure-interface ABI (not BPLs, which are tied to an exact compiler version) for hot-pluggable extensions.

First-party muses make good dogfooding: Auth, Mailer, Admin scaffolding, OpenAPI generator.

## Phase 8: Production hardening
- [x] TLS, request limits, timeouts, graceful shutdown (`EnableTls` over OpenSSL 1.0.x with HSTS, `MaxBodyBytes`, `ReadTimeoutMs`, `MaxConnections`, draining `Stop`; `docs/tls.md`. TLS 1.3 and SNI need a proxy)
- [x] Structured logging, health endpoint, metrics hooks (`CastaliaLog` levels and console/file/JSON sinks, request id and access log, `Health` 503 while draining, `CastaliaMetrics` plus the `muses/metrics` muse; `docs/logging.md`, `docs/metrics.md`). Graceful shutdown (`Stop` drains running requests) is done too; TLS, request limits and timeouts are partly there (`MaxBodyBytes`, `ReadTimeoutMs`), server TLS is not.
- [x] Windows Service and Linux (FPC/Delphi Linux) deployment notes (`docs/deployment.md`: Windows Service behind nginx or Caddy; Linux is not a target, since Delphi 7 has none and the framework uses Win32 directly)
- [x] Load tests and profiling, memory-leak checks (FastMM in full-debug mode) (`make load`, `make test-leaks`, `make load-leaks`; the suite and the server under load leak nothing but three Indy globals, and FastMM4 nearly doubles throughput over Delphi 7's memory manager; `docs/loadtest.md`)
- [x] Security review: headers, path traversal in static files, upload handling (default security headers, Secure session cookie on TLS, CRLF checks tested; written up with the gaps left to the app in `docs/security.md`)

## Phase 9: Docs and 1.0
- [x] `README.md` with an overview and a minimal example per feature
- [x] Documentation site, "Getting Started" tutorial and skeleton repo: dropped as a separate site. The docs stay as Markdown in `docs/`, which GitHub already renders well; `magister new` is the skeleton
- [x] Semantic versioning, changelog, and a published compatibility matrix per Delphi version (`src/CastaliaVersion.pas`, `magister --version`, `CHANGELOG.md`, README "Compatibility" and "Versioning"; Delphi 7 is the only row)

---

## Main risks
- **Scope creep:** Phases 0–4 are the real MVP, because with routing, templates, and the CLI it is already usable. Don't start the ORM before that.
- **A single old compiler:** Delphi 7 is out of support and has quirks (RTTI order, interface lifetimes, no `CharInSet`); keep the quirks written down in `CLAUDE.md` and keep CI on that one compiler.
- **Indy quirks:** keep it isolated behind your own interfaces.
- **ORM ambition:** without generics or attributes, keep it small and explicit.

## Suggested MVP milestone
A "blog" demo app: routes, controller, Glass Bead layout, Firebird query builder, built and served via Magister, compiled on D7.

**Status:** `examples/blog` is a working skeleton (public list and posts, signed-in admin to create, edit and delete, SQLite or Firebird 2.5, tested). Its schema is now a migration (`magister migrate`). Still missing for the milestone: building and serving it through Magister (`serve`/`build` work on a `magister new` project; the blog has its own Makefile and no `magister.ini`), and tags if you want them.

If you'd like, I can turn this into a more detailed document (a Word or Markdown file) or expand any phase, for example the Glass Bead grammar or the `IMuse` interface design.