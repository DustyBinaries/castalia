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
  responses, and releases the scope. It is public so it can be tested without a
  live server.

### Built-in middleware and handlers

| Name | Behaviour |
|------|-----------|
| `CorsMiddleware` | adds `Access-Control-Allow-Origin: *`, `-Methods` (GET, POST, PUT, PATCH, DELETE, OPTIONS) and `-Headers` (`Content-Type`, `X-API-Key`); answers `OPTIONS` with 204 and stops the pipeline |
| `LogMiddleware` | writes `hh:nn:ss  METHOD /path` to the console, serialized by a lock |
| `Health` | `200 {"status":"ok","time":"<ISO timestamp>"}` |

CORS is wide open (`*`) and its allowed headers are fixed; tighten it before using
it outside development.

## Not built yet

Multipart bodies and uploads, gzip, `Range` requests, 404/500 HTML pages, TLS and Windows Service hosting (roadmap phase
2). For TLS and static files the roadmap recommends running behind nginx or
Caddy.

## Testing

`tests/TestCastaliaHttp.pas` covers the request and response types, and
`tests/TestCastaliaApp.pas` covers `Handle`. The Indy wiring itself still needs a
live server; test it with `curl` against `examples/castalia-users-api`.
