# Controllers (`CastaliaController`, `CastaliaBinder`)

A controller is a class whose **published methods are the actions**. The router creates
a fresh controller object for each request, fills its published properties from the
URL, runs the action, and frees it.

```pascal
type
  TUserController = class(TCastaliaController)
  private
    FId: Integer;
  published
    property Id: Integer read FId write FId;      // filled from /users/:id
    procedure Index;                              // actions: published, no parameters
    procedure Show;
  end;

procedure TUserController.Show;
var
  Users: IUserRepository;
begin
  Require(IUserRepository, Users);                // service from the request scope
  Respond(200, '{"id":' + IntToStr(Id) + '}');
end;

Router.Get('/api/users', TUserController, 'Index');
Router.Get('/api/users/:id', TUserController, 'Show');
// or all the standard actions at once:
Router.Resource('/api/users', TUserController);
```

## The Delphi 7 rules

Delphi 7 has no attributes and stores **no parameter information for published
methods** (only the name and address). That shapes the design:

1. **Every action is exactly `procedure Name;`**, with no parameters. A different
   signature cannot be detected and would crash when called. Data reaches the action
   through `Request`, `Response`, route-bound properties and the helpers below.
2. **Only published methods can be actions.** `MethodAddress` ignores `public` ones,
   so helpers, inherited methods (`Free`) and anything private are unreachable.
3. **Do not name an action `Destroy`**: it collides with `TObject.Destroy`. The
   standard action for `DELETE` is `Delete`.
4. The base class is compiled with `{$M+}` so descendants get RTTI. Put only actions
   and route-bound properties in `published`; keep everything else private or
   protected.

## Registering routes

```pascal
Router.Get(Pattern, TMyController, 'Action');      // also Post, Put, Patch, Delete, Add(Verb, ...)
Router.Group('/api');                              // prefixes and groups apply as usual
Router.Resource('/api/todos', TTodoController);
```

The action name is checked **when you register**: a typo, a public-but-not-published
method, or a missing method raises `EControllerError` at startup instead of failing on
the first request. The name is case-insensitive.

`Resource` maps the standard names the controller actually publishes, skipping the rest
(and raising if it publishes none):

| Action | Route |
|--------|-------|
| `Index` | `GET /prefix` |
| `Store` | `POST /prefix` |
| `Show` | `GET /prefix/:id` |
| `Update` | `PUT /prefix/:id` and `PATCH /prefix/:id` |
| `Delete` | `DELETE /prefix/:id` |

`Resource(Prefix, Controller, NamePrefix, IdConstraint)` also names the routes
(`NamePrefix.show`, ...) and constrains `:id` (e.g. `'int:1..'`, so `/todos/abc` is a
404 before the controller exists). Use `UrlFor('todos.show', ['id', 5])` in an action to
build links such as the `Location` of `Created`. See [Router](router.md#named-routes-and-url-generation).

Because a skipped action registers no route, `POST /prefix` to a controller without
`Store` answers `405 Method not allowed` with the right `Allow` header.

Plain handlers (`Router.Get('/x', Handler)`) still work, and both styles can be mixed.

## Lifecycle

For each request the router:

1. creates the controller with its virtual `Create` constructor,
2. binds route parameters into published properties (below), answering 400 if one fails,
3. calls `BeforeAction(Name, Proceed)`; set `Proceed := False` after writing a response
   to skip the action (an authorisation check, for example),
4. calls the action,
5. calls `AfterAction(Name)` only if the action completed without raising,
6. frees the controller, also when something raised.

Exceptions leave the controller and reach the app as usual: `EHttpError` becomes a JSON
error response and anything else a logged 500.

**Controller fields are per-request state**, so they need no locking and nothing leaks
between requests or threads. Share state through the [service container](container.md),
not through controller fields.

## Route parameter binding

Before the action runs, each route parameter whose name matches a **published,
writable property** of the controller (case-insensitive) is converted and assigned:

```pascal
Router.Get('/things/:id/:slug', TThingController, 'Show');
// property Id: Integer   <- '42'
// property Slug: string  <- 'caf...'
```

A value that does not convert answers **400** and nothing else runs:
`{"error":"Invalid route parameter \"id\": must be an integer"}`. Parameters without a
matching property are simply left in `Request.Route(...)` / `Param(...)`.

This is safe by construction: only names that you wrote in the route pattern can be
bound, never anything a client chooses.

Range checking uses the property's own type. A `Byte` property rejects `300`, and an
`Integer` rejects `99999999999` (the response says `must be between -2147483648 and
2147483647`). A bound id of `0` is still a legal integer, so actions that need a
positive id must check it themselves.

## Binding request fields

Body fields are **not** bound automatically. You name the ones you accept:

```pascal
type
  {$M+}
  TTodoInput = class(TPersistent)
  private FTitle: string; FDone: Boolean;
  published
    property Title: string read FTitle write FTitle;
    property Done: Boolean read FDone write FDone;
  end;
  {$M-}

procedure TTodoController.Store;
var
  Dto: TTodoInput;
begin
  Dto := TTodoInput.Create;
  try
    if not Bind(Dto, 'title') then Exit;   // 422 already written on bad values
    ...
  finally
    Dto.Free;
  end;
end;
```

`Bind(Target, 'name1,name2')` copies those fields from the flat JSON body into the
target's published properties, and **only** those: any other field in the body
(`"isAdmin": true`) is ignored, which prevents mass-assignment. Fields that are absent
are left unchanged. Each bad value adds a message, and `Bind` then answers **422**
`{"error":"Validation failed","fields":{"age":"must be an integer"}}` and returns
`False`. Valid fields in the same request are still bound.

A name in the allowlist that is not a published, writable property of a supported type
raises `EBindError` immediately: that is a bug in the code, not bad input.

`Input` gives the raw `Name=Value` pairs of the body (a missing key and an empty value
are different: use `Input.IndexOfName`). It raises 400 if the body is not a flat JSON
object, and parses only once per request.

### Types and accepted text

| Property type | Accepts |
|---------------|---------|
| `Integer`, `Byte`, `Word`, subranges, `Cardinal` | optional `-` and digits only; checked against the type's range |
| `Int64` | the same, 64-bit |
| `Boolean` (and `ByteBool`, `WordBool`, `LongBool`) | `true false 1 0 yes no on off`, any case |
| enumerations | the member name, any case; the error lists the valid names |
| `Double`, `Single`, `Extended`, `Currency` | `.` as the decimal separator, no thousands separator, surrounding spaces allowed |
| `string` | stored as given |

Sets, classes and other types are reported as unsupported. The binder also works on its
own: `SetPropertyFromText`, `BindFields` and `CanBind` in `CastaliaBinder`.

## Helpers available inside a controller

| Member | Purpose |
|--------|---------|
| `Request`, `Response` | the current request and response |
| `Param(Name)`, `Query(Name, Default)`, `Header(Name)` | request values |
| `Input` | the flat JSON body as `Name=Value` |
| `Validate(Rules)` / `Validate(Validator)` | rule-string validation with 422 on failure, see [Validation](validation.md) |
| `Bind(Target, Allowed)` | allowlisted binding with 422 on failure |
| `Respond(Status, Json)`, `Created(Location, Json)`, `NoContent` | write the response |
| `Fail(Status, Message)` | raise a JSON error (`EHttpError`) |
| `Invalid(Errors)` | answer 422 from `Name=message` lines |
| `Resolve(IID, Intf)`, `Require(IID, Intf)` | services from the request's scope (see [container](container.md)); raise a clear error if the request was not dispatched by `TCastaliaApp` |

## Testing

Dispatch through `TCastaliaApp.Handle` so the service scope and error mapping are in
place, without a server:

```pascal
App := TCastaliaApp.Create(0);          // never started
App.Router.Resource('/api/todos', TTodoController);
Req := TCastaliaRequest.Create('POST', '/api/todos', '{"title":"x"}');
Res := TCastaliaResponse.Create;
App.Handle(Req, Res);
```

`tests/TestCastaliaController.pas` covers the binder's every type and error, route
binding, the per-request lifecycle (including freeing after exceptions), registration
errors, hooks, services, `Bind` and `Resource`.

## Not built yet

Constraints on route parameters (`:id` numeric at the route level), named routes, route
caching, and automatic binding of action *arguments* (impossible on Delphi 7 without
parameter RTTI; modern Delphi could add it behind `CASTALIA_MODERN`). The modern-Delphi
branches of the binder (`UnicodeString` properties) have not been compiled.
