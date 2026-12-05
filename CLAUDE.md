# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

Castalia is a Laravel-inspired web framework for **Delphi 7 and up** (Pascal). `ROADMAP.md` is the design source of truth (phases 0–9, planned components: Glass Bead templating, Magister CLI, Muses plugins, data layer). Only a first slice exists so far: HTTP kernel, router/middleware, JSON helpers, and one example app. Planned-but-unbuilt directories (`skeleton`, `glassbead`, `magister`, `muses`) do not exist yet.

## Build / run

No linter or CI exists yet. Compile with Delphi's command-line compiler from the example directory (requires **Indy 10** from `%COMPONENTES%\Indy10`, a recent revision so PUT/PATCH/DELETE bodies are read; add it to the compiler's unit search path):

    cd examples/castalia-users-api
    dcc32 CastaliaUsersApi.dpr

The example serves on port 8080; the API key comes from env `CASTALIA_API_KEY` (default `dev-key`). The `.dpr` pulls framework units via relative paths (`..\..\src\*.pas`). `make` in the example directory uses the Borland make that ships with Delphi (needs `%COMPONENTES%`).

### Tests

DUnit suite in `tests/` (DUnit at `C:\dev\lib\dunit\src`; override with `make -DDUNIT=...`). Run from `tests/`:

    make test

Test units are `tests/Test*.pas`; register new ones in `tests/CastaliaTests.dpr` (`uses`) and the `tests/Makefile` dependency line. The runner exits non-zero on failure. `TCastaliaRequest` has an Indy-free constructor, `Create(Method, Path, Body, Headers, Query)` (headers/query as `Name=Value` lines joined by `|`), so router dispatch, middleware and handlers can be tested without a server. HTTP wiring in `TCastaliaApp` still needs a live Indy server (test it with curl against the example). Multi-compiler CI (D7, D2007, D2010, modern) is still planned, not present.

## Architecture

- `src/Castalia.inc` — included by every unit (`{$I Castalia.inc}`). Sets `{$H+}`, defines `CASTALIA_D7` (VER150) and `CASTALIA_MODERN` (CompilerVersion >= 20). Modern-only features (closures, generics) must be gated behind `CASTALIA_MODERN`.
- `CastaliaStrings` — `TCString` (AnsiString holding UTF-8 on D7, UnicodeString on 2009+) plus edge converters `CStrToUtf8`/`Utf8ToCStr` (and `AnsiToCStr`/`CStrToAnsi` for system-codepage components). Use `TCString` in all public APIs; convert only at the edges (Indy body read/write, DB, files). The modern branch is not compiled/tested yet (only D7 is installed).
- `CastaliaContainer` — GUID-keyed service container (singleton/scoped/transient; factories are `function(AResolver: TCastaliaResolver): IInterface of object`). `TCastaliaApp.Container` is per app; `TCastaliaApp.Handle` creates one `TCastaliaScope` per request and exposes it as `Req.Scope`. Register services before `Start`. See `docs/container.md`.
- `CastaliaCrypto` (own SHA-256/HMAC-SHA256 verified against NIST/RFC 4231 vectors, `SecureEquals`, `RandomBytes` via RtlGenRandom, raises rather than fall back to Random; all `AnsiString`), `CastaliaCookies` (`Set-Cookie` building with percent-encoded values, validated names/paths/domains = no header injection, SameSite/`__Host-` rules, `Cookie` parsing first-wins, name-bound HMAC signed values) and `CastaliaSession` (`TSessionManager` middleware + `Finish` finisher, lazy `TCastaliaSession` owned by the request as `Req.Session`/`SessionOf(Req)`, `TMemorySessionStore`/`TFileSessionStore` behind `ISessionStore`, flash, `Regenerate`/`Invalidate`, ids never adopted from the client). `TCastaliaApp.AddFinisher` runs after the handler (reverse order, also after errors). Response headers are `Name=Value` lines that may repeat (`AddHeader`); `SetHeader` replaces and refuses CR/LF. Hold session stores in an `ISessionStore` variable (refcounted). See `docs/sessions.md`.
- `CastaliaValidation` — `TCastaliaValidator` (`Rule(field, 'required|max:200')`, `Message`, `Validate(Source)`, `Errors` as `Field=message`) and `ValidateFields(Source, 'a=rule|rule;b=rule', Errors)`; the controller's `Validate(...)` writes the 422. Blank optional fields skip all rules but `required`; first failure per field; min/max/between compare numbers when the field has `integer`/`numeric`, else characters (not bytes). Bad rule strings raise `EValidationError` at definition. No regex rule (D7). See `docs/validation.md`.
- `CastaliaController` / `CastaliaBinder` — controllers whose **published `procedure Name;` methods are actions** (D7 stores no parameter RTTI, so no other signature is allowed; never name an action `Destroy`, use `Delete`). `Router.Get(path, TMyController, 'Action')` and `Router.Resource(path, TMyController)` (Index/Show/Store/Update/Delete) validate action names at registration. A new controller is created per request (fields are request state); route params bind into same-named published properties (400 on bad value); body fields bind only through `Bind(Dto, 'allowed,names')` (422 on bad value). See `docs/controllers.md`.
- `CastaliaStatic` — `TCastaliaStaticFiles` serves a folder through a `*path` wildcard route (`Static.Mount(Router, '')` after the API routes). Rejects `..`, hidden files, `\ : * ?` etc., trailing dot/space and DOS device names, then re-checks the canonical path is under the root; answers If-None-Match/If-Modified-Since with 304. Windows-only for now. Uses `TCastaliaResponse.SendFile` (streams from disk). Router: a last segment `*name` captures the rest of the path; `HEAD` falls back to `GET` routes. File names must go through `CStrToFileName`. See `docs/static.md`.
- `CastaliaConfig` — INI loader with `CASTALIA_*` environment overrides. See `docs/configuration.md`.
- `CastaliaApp` — `TCastaliaApp` wraps `TIdHTTPServer`; `OnCommandGet` and `OnCommandOther` (PUT/DELETE/PATCH/OPTIONS) both route to `HandleCommand`, which adapts Indy objects into `TCastaliaRequest`/`TCastaliaResponse` and dispatches to the router. Ships built-in `CorsMiddleware`, `LogMiddleware`, and `Health` handler.
- `CastaliaHttp` — framework's own request/response types; Indy is meant to stay isolated behind these so the server layer can be swapped.
- `CastaliaRouteConstraints` — `TRouteConstraint` named checks (`int`, `int:1..100`, `alpha`, `alnum`, `slug`, `uuid`, `hex`, `in:a,b`, `len:3..20`), ASCII-only; invalid specs raise `ERouteError` at registration. `CastaliaStrings` also has `UrlEncode` and `VarRecToCStr`. See `docs/router.md`.
- `CastaliaRouter` — verbs (registration methods return `TRoute`: `.Where(param, spec)`, `.Named(name)`; inline `:id(int)`), `Router.UrlFor(name, [pairs])`, `Resource(path, Class, NamePrefix, IdConstraint)`, `:param` path segments, groups/prefixes, and a middleware pipeline. Middleware order is registration order; a middleware stops the pipeline by setting `Proceed := False` after writing a response (e.g. CORS must precede auth so preflight skips the key check).
- `CastaliaJson` — thin layer over json4delphi (`Jsons` unit from `%COMPONENTES%\ACBr\Fontes\Terceiros\json4delphi\src`; also put the folder holding `ACBr.inc`, e.g. `%COMPONENTES%\ACBr\Fontes\ACBrComum`, on the include path). Exposes `JsonStr` (UTF-8 to escaped literal) and `JsonParseFlat` (flat object to `Name=Value`; rejects nested values). **Rule:** all JSON reading/writing must go through json4delphi. It escapes and decodes per `Char` (non-ASCII becomes `\u00XX`, and `\uXXXX` decodes via `Chr`), which mangles UTF-8 bytes, so `CastaliaJson` converts UTF-8 and `\uXXXX` itself at the edges; keep that when extending it.
- `examples/castalia-todo-app` — todo list persisted to a JSON file (`TodoStore`, `TodoController` as a `TCastaliaController`, page in `public/`); uses config, the container (`ITodoStore` singleton resolved via `Req.Scope`), router, `JsonParseFlatArray`, and `CastaliaStatic` for its page (`public/index.html`). Run it from its own directory (`todo.ini`/`todos.json` are relative to the cwd). Its tests are `tests/TestTodoApp.pas`.
- `examples/castalia-users-api` — reference usage: controllers are plain classes with a `RegisterRoutes(Router)` method; `ApiKeyGuard` is a middleware.

## Constraints to respect (Delphi 7 subset)

- No generics, anonymous methods, attributes, class helpers, `for..in`, or Unicode strings in core code. Handlers are `procedure of object` (`TRouteHandler`, `TMiddlewareProc`); collections use `TObjectList`/`TStringList`.
- Indy serves one thread per connection: avoid global mutable state; guard shared state with `TCriticalSection` (see `TUserController`, `TCastaliaApp.Log`).
- Roadmap decisions: UTF-8 internally (`AnsiString` on D7), DI via interfaces/GUIDs, parameterized SQL only, controllers via published methods + `MethodAddress` (planned).
