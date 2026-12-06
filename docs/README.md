# Castalia documentation

Castalia is a Laravel-inspired web framework for Delphi 7 (only). The design
source of truth is [`ROADMAP.md`](../ROADMAP.md); these pages document what is
actually built.

| Page | Unit | What it covers |
|------|------|----------------|
| [HTTP layer](http.md) | `CastaliaHttp`, `CastaliaApp`, `CastaliaMultipart`, `CastaliaGzip`, `CastaliaViews` | request/response types, `EHttpError`, the Indy-backed app, error pages, uploads (multipart), gzip, body limits and timeouts, built-in middleware |
| [Router and middleware](router.md) | `CastaliaRouter` | verbs, `:param` paths, groups, the middleware pipeline (`Proceed` procedures and `IMiddleware` with `Next`), freezing the route table |
| [Hosting as a Windows Service](service.md) | `CastaliaService` | one exe as console program or Windows Service: `-install`, `-uninstall`, `-console` |
| [Deployment](deployment.md) | *(guide)* | Windows Service plus a reverse proxy, what to configure, nginx and Caddy examples, checklist; Linux is not supported |
| [Packaging and deploying an app](packaging.md) | *(guide)* | what an app needs at run time (exe, config, views, static files, DLLs), release build, staging a clean package, checking it, installing and updating on a server |
| [Continuous integration](ci.md) | `scripts\ci.ps1` | clean Delphi 7 build and test run, the GitHub workflow, registering a self-hosted runner |
| [Cookies and sessions](sessions.md) | `CastaliaCookies`, `CastaliaSession`, `CastaliaCrypto` | signed cookies, memory/file session stores, flash messages, session middleware |
| [Authentication and CSRF](auth.md) | `CastaliaPassword`, `CastaliaCsrf`, `CastaliaAuth` | PBKDF2 password hashes, login/logout, protected paths, login throttle, CSRF tokens |
| [Glass Bead templates](glassbead.md) | `CastaliaGlassBead` | `{{ }}` output, `@if`/`@foreach`, layouts (`@extends`/`@section`/`@yield`), `@include`, view engine, filters, auto-escaping, errors with line numbers |
| [Validation](validation.md) | `CastaliaValidation` | rule strings (`required|email|max:100`), error messages, `Validate` in controllers |
| [Controllers](controllers.md) | `CastaliaController`, `CastaliaBinder` | published-method actions, route parameter binding, allowlisted body binding |
| [Magister CLI](magister.md) | `magister\`, `CastaliaRouteList` | `new`/`build`/`serve`, `route:list`, `make:*`, how apps expose their route table |
| [Static files](static.md) | `CastaliaStatic` | serving a folder: MIME types, ETag/304, path-traversal protection |
| [JSON](json.md) | `CastaliaJson` | `JsonStr`, `JsonParseFlat`, UTF-8 handling over json4delphi |
| [Dates and times](dates.md) | `CastaliaDates` | UTC now, Unix seconds, HTTP dates and ISO 8601 formatting and parsing |
| [Strings](strings.md) | `CastaliaStrings` | `TCString`, the UTF-8 convention, edge converters |
| [Configuration](configuration.md) | `CastaliaConfig` | INI files with environment overrides |
| [Cache, events, scheduler](services.md) | `CastaliaCache`, `CastaliaEvents`, `CastaliaScheduler` | memory cache with TTL and `Remember`, event dispatcher with listeners and `*`, in-process scheduler (every/hourly/daily) |
| [Job queue](queue.md) | `CastaliaQueue`, `CastaliaQueueDb` | background jobs with retries and backoff, memory or database store, worker thread |
| [Mail](mail.md) | `CastaliaMail`, `CastaliaMailSmtp` | messages, SMTP and memory mailers, queued mail |
| [Logging](logging.md) | `CastaliaLog`, `TCastaliaApp` | levels, console/file/JSON sinks, request id, access log, graceful stop |
| [HTTPS](tls.md) | `TCastaliaApp.EnableTls` | TLS through OpenSSL 1.0.x, HSTS, config keys, limits |
| [Load tests](loadtest.md) | `tests/load`, `make test-leaks`, `make load` | throughput and latency tool, FastMM leak checks, measured numbers |
| [Security](security.md) | `TCastaliaApp.SecurityHeaders` | default headers, what was reviewed, what is left to you |
| [Metrics](metrics.md) | `CastaliaMetrics`, `muses/metrics` | counters, gauges, histograms, Prometheus text, /metrics muse |
| [Muses](muses.md) | `CastaliaMuse`, `magister muse:*` | compile-time plugins: IMuse, registry, install/remove/list, the Mailer muse |
| [Service container](container.md) | `CastaliaContainer` | GUID-keyed dependency injection, lifetimes, scopes, providers |

## Examples

| Example | Shows |
|---------|-------|
| [`examples/hello`](../examples/hello/README.md) | hello world as a console program **and** a Windows Service, an upload form, gzip |
| [`examples/users-api`](../examples/users-api/README.md) | REST resource controller, middleware (CORS, API key), in-memory data |
| [`examples/todo-app`](../examples/todo-app/README.md) | a todo list stored in a JSON file, with login, CSRF and Glass Bead pages (layout, include): config, container, router, sessions, JSON |

## Ground rules

- Code stays in the Delphi 7 subset: no generics, anonymous methods,
  attributes, class helpers or `for..in`. Every unit starts with
  `{$I Castalia.inc}`, which refuses any other compiler.
- Indy serves one thread per connection. Avoid global mutable state; each page
  states its thread-safety contract.
- Use `TCString` (not `string`) in public APIs. See [Strings](strings.md).

## Building and testing

    cd tests
    make test          # DUnit suite; exit code is non-zero on failure

Add new test units to `tests/CastaliaTests.dpr` (`uses`) and to the dependency
line in `tests/Makefile`. The example API is built from
`examples/users-api` with `dcc32 CastaliaUsersApi.dpr` or `make`.

## Status

Castalia supports Delphi 7 only; there is no code for newer compilers.
