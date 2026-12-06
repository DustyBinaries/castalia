# Changelog

All notable changes to Castalia are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project follows
[Semantic Versioning](https://semver.org/) (see "Versioning" in the [README](README.md)).
The version number lives in `src/CastaliaVersion.pas`.

## [Unreleased]

### Added

- `CastaliaDates`: `UtcNow`, `UnixNow`, Unix conversions, `HttpDate`/`TryParseHttpDate`,
  `FormatIso8601Utc`/`TryParseIso8601`; `docs/dates.md`.
- `docs/packaging.md`: packaging an app with its views, static files and DLLs, and installing and
  updating it.
- CI: `scripts/ci.ps1` (clean build with Delphi 7, DUnit suite, optional extended checks) and a
  GitHub Actions workflow for a self-hosted runner; `docs/ci.md`.
- `docs/deployment.md`: running as a Windows Service behind nginx or Caddy, settings to review,
  checklist. States that Linux is not supported.

### Changed

- **Breaking:** `UtcNow` moved from `CastaliaLog`, `QueueUnixNow` (now `UnixNow`) from
  `CastaliaQueue` and `HttpDate` from `CastaliaStatic` into `CastaliaDates`; add it to `uses`.
- Static files compare `If-Modified-Since` as a date (304 when the file is no newer) instead of
  by exact text, and ignore a value that is not a valid HTTP date.

## [0.1.0] - 2026-12-06

First tagged release: phases 0 to 8 of the [roadmap](ROADMAP.md). Delphi 7 on Windows only.
The API is not stable yet (see "Versioning").

### Added

- **HTTP kernel:** `TCastaliaApp` over Indy 10, framework-owned request/response types,
  body size limit, read timeout, keep-alive and connection limits, opt-in gzip, uploads
  (multipart), static files, error pages, Windows Service host.
- **Router and controllers:** verbs, groups, middleware pipeline (procedures and `IMiddleware`),
  route constraints, named routes and URL generation, frozen route table, controllers with
  published actions, parameter binding and `Resource`.
- **Core services:** UTF-8 string convention, INI config with `CASTALIA_*` environment
  overrides, GUID-keyed service container with per-request scopes, json4delphi based JSON.
- **Application services:** cookies and sessions (memory and file stores), password hashing
  (PBKDF2-HMAC-SHA256), CSRF protection, authentication with login throttle, validation rules,
  memory cache, event dispatcher, scheduler, job queue (memory and database stores) and mail
  (SMTP with STARTTLS and implicit TLS).
- **Glass Bead:** template engine with escaping, `@if`/`@foreach`, filters, layouts, sections
  and includes, with a parsed-view cache.
- **Data layer:** `IConnection`, Zeos adapter (SQLite, Firebird 2.5), query builder, models with
  relations and eager loading, portable schema builder, migrations and seeders.
- **Magister CLI:** `new`, `build`, `serve`, `route:list`, `make:*` generators, `migrate*`,
  `db:seed`, `muse:*`, `--version`.
- **Muses:** compile-time plugins with a generated registry; first muses are Mailer and Metrics.
- **Production hardening:** HTTPS through OpenSSL 1.0.x with HSTS, security headers, structured
  logging, request ids, metrics (Prometheus text), health endpoint, graceful shutdown, load test
  tool and FastMM leak checks.
- **Examples:** `hello`, `users-api`, `todo-app`, `blog`.

### Known gaps

- No on-disk template cache, custom directives from muses, or runtime (DLL) muses. CI needs a
  self-hosted runner (Delphi 7 cannot run on GitHub's hosted ones).
- TLS 1.3 and SNI need a reverse proxy.
- Linux is not supported (see `docs/deployment.md`).

[Unreleased]: https://github.com/DustyBinaries/castalia/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/DustyBinaries/castalia/releases/tag/v0.1.0
