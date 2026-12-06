# Load tests and leak checks

Both live in `tests/` and use the Delphi 7 `dcc32` plus FastMM4 (`C:\dev\lib\FastMM`, change it
with `make -DFASTMM=...`).

## `make test-leaks`

Builds the whole DUnit suite as `build\CastaliaTestsLeaks.exe` with FastMM4 in **full debug
mode** and runs it. FastMM writes `build\CastaliaTestsLeaks_MemoryManager_EventLog.txt` when it
finds a leak at exit or a memory error (write after free, double free...), with the stack of
the allocation (the build has a detailed map file, so frames show unit and line). The run
fails if that log holds anything that is not listed in `tests\leaks\expected.txt`.

- `tests\leaks\FastMM4Options.inc` is our own options file; the Makefile copies it next to a
  copy of `FastMM4.pas` under `build\leaks\fastmm`, so the stock file is not touched. It turns
  on full debug mode and file logging, and turns off the message box and the "only when a
  debugger is attached" condition of the stock options.
- `FastMM_FullDebugMode.dll` (from the FastMM folder, `FullDebugMode DLL\Precompiled`) is copied
  next to the exe.
- Known and ignored: three objects Indy 10 creates in the initialization sections of
  `IdThread` and `IdStack` and never frees (a `TIdThreadSafeInteger` and two critical
  sections), 3 blocks of 12 to 36 bytes per process.

Result when this was added: 974 tests pass and nothing leaks except those Indy blocks. The
first run found leaks in the tests themselves, not in the framework: passing a freshly made
object to a `const` interface parameter (`RoundTrip(TMemorySessionStore.Create(60))`) never
releases it on Delphi 7, and `Validate(TStringList.Create)` forgot the list. Keep new objects
in a variable of the interface type first.

## `make load`

`tests\load\CastaliaLoad.dpr` starts a `TCastaliaApp` on a random localhost port and drives it
from N Indy client threads over keep-alive connections with a mix of five requests: plain
text, a JSON item with a route parameter, a Glass Bead page (20 rows), a form POST, and a
handler that raises (the 500 path). It prints, per round, requests per second, latency
percentiles, errors and the process's private bytes, then the app's own Prometheus metrics.
It exits 1 on any request error or when private memory keeps growing after round 2 (more than
`-maxgrowth` KB per round).

    make load                               8 clients x 2000 requests x 3 rounds
    make load-build                         compile only
    build\load\CastaliaLoad.exe -c 16 -n 5000 -rounds 4 -only 2
    make load-leaks                         the same traffic under FastMM full debug

Options: `-c` clients, `-n` requests per client and round, `-rounds`, `-only 0..4` for one
kind of request, `-maxgrowth` (KB), `-port`, `-accesslog`.

## What it showed (4 cores, localhost, clients in the same process)

| memory manager | 1 client | 4 clients | 8 clients |
| --- | --- | --- | --- |
| Delphi 7 default | ~860 req/s | ~620 | ~600 |
| FastMM4 (stock options) | ~1050 req/s | ~1100 | ~1100 |

- No request errors, and private memory stays flat over rounds (about 2.2 MB with the default
  manager).
- Throughput stops growing after one client: Delphi 7's own memory manager serializes on one
  lock. **Using FastMM4 in a production program nearly doubled throughput** here, so put
  `FastMM4` first in the `uses` clause of your `.dpr` (the leak builds do it with
  `-DLEAKCHECK`). It is a separate library, so Castalia does not require it.
- Every route costs about the same (plain, JSON, template, form, error), so the framework's
  per-request work is small next to the server and socket layer.
- The numbers share one machine with the load generator, so use them to compare runs, not as
  capacity figures. For capacity planning drive the server from another machine with a real
  tool (`wrk`, `ab`, `bombardier`).
- Not measured: TLS cost, many idle keep-alive connections, large uploads or downloads,
  Firebird/SQLite under load. The suite does not run `make load` automatically.
