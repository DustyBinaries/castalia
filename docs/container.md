# Service container (`CastaliaContainer`)

A small dependency-injection container. Services are looked up by **interface
GUID** and built by **factory methods**, so it works on Delphi 7 (no generics
or anonymous methods).

## Defining a service

```pascal
type
  IClock = interface
    ['{A1B2C3D4-0001-4000-8000-000000000001}']   // a GUID is required
    function Now: string;
  end;

  TClock = class(TInterfacedObject, IClock)       // reference counted
    function Now: string;
  end;
```

A factory is a method of type `TServiceFactory`:

```pascal
function TMyModule.MakeClock(AResolver: TCastaliaResolver): IInterface;
begin
  Result := TClock.Create;
end;
```

Factories receive a resolver so they can fetch their own dependencies:

```pascal
function TMyModule.MakeGreeter(AResolver: TCastaliaResolver): IInterface;
var
  Clock: IClock;
begin
  AResolver.Require(IClock, Clock);
  Result := TGreeter.Create(Clock);
end;
```

## Registering

```pascal
Container := TCastaliaContainer.Create;
Container.AddSingleton(IClock, MakeClock);       // one instance, created lazily
Container.AddScoped(IGreeter, MakeGreeter);      // one instance per scope
Container.AddTransient(IMailer, MakeMailer);     // a new instance every time
Container.AddInstance(IConfigSource, Existing);  // ready-made singleton
```

Registering the same interface again replaces the earlier registration.
`AddInstance` raises `EServiceError` if the object does not support the
interface.

## Resolving

```pascal
if Container.Resolve(IClock, Clock) then ...     // False when not registered
Container.Require(IClock, Clock);                // raises EServiceNotFound
```

For per-request services, create a scope. Singletons come from the container,
scoped services are cached for the life of the scope, and everything is
released when the scope is freed:

```pascal
Scope := TCastaliaScope.Create(Container);
try
  Scope.Require(IGreeter, Greeter);
finally
  Scope.Free;
end;
```

## Lifetimes

| Lifetime | Instances | Built | Notes |
|----------|-----------|-------|-------|
| singleton | one per container | on first resolve, under a lock | created exactly once even with concurrent threads |
| scoped | one per `TCastaliaScope` | on first resolve in that scope | resolving from the container (no scope) raises `EServiceError` |
| transient | new each time | every resolve | no caching |

A singleton's factory is called with the container as its resolver. It
therefore cannot depend on scoped services, and resolving one raises
`EServiceError`.

## Providers

A module groups its registrations by implementing `ICastaliaServiceProvider`;
this is the hook Muses (roadmap phase 7) will use.

```pascal
type
  TMailProvider = class(TInterfacedObject, ICastaliaServiceProvider)
    procedure RegisterServices(AContainer: TCastaliaContainer);
  end;

Container.AddProvider(TMailProvider.Create);
```

## Use in `TCastaliaApp`

`TCastaliaApp.Container` is the app's container. Register services before
`Start`:

```pascal
App.Container.AddSingleton(IMailer, MakeMailer);
App.Container.AddScoped(IUnitOfWork, MakeUnitOfWork);
```

For every request the app creates a `TCastaliaScope`, exposes it as
`Req.Scope`, and frees it when the request finishes, whether the handler
returned normally or raised. Scoped services are released with it. Handlers and
middleware resolve through the request:

```pascal
procedure TMyController.Show(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Mailer: IMailer;
begin
  Req.Scope.Require(IMailer, Mailer);
  ...
end;
```

`Req.Scope` is `nil` for requests built with the Indy-free test constructor
unless you set it. `TCastaliaApp.Handle(Req, Res)` runs the whole per-request
sequence (scope, dispatch, error to 404/500 JSON) without a live server, which
is how the app wiring is tested.

## Errors

| Exception | Raised when |
|-----------|-------------|
| `EServiceNotFound` | `Require` for an unregistered interface |
| `EServiceCircular` | dependency chain deeper than 64 (A needs B needs A) |
| `EServiceError` | scoped service without a scope, nil factory result, wrong interface |

## Thread safety

- Register everything at startup from one thread, before the server starts.
  Registration is not meant to run concurrently with resolving.
- After that the container can be resolved from many Indy threads. Singleton
  creation is serialized by a reentrant lock, and the circular-dependency guard
  is per thread.
- A `TCastaliaScope` belongs to one request/thread and is not thread-safe.

## Caveats

- Because lifetime is reference counting, hold services as interface
  variables, not object references.
- A singleton factory runs while the lock is held, so keep it quick and do not
  block on other threads from inside one.
