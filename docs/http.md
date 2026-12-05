# HTTP layer (`CastaliaHttp`, `CastaliaApp`)

Castalia has its own request and response types. Indy is kept behind them so the
server layer can be swapped later; handlers and middleware never touch Indy
objects.

## `TCastaliaRequest`

| Member | Meaning |
|--------|---------|
| `Method` | HTTP verb, upper-cased |
| `Path` | request path without the query string |
| `Body` | request body as a `TCString` (UTF-8 decoded, see [Strings](strings.md)); read once, lazily |
| `Header(Name)` | request header value, `''` if absent |
| `Query(Name, Default)` | a parameter as parsed by Indy; `Default` when absent **or empty** |
| `Form(Name, Default)` | a field of an `application/x-www-form-urlencoded` body (`%XX` and `+` decoded); first occurrence wins, names are case-sensitive; `Default` when absent or the body is another content type (a present-but-empty field is `''`) |
| `RawBody` | the body bytes exactly as received (binary-safe; `Body` is the same bytes decoded as UTF-8) |
| `ContentType` / `IsJson` | the body's media type (lower-case, no parameters); `IsJson` is true for `application/json` and `+json` |
| `Input(Name, Default)` | a value from wherever it was sent: a field of a flat JSON body (when `IsJson`), else a form field (urlencoded or multipart), else the query string. A JSON body that is not a flat object is a 400 |
| `UploadedFile(Field)`, `UploadCount`, `UploadAt(I)` | files of a `multipart/form-data` body, see [Uploads](#uploads-and-multipart) |
| `WantsHtml` | true when `Accept` lists `text/html` and not `application/json` before it (a browser navigation; not curl, fetch or XHR) |
| `Route(Name)` / `RouteParams` | captured `:param` values from the matched route |
| `Cookie(Name, Default)`, `SignedCookie(Name, Key, Value)` | cookies sent by the client, see [Cookies and sessions](sessions.md) |
| `Session` | the request's session object (owned by the request), see [Cookies and sessions](sessions.md) |
| `Scope` | per-request service scope, see [Service container](container.md) |

| `RouteName` | name of the matched route, `''` if unnamed |
| `UrlFor(Name, [..])` | URL of a named route, see [Router](router.md#named-routes-and-url-generation) |

`UrlFor` raises if the request was not dispatched by a router. `Scope` is set by `TCastaliaApp` for the duration of the request. It is `nil` for
requests you construct yourself unless you assign one.

### Requests without Indy (tests)

```pascal
Req := TCastaliaRequest.Create('POST', '/api/users',
  '{"name":"Ada"}',                              // body
  'X-API-Key=dev-key|Content-Type=application/json',   // headers
  'limit=10|q=ada');                             // query
```

Headers and query are `Name=Value` pairs joined by `|`. This constructor exists so
routing, middleware and handlers can be unit-tested without a socket.

## `TCastaliaResponse`

Defaults: status 200, content type `application/json; charset=utf-8`, empty body.

| Member | Effect |
|--------|--------|
| `Json(Status, JsonText)` | sets status, JSON content type and the body to `JsonText` (already-serialized JSON) |
| `Error(Status, Message)` | `Json(Status, '{"error":"<escaped message>"}')` |
| `NoContent` | status 204, empty body |
| `Html(Status, Html)` / `Text(Status, Text)` | a `text/html` / `text/plain` response (UTF-8). Nothing is escaped: build HTML from [Glass Bead](glassbead.md) output or `GlassEscape` |
| `RespondView(Res, Engine, View, Data, Status)` | (unit `CastaliaViews`) renders a Glass Bead view as the HTML response; raises `EGlassError` and leaves `Res` untouched if the view is missing or fails |
| `Download(FileName, DownloadName, ContentType)` | `SendFile` plus `Content-Disposition: attachment`. `DownloadName` is cleaned (no path, quotes, `;`, `%`, control characters) and sent as an ASCII `filename=` fallback and a UTF-8 `filename*=` (RFC 6266); adds `X-Content-Type-Options: nosniff`; a `''` type means `application/octet-stream` |
| `SetBodyBytes(Bytes, ContentType)` / `BodyBytes` | a binary body that is never re-encoded, and reading the body back as bytes (`Body` as UTF-8 when no bytes were set) |
| `ErrorMessage` | the message of the `Error` call that is still the response, `''` once anything else replaced it |
| `Redirect(Location, Status = 303)` | a 3xx with a `Location` header and no body. 303 turns a POST into a GET of the target, which is what a form handler wants. CR/LF in the location raise. It does **not** check the target is on this site: never pass a user-supplied URL (see `TCastaliaAuth.IntendedUrl`) |
| `SendFile(FileName, ContentType)` | streams a file from disk as the body (status 200). See below |
| `Header(Name)` | reads back a header set with `SetHeader` (`''` if absent) |
| `SetHeader(Name, Value)` | sets a response header; setting the same name again replaces it (CR/LF in name or value raises) |
| `AddHeader(Name, Value)` | appends a header, keeping earlier ones of that name |
| `HeaderAll(Name, List)` | every value of that header |
| `SetCookie`, `SetSignedCookie`, `DeleteCookie` | see [Cookies and sessions](sessions.md) |
| `Status`, `Body`, `ContentType` | read/write properties for anything else |

```pascal
Res.Json(201, '{"data":' + ToJson(User) + '}');
Res.Error(404, 'User not found');
Res.SetHeader('Allow', 'GET, POST');
```

`SendFile` is binary-safe and does not load the file into memory; `FilePath` holds the
OS file name. `Json`, `Error` and `NoContent` clear it. If the file cannot be opened
when the response is written (deleted or locked in the meantime), the client gets a
`404 {"error":"File not available"}` instead. The `Content-Length` is the file size,
so a `HEAD` request reports it too. [Static files](static.md) builds on this.

Build JSON text with [`JsonStr`](json.md) for strings so quotes and non-ASCII
text are escaped correctly.

`WriteTo(AInfo)` (used by the app) copies the response into Indy: status, content
type, custom headers, and the body as **raw UTF-8 bytes** through a stream so Indy
never re-encodes it. A 204 response sends no body.

## `EHttpError`

Raise it anywhere in a handler or middleware to stop and return a JSON error:

```pascal
if Id < 0 then
  raise EHttpError.Create(400, 'Invalid id');
```

`TCastaliaApp` turns it into `Res.Error(Status, Message)`. Any other exception is
logged (`ERROR <class>: <message>`) and answered with a generic
`500 {"error":"Internal server error"}`; the real message is never sent to the
client.

## `TCastaliaApp`

Wraps `TIdHTTPServer`. Requires **Indy 10**. Indy serves one thread per
connection, so handlers run concurrently: keep shared state behind a
`TCriticalSection` (the app's own log is).

```pascal
App := TCastaliaApp.Create(8080);
try
  App.Router.Use(App.CorsMiddleware);
  App.Router.Get('/api/health', App.Health);
  App.Container.AddSingleton(IMailer, MakeMailer);
  App.Start;
  ReadLn;
  App.Stop;
finally
  App.Free;
end;
```

- `Router` is the app's [router](router.md); `Container` is its
  [service container](container.md). Configure both before `Start`.
- `OnCommandGet` and `OnCommandOther` (PUT, DELETE, PATCH, OPTIONS) both go to one
  internal handler, which adapts the Indy objects into `TCastaliaRequest` and
  `TCastaliaResponse`.
- `Handle(Req, Res)` is the transport-independent part: it creates the request's
  service scope, dispatches through the router, maps exceptions to error
  responses, runs the finishers, renders error pages, compresses, and releases the
  scope. It is public so it can be tested without a live server.
- `Start` freezes the router (see [Router](router.md#freezing-the-route-table)).
- `HttpStatusText(Status)` gives the reason phrase (`404` is `Not Found`).

### Error pages

A response made with `Res.Error` (a 404 or 405 from the router, a raised
`EHttpError`, the 500 for any other exception) is a JSON error by default, which is
right for API clients. When the client `WantsHtml` (a browser navigating) it gets a
page instead. First match wins:

1. `App.OnRenderError(Req, Res)`, if set, runs for **every** such error (HTML client
   or not) and may rewrite the response (`Res.Html(...)`, `Res.Text(...)`). If it
   raises, the JSON error is kept.
2. `App.ErrorViews` (a [Glass Bead](glassbead.md) engine), if set and the client wants
   HTML: the view `errors.<status>` (`errors/404.html`), else `errors.error`, with
   `status`, `reason` and `message` in its data. A missing view or a template error
   falls through to the next step.
3. A small built-in page.

Messages are HTML-escaped. Responses that did not come from `Res.Error` (for
example a `422` with your own JSON body) are left alone. A 500 says only
"Internal server error" and logs the details; set `App.Debug := True` in
development to put `ExceptionClass: message` in the response (never in production:
messages can reveal paths and SQL).

### Server settings

Set before `Start`:

| Property | Default | Meaning |
|----------|---------|---------|
| `MaxBodyBytes` | 8 MB (0 = unlimited) | largest request body. A bigger `Content-Length` is answered `413` before the body is read; a chunked body is cut off (the connection is dropped) once it passes the limit. Request bodies are held in memory, uploads included |
| `ReadTimeoutMs` | 30000 (0 = forever) | how long a connection may stay silent, mid-request or idle between keep-alive requests; frees the thread of a stalled or abandoned client |
| `KeepAlive` | True | reuse connections (Indy's own default is off) |
| `MaxConnections` | 0 (unlimited) | simultaneous connections; extra ones are closed at once |
| `Compression` | False | gzip responses, see below |
| `CompressMinBytes` | 1024 | smaller bodies are never compressed |

### Compression

With `Compression := True`, a response is gzipped when **all** hold: the client's
`Accept-Encoding` allows gzip (`gzip;q=0` and `*;q=0` are respected), the body is at
least `CompressMinBytes`, the type is text, JSON, JavaScript, XML or SVG, it is not a
file response (`SendFile`, static files: let nginx or Caddy compress those), and it
has no `Content-Encoding` yet. `Vary: Accept-Encoding` is added to every response that
*could* be compressed, so caches keep the two forms apart. Compression runs last, so
it also covers error pages.

It is **off by default** because compressing a page that contains both a secret (a
CSRF token, a session-bound value) and attacker-influenced text can leak the secret
(BREACH). Turn it on for APIs and public pages, or when you know the pages are safe.
`CastaliaGzip` has the pieces (`GzipBytes`, `Crc32`, `AcceptsGzip`,
`IsCompressibleType`).

### Uploads and multipart

An HTML form with `enctype="multipart/form-data"` arrives as a multipart body.
`CastaliaMultipart` parses the raw bytes (binary uploads are not altered):

```pascal
procedure TProfile.Upload(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  F: TUploadedFile;
begin
  F := Req.UploadedFile('avatar');
  if (F = nil) or (F.Size = 0) then
    raise EHttpError.Create(422, 'Choose a picture');
  if F.Extension <> '.png' then
    raise EHttpError.Create(415, 'PNG only');
  F.SaveTo(AvatarFolder + '\' + NewId + '.png');     // your name, never F.FileName
  Res.Redirect('/profile');
end;
```

- Text fields come through `Req.Form('title')` and `Req.Input('title')`; file inputs do
  not appear there. A file input left empty arrives as a file with an empty name and
  `Size = 0`.
- `TUploadedFile` (`TMultipartPart`): `FieldName`, `FileName`, `ContentType`, `Data`,
  `Size`, `SafeFileName`, `Extension`, `SaveTo(OsFileName)`. **Everything the client
  names is untrusted**: `FileName` may be `..\..\x.exe`, `ContentType` is a claim, the
  bytes may be anything. `SafeFileName` strips directories and characters Windows
  forbids, `Extension` returns a checked lower-case extension or `''`, but build the
  name on disk yourself and check the contents if it matters.
- A malformed body is `400`, more than 200 parts is `413` (`EHttpError`, raised by the
  first call). Size is limited by `MaxBodyBytes`.
- The whole body sits in memory (as Indy already holds it): size `MaxBodyBytes` for
  what your app really accepts.

### Built-in middleware and handlers

| Name | Behaviour |
|------|-----------|
| `CorsMiddleware` | adds `Access-Control-Allow-Origin: *`, `-Methods` (GET, POST, PUT, PATCH, DELETE, OPTIONS) and `-Headers` (`Content-Type`, `X-API-Key`); answers `OPTIONS` with 204 and stops the pipeline |
| `LogMiddleware` | writes `hh:nn:ss  METHOD /path` to the console, serialized by a lock |
| `Health` | `200 {"status":"ok","time":"<ISO timestamp>"}` |

CORS is wide open (`*`) and its allowed headers are fixed; tighten it before using
it outside development.

## Hosting

The same executable can run as a console program or a Windows Service, see
[Hosting as a Windows Service](service.md).

## Not built yet

`Range` requests, compressing static files, streaming uploads to disk, TLS (roadmap
phase 8). For TLS and static files the roadmap recommends running behind nginx or
Caddy.

## Testing

`tests/TestCastaliaHttp.pas` covers the request and response types, and
`tests/TestCastaliaApp.pas` covers `Handle`. The Indy wiring itself still needs a
live server; test it with `curl` against `examples/castalia-users-api`.
