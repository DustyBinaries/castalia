# Router and middleware (`CastaliaRouter`)

`TCastaliaRouter` maps an HTTP method and path to a handler, and runs a
middleware pipeline in front of every request. It works on Castalia's own
request and response types ([HTTP](http.md)), so it can be used and tested
without a server.

## Handlers and middleware

Both are plain `procedure of object`, so any class can provide them (no
anonymous methods, to stay Delphi 7 compatible):

```pascal
TRouteHandler = procedure(Req: TCastaliaRequest; Res: TCastaliaResponse) of object;

TMiddlewareProc = procedure(Req: TCastaliaRequest; Res: TCastaliaResponse;
  var Proceed: Boolean) of object;
```

## Registering routes

```pascal
Router.Get('/api/health', Health);
Router.Post('/api/users', Store);
Router.Put('/api/users/:id', Update);
Router.Patch('/api/users/:id', Patch);
Router.Delete('/api/users/:id', Remove);
Router.Add('OPTIONS', '/api/users', Preflight);   // any verb
```

Verbs are upper-cased on registration. Handlers are matched in registration
order and the **first** route whose path and method both match wins.
Registration is not thread-safe: build the routing table at startup, before the
server starts.

### Path patterns

- A segment starting with `:` captures that segment: `/users/:id` matches
  `/users/42` and stores `id=42`.
- Everything else must match exactly (case-sensitive).
- The number of segments must be equal: `/users/:id` does not match
  `/users` or `/users/42/posts`.
- Empty segments are ignored, so leading, trailing and doubled slashes do not
  matter: `/users/42/` and `//users//42` match `/users/:id`. `/` matches the root.
- Captured values are read with `Req.Route('id')` (or `Req.RouteParams`). They
  are the text Indy supplied; the router does no further decoding.

Constraints (`:id` must be numeric), named routes and route caching are planned
(roadmap phase 3) but not built.

### Wildcard segments

A last segment starting with `*` captures the **rest of the path**, joined with `/`,
and may be empty:

```pascal
Router.Get('/files/*path', Serve);   // /files/a/b.txt -> path = 'a/b.txt'
                                     // /files         -> path = ''
Router.Get('/*path', Serve);         // everything, including '/'
```

- It must be the last segment; registering `/a/*x/b` raises an exception.
- It combines with `:params` (`/u/:id/files/*rest`).
- It is a catch-all, so register it **after** the specific routes: the first match
  wins. [Static files](static.md) use this.
- The captured text is not decoded or sanitised by the router. Never use it as a file
  name without validating it (the static file handler does).

### Groups

`Group` pushes a path prefix and `EndGroup` pops it. Groups nest.

```pascal
Router.Group('/api');
try
  Router.Group('/users');
  try
    Router.Get('', Index);          // GET /api/users
    Router.Get('/:id', Show);       // GET /api/users/:id
  finally
    Router.EndGroup;
  end;
finally
  Router.EndGroup;
end;
```

The prefix applies only to routes added while the group is open. Middleware is
not scoped to groups; it is global.

## Route constraints

A parameter can carry a constraint, written in parentheses after its name. A value
that fails the check means the route does **not match**, so the request falls through
to the next route and usually ends in 404 (a wrong method on a path that does match is
still 405).

```pascal
Router.Get('/users/:id(int)', Show);
Router.Get('/pages/:n(int:1..100)', Page);
Router.Get('/lang/:code(in:en,pt,es)', Lang);
Router.Get('/pages/:n', Page).Where('n', 'int:1..100');   // same thing, fluent
```

| Constraint | Accepts |
|------------|---------|
| `int` | optional `-` and digits; range forms `int:1..100`, `int:1..`, `int:..99` |
| `alpha` / `alnum` | ASCII letters / letters and digits |
| `slug` | lowercase letters, digits and single hyphens, not at either end |
| `uuid` | `8-4-4-4-12` hex digits |
| `hex` | hex digits |
| `in:a,b,c` | exactly one of the listed values (case-sensitive) |
| `len:3..20` | length in characters (bytes on Delphi 7) |

All checks are ASCII only. An invalid constraint, a constraint on a wildcard or an
unknown parameter, or an unclosed `(` raises `ERouteError` at registration.

## Named routes and URL generation

`Get`, `Post`, ... return the `TRoute`, so you can name it and build URLs from the name
instead of repeating paths:

```pascal
Router.Get('/users/:id(int)', Show).Named('users.show');

Router.UrlFor('users.show', ['id', 42]);                 // /users/42
Router.UrlFor('users.show', ['id', 42, 'tab', 'posts']); // /users/42?tab=posts
```

`UrlFor` takes name/value pairs. Values may be integers, `Int64`, `Boolean`
(`true`/`false`), characters or strings; each is UTF-8 percent-encoded (wildcard values
keep their `/`). Pairs that are not route parameters become the query string. Group
prefixes are included. It raises `ERouteError` for an unknown name, a missing or empty
parameter, a value that violates the route's constraint, an odd number of arguments or
an unsupported value type. Names are unique and case-sensitive; naming twice or
renaming raises `ERouteError`.

Inside a handler use `Req.UrlFor(...)` (or `UrlFor(...)` in a controller);
`Req.RouteName` is the name of the matched route (`''` if unnamed).

`Router.Resource('/api/todos', TTodoController, 'todos', 'int:1..')` names the routes
`todos.index`, `todos.store`, `todos.show`, `todos.update` and `todos.delete` (the PATCH
route stays unnamed) and applies the constraint to `:id`. Without a name prefix nothing
is named.

## Controller routes

Instead of a handler method, a route can name a controller class and one of its
published actions; `Resource` registers the standard REST set at once:

```pascal
Router.Get('/api/users/:id', TUserController, 'Show');
Router.Resource('/api/users', TUserController);
```

See [Controllers](controllers.md). The action name is validated when you register it.

## Dispatch

`Router.Dispatch(Req, Res)` does the following:

1. Runs every middleware in registration order.
2. If a middleware sets `Proceed := False` (or an `IMiddleware` does not call
   `Next.Run`), dispatch stops there and the response is left as that middleware
   wrote it.
3. Otherwise finds the matching route and calls its handler. A `HEAD` request matches
   `GET` routes too (an explicit `HEAD` route registered earlier still wins), and the
   server sends no body for it.
4. If the path matched a route but not for this method, responds **405** with
   an `Allow` header listing the methods that do match.
5. If no route matched, responds **404** (`{"error":"Route not found"}`).

Middleware therefore runs for every request, including ones that end in 404 or
405.

## Middleware

A middleware inspects or modifies the request and response. To end the request
early, write a response and set `Proceed := False`:

```pascal
procedure TApiKeyGuard.Handle(Req: TCastaliaRequest; Res: TCastaliaResponse;
  var Proceed: Boolean);
begin
  if (Req.Method <> 'GET') and (Req.Header('X-API-Key') <> FKey) then
  begin
    Res.Error(401, 'Missing or invalid API key');
    Proceed := False;
  end;
end;
```

**Order matters.** Register middleware in the order it should run. CORS must come
before authentication so a preflight `OPTIONS` request is answered before the
key check:

```pascal
App.Router.Use(App.CorsMiddleware);
App.Router.Use(App.LogMiddleware);
App.Router.Use(Guard.Handle);
```

`TCastaliaApp` ships `CorsMiddleware`, `LogMiddleware` and a `Health` handler
(see [HTTP](http.md#built-in-middleware-and-handlers)).

### Middleware objects: `IMiddleware` and `Next`

A `Proceed` procedure can only act *before* the rest of the request. For code that
must run before **and after** it (timing, adding headers to whatever the handler
produced, cleaning up), implement `IMiddleware` and register it with
`UseMiddleware`:

```pascal
type
  TTimer = class(TInterfacedObject, IMiddleware)
    procedure Handle(Req: TCastaliaRequest; Res: TCastaliaResponse;
      Next: IMiddlewareNext);
  end;

procedure TTimer.Handle(Req: TCastaliaRequest; Res: TCastaliaResponse;
  Next: IMiddlewareNext);
var
  Start: Cardinal;
begin
  Start := GetTickCount;
  Next.Run;                                 // inner middleware and the handler
  Res.SetHeader('X-Time-Ms', IntToStr(GetTickCount - Start));
end;

App.Router.UseMiddleware(TTimer.Create);
```

- `Next.Run` runs everything after this middleware: the next one, or the route
  handler (also a 404/405) after the last. Calling it twice does nothing the second
  time. Not calling it ends the pipeline: write a response first.
- Both styles share one ordered list, so they interleave in registration order.
  A `Proceed := False` procedure also stops the object middleware after it.
- Exceptions behave as in any handler: they leave `Handle` and `Dispatch`; the app
  turns them into a 500 (`Next.Run` does not swallow them).
- `Handle` runs on many threads at once: keep no request state in fields, and call
  `Next.Run` only while `Handle` is running (the request is gone afterwards).
- The router keeps a reference; hold the object through the interface, never free
  it yourself.

## Freezing the route table

`TCastaliaApp.Start` calls `Router.Freeze` (you can call it yourself). Freezing
builds a lookup index keyed by the first path segment, so a request only tries the
routes that can match it: those whose first segment is the same literal (compared
case-insensitively to *find* candidates; matching itself stays case-sensitive) plus
the ones that start with a `:param` or `*wildcard`, always in registration order. The
answers are exactly those of the linear scan, including "first match wins", `HEAD`
falling back to `GET` and the `Allow` list of a 405; with many routes it simply does
less work. Routes are registered in code, so there is nothing to "load" at startup:
this is the cache the route table needs.

After `Freeze` the table is read-only and safe to read from every connection thread
without a lock: `Add`, `Get`/`Post`/..., `Resource`, `Group` and `Use`/`UseMiddleware`
raise `ERouteError`. Register everything before `App.Start`. `Frozen` reports the
state; `Named`, `Where` and `UrlFor` keep working.

## Errors

Raise `EHttpError.Create(Status, Message)` from a handler or middleware to
produce a JSON error response. `TCastaliaApp.Handle` converts it, and converts
any other exception into a logged 500. `Router.Dispatch` itself lets exceptions
propagate, so call it through the app (or catch them yourself) in production.

## Testing a router without a server

```pascal
Req := TCastaliaRequest.Create('GET', '/api/users/42');
Res := TCastaliaResponse.Create;
try
  Router.Dispatch(Req, Res);
  CheckEquals(200, Res.Status);
finally
  Res.Free;
  Req.Free;
end;
```

`tests/TestCastaliaRouter.pas` covers pattern matching, groups, 404/405 and
middleware ordering this way.
