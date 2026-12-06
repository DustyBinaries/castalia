# Cache, events and scheduler (`CastaliaCache`, `CastaliaEvents`, `CastaliaScheduler`)

Part of ROADMAP phase 6's application services. Mail and the job queue are not built yet.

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

## Scheduler

```pascal
Sched := TScheduler.Create;                         // hold it in an IScheduler
Sched.Every(60, 'purge-sessions', PurgeSessions);   // procedure of object; first run 60 s after adding
Sched.HourlyAt(15, 'sync', Sync);                   // at hh:15
Sched.DailyAt(3, 30, 'report', Report);             // 03:30, local time
Sched.OnError := LogTaskFailure;                    // procedure(const ATask, AMessage: TCString) of object
Sched.Events := Events;                             // optional: 'scheduler.ran' / 'scheduler.failed'
App.Scheduler := Sched;                             // App.Start starts it, App.Stop stops it
```

Without an app, `Sched.Start` / `Sched.Stop` control the single worker thread.

- Names: letters, digits and `_-.:`, 1..100, unique ignoring case. Bad names, empty
  procedures, intervals below 1 s and impossible times raise `ESchedulerError`.
- The worker calls `Tick(Now)` about once a second. `Tick(ANow)` runs what is due and
  reschedules from `ANow`, so tests call it with made-up times and never sleep (set
  `Clock` to control the time a task is added at).
- A task that missed slots (a long pause) runs once; it does not replay them.
- Tasks run one after another on the worker thread, so a long task delays the rest.
  A task that is already running (a manual `Run` from another thread) is skipped, and
  its next slot moves on.
- A raising task never stops the scheduler: `OnError` and `scheduler.failed` (payload
  `name: ClassName: message`) report it. Success fires `scheduler.ran` (payload `name`).
- `Run(name)` runs a task now without moving its next slot (False if it is running).
- `Count`, `NameAt`, `DescribeAt` (`every 60s`, `hourly at :15`, `daily at 03:30`) and
  `NextRunAt` list the tasks, for a future `schedule:list` command.
- No request scope exists in a task. One that needs the container or the database makes
  its own: `Scope := TCastaliaScope.Create(Container); try ... finally Scope.Free; end`.
- State is in memory and per process: two copies of an app both run every task.
  There are no cron strings and no persisted last-run times.
