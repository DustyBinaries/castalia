# Logging

`CastaliaLog` (phase 8). `TCastaliaApp.Logger` is an `ILogger`; by default it writes to the
console in the classic `hh:nn:ss  message` format, so nothing changes until you ask.

```pascal
App.Logger.Info('order paid', ['id', 42, 'total', 19.9]);   // 12:00:01  order paid id=42 total=19.9
App.Logger.Error('payment failed');                          // 12:00:02  ERROR  payment failed
```

Levels: `Debug`, `Info`, `Warn`, `Error`. `TLogger.MinLevel` (default Info) drops the rest.
Fields are name, value pairs (an odd last name gets an empty value).

## Sinks

A `TLogger` holds sinks (`ILogSink`); every entry goes to each one, and a failing sink never
breaks logging or the request.

- `TConsoleSink(lfText|lfJson)`
- `TFileSink(name, format, maxBytes, maxFiles)`: appends, rotates to `name.1`, `name.2`...
- `TMemorySink` for tests (`Count`, `Line(i)`).

```pascal
Log := TLogger.Create;
Log.AddSink(TFileSink.Create('app.log', lfJson, 5 * 1024 * 1024, 5));
App.Logger := Log;
```

JSON lines: `{"time":"2026-12-04T17:00:00.123Z","level":"info","msg":"...","id":42}`
(UTC; numbers and booleans keep their type; `time`, `level` and `msg` as field names get a
trailing `_`).

Text lines replace control characters by spaces and quote values that contain spaces, quotes
or `=`, so a client-supplied string cannot forge a second log line.

## Requests

- `Req.RequestId` and the `X-Request-Id` response header: the client's id when it is up to 64
  characters of `A-Za-z0-9._-`, otherwise 16 random hex characters.
- `App.AccessLog := True` writes one Info line per request: `request method=GET path=/x
  status=200 ms=3 id=...`. The query string is not logged (tokens travel there).
- Errors (a handler that raises, a finisher, a broken error page) go to `Logger.Error`.
- `LogMiddleware` logs `METHOD path` at Info.

## Shutdown

`App.Stop` sets `Draining` (so `Health` answers 503 `{"status":"draining"}` and a load
balancer moves away), waits up to `ShutdownTimeoutMs` (default 5000) for running requests
(`App.InFlight`), then stops the worker, scheduler and server. Do not call `Stop` from inside
a request handler: it would wait for itself until the timeout.
