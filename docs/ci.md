# Continuous integration

`scripts\ci.ps1` builds everything with Delphi 7 and runs the suite; `.github\workflows\ci.yml`
runs it on every push to `master` and on pull requests. Delphi 7 is licensed software that
only installs on Windows, so GitHub's hosted runners cannot build Castalia: the workflow uses a
**self-hosted runner** that you set up once.

## Running it by hand

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\ci.ps1
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\ci.ps1 -Extended

The exit code is 0 only when every step passed. It takes about 30 seconds (the suite itself
about 28). The script:

1. checks the environment: `COMPONENTES` is set and holds `Indy10`, and `dcc32` and `make` resolve
   to Delphi 7's own copies (not a modern Delphi's compiler or GNU make) and `dcc32` reports
   version 15.0;
2. cleans, then builds the framework units (debug and release), Magister and the test exe from
   scratch, so a stale `CastaliaTests.exe` can never stand in for a green run (`make test`
   would run an up-to-date exe as is);
3. runs the DUnit suite and also fails if the exe is missing or older than the run;
4. if the suite fails and the output names `FileCollect` (timing-dependent, see `CLAUDE.md`),
   prints a warning and reruns the *whole* suite once: it must pass completely, so real
   failures still fail the build;
5. with `-Extended`: `make test-data` (needs `CASTALIA_SQLITE_LIB`, skipped with a notice
   otherwise), `make test-leaks` (FastMM at `C:\dev\lib\FastMM`) and `make test-tools`
   (needs Python on `PATH`, skipped otherwise).

| Setting | Default |
|---------|---------|
| `CASTALIA_D7_BIN` or `-Delphi` | `C:\Program Files (x86)\Borland\Delphi7\Bin` |
| `COMPONENTES` | required, no default |
| DUnit | `C:\dev\lib\dunit\src` (the tests Makefile; override with `make -DDUNIT=...`) |

## Registering the runner

On the Windows machine that has Delphi 7 (about 10 minutes):

1. GitHub, repository **Settings > Actions > Runners > New self-hosted runner** (Windows) and
   follow the download and `config.cmd` steps. When asked for labels, add `windows` and
   `delphi7` (`self-hosted` is implicit): the workflow asks for exactly
   `[self-hosted, windows, delphi7]`.
2. Install it as a service (`config.cmd` offers it, or `svc install` from the runner folder).
   The service account has to see `COMPONENTES`, the Delphi 7 folder, DUnit and Indy: set
   `COMPONENTES` (and `CASTALIA_D7_BIN` if Delphi is elsewhere) as **machine** environment
   variables, restart the runner service, and run it under a normal user account if
   `NETWORK SERVICE` cannot read those folders.
3. Push a commit, or start the **CI** workflow by hand (**Actions > CI > Run workflow**). The
   first run shows any missing path in the log, because the script names what it could not find.

The workflow has two jobs. `test` runs on pushes and pull requests; `extended` runs nightly and
on manual runs. Pull requests from forks are skipped: a self-hosted runner executes the code it
checks out, so only run branches of this repository on it.

## Status

`scripts\ci.ps1` has been run to completion on the development machine (clean build, 974
tests). The workflow file has not run yet: it needs the runner above.
