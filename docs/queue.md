# Job queue (`CastaliaQueue`, `CastaliaQueueDb`)

Push work from a request, run it later on a worker thread. Part of ROADMAP phase 6.

```pascal
Store := TMemoryJobStore.Create;                   // an IJobStore
Store.Push('send-welcome', 'id=7');                // name + payload (TCString), due now
Store.Push('report', 'month=11', 3600);            // due in an hour
Store.Push('sync', '', 0, 5);                      // up to 5 attempts (default 3)

Worker := TJobWorker.Create(Store);
Worker.Handle('send-welcome', SendWelcome);        // procedure(AJob: TJob) of object
Worker.Start;                                      // polling thread; Stop waits for the running job
App.Worker := Worker;                              // or let App.Start/App.Stop do it
```

`AJob` carries `Id`, `Name`, `Payload`, `Attempts` (1 during the first run) and `MaxAttempts`.

## Delivery and retries

- **At least once.** A job is reserved (its attempt is counted), run, then removed.
  Write handlers so that running one twice is harmless.
- A handler that raises, or a job nobody handles, is retried after
  `RetryBaseSeconds * 2^(attempt-1)` seconds (default base 10, at most one hour).
  After `MaxAttempts` it is kept as **failed** with its last error (500 bytes).
- `Store.Failed`, `FailedJobs` (a list the caller frees), `RetryFailed` (back to
  waiting, attempts reset) and `PurgeFailed` manage them.
- A worker that dies mid-job leaves it reserved; once `VisibilitySeconds` (default 300)
  have passed another reservation takes it, so handlers should finish well inside that.
- Names: letters, digits and `_-.:`, 1..100, case-insensitive for handlers. One handler per name.

## Running it

- `Work` / `WorkOne` run due jobs on the calling thread (tests, a CLI command).
- `Start` runs one thread that polls every `PollMs` (default 1000) and goes straight on
  while jobs are due. `Stop` signals it and waits for the running job.
- Handlers run on the worker thread, outside any request: make a `TCastaliaScope` to
  reach the container, as with the scheduler.
- `OnError` (job name, message) and the events `queue.processed` (payload: name) and
  `queue.failed` (payload: `name #id (attempt n/m, will retry in Ns | gave up): error`)
  report outcomes. Hooks that raise are ignored.
- Times are UTC Unix seconds from the store's `Clock`; tests set it and never sleep.

## Memory or database

`TMemoryJobStore` is thread safe but forgets everything at exit.

`TDbJobStore` (unit `CastaliaQueueDb`) keeps jobs in the table `castalia_jobs`, so they
survive a restart and several workers can share it:

```pascal
RegisterQueueMigrations(Migrator);                 // table + index (two migrations, see Firebird)
Store := TDbJobStore.Create(Database(Req.Scope));  // push from a request
```

An `IConnection` is not thread safe, so a store belongs to one thread. A threaded worker
gets its own through `StoreFactory`, called on the worker thread (and again after a
store failure, which also reports through `OnError`):

```pascal
function TMyApp.OpenQueueStore: IJobStore;
begin
  Result := TDbJobStore.Create(OpenOwnConnection);   // its own connection
end;
...
Worker := TJobWorker.Create(nil);
Worker.StoreFactory := OpenQueueStore;
```

Claiming is safe between workers: `Reserve` selects the oldest due job and takes it with an
`UPDATE` that matches its id and attempt count, which only one worker can win; the loser
looks again. Tested on SQLite (`make test-data`); the Firebird path uses the same
statements through the query builder but has not been run.

## Not built

Several named queues, priorities, job timeouts (a stuck handler is not interrupted),
unique jobs and a `queue:work` Magister command. A handler can raise `EJobFatal` to keep
a job as failed at once instead of retrying it (the mailer does, see `mail.md`).
