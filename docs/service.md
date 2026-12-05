# Hosting as a Windows Service (`CastaliaService`)

One executable that runs as a console program while you develop and as a Windows
Service in production. `CastaliaService` is RTL only (`Windows`, `WinSvc`): it knows
nothing about `TCastaliaApp`, you give it a start and a stop procedure.

```pascal
type
  THost = class
    FApp: TCastaliaApp;
    procedure Start;     // build FApp, register routes, FApp.Start
    procedure Stop;      // FApp.Stop
  end;

var
  Host: TCastaliaServiceHost;
begin
  Host := TCastaliaServiceHost.Create('MyApp', 'My Castalia app', H.Start, H.Stop);
  try
    ExitCode := Host.Run;
  finally
    Host.Free;
  end;
end.
```

`examples/castalia-hello` is a complete program (`make` there).

## Command line

| First argument | Does |
|----------------|------|
| *(none)* | started by Windows: runs as the service; started from a console or Explorer: runs in the console until Ctrl+C |
| `-console` | always the console |
| `-install` | registers the service (**elevated prompt**): automatic start, account `NT AUTHORITY\LocalService`, command line = the exe plus `Host.Arguments` |
| `-uninstall` | removes it (stop it first) |
| `-help` | prints the options |

Anything else (a port number, a config path) is passed through to your program like
no argument. `--install` and `/install` work too. After `-install`, `net start MyApp`
and `net stop MyApp` (or `sc`) control it. To use another account:
`sc config MyApp obj= "DOMAIN\user" password= "..."`.

With no argument the host first tries to connect to the Service Control Manager; when
that fails because the process was not started by it (error 1063) it falls back to
the console, so double-clicking the exe just works.

## What to know about running as a service

- The working directory becomes the exe's folder (Windows starts services in
  `System32`), so relative paths such as `todo.ini` or a `sessions` folder keep working.
- There is no console: log to a file. `WriteLn` output goes nowhere.
  The host itself logs its progress (process started, connecting to the service
  manager, Start called/returned, stop) to `C:\Windows\Temp\<Name>.service.log`;
  change or disable it with `Host.LogFile`.
- `LocalService` has few rights. If the app writes files (sessions, data, uploads), give
  that account modify rights on the folder, or install under another account.
- If `Start` raises, the service reports a failed start (service-specific error 1) and
  stops; `Stop` errors are swallowed so the service always ends.
- A service stops on `net stop`, on Windows shutdown, and in the console on Ctrl+C,
  Ctrl+Break or closing the window. Make `Stop` quick: Windows allows about 15 seconds.
- One service per process, one `TCastaliaServiceHost` per program.

## Status

Console mode, `-help`, argument parsing, and the real service (`-install`, `net start`,
`net stop`, `-uninstall`) have been run on Windows 10. Registering a service needs an
elevated prompt. If a service never starts (error 1053/2186), check
`wevtutil qe System /q:"*[System[Provider[@Name='Service Control Manager']]]" /c:5 /rd:true /f:text`:
the installed command line is shown in event 7045.
