# Cache and events (`CastaliaCache`, `CastaliaEvents`)

First slice of ROADMAP phase 6's application services. Mail, the scheduler and the job
queue are not built yet.

## Cache

```pascal
Cache := TMemoryCache.Create;                 // hold it in an ICache (refcounted)
Cache.Put('rates', Json, 60);                 // 60 s; 0 = no expiry
if Cache.Get('rates', Json) then ...          // False on a miss, Json untouched
Json := Cache.Remember('rates', 60, LoadRates);   // function(const AKey: TCString): TCString of object
Cache.Forget('rates');  Cache.Clear;
```

- Values are `TCString` (UTF-8). Keys are case-sensitive, 1..250 bytes (`ECacheError` otherwise).
- Thread-safe (one critical section). `Remember` runs the loader outside the lock, so
  two threads that miss together may both load; the last write wins.
- `MaxEntries` (default 1000, 0 = unlimited): when full, expired entries go first, then
  the one closest to expiry, then the oldest non-expiring one.
- `Clock` (a `function: TDateTime of object`) replaces the system clock, so tests do not sleep.
- Register one as a singleton in the container to share it between requests.
- Memory only: a file or database store behind `ICache` is open.

## Events

```pascal
Events := TEventDispatcher.Create;            // hold it in an IEventDispatcher
Events.Listen('user.registered', SendWelcome);    // procedure(const AEvent, APayload: TCString) of object
Events.Listen('*', AuditLog);                      // every event
Events.Fire('user.registered', 'id=7');            // returns how many listeners ran
```

- Listeners run synchronously on the firing thread: named listeners in registration
  order, then `*`. Event names are case-insensitive, 1..100 bytes.
- Registering the same method twice for one event keeps it once. `Forget(event, method)`
  and `ForgetAll([event])` remove listeners.
- `Fire` snapshots the listeners under the lock and calls them outside it, so a listener
  may listen, forget or fire again.
- A raising listener does not stop the others; after all have run the first failure is
  raised as `EEventError`.
- Handlers are method pointers, so a listener's object must outlive its registration:
  `Forget` it before freeing the object.
