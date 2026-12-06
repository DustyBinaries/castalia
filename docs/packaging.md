# Packaging and deploying an app

How to turn a Castalia project into a folder (or zip) you can copy to a server: what goes in it,
how to build it, how to check it, and how to install and update it. For the server side (Windows
Service, reverse proxy, hardening) read `deployment.md` too; this page is about **the package**.

The worked example is `examples/todo-app` (config, Glass Bead views, static files, sessions). The
steps below were run on it: a release build, a clean staging folder, started from there.

## What an app needs at run time

A Castalia app is **one `.exe` plus the files it reads from disk**. The framework, Indy and
json4delphi are compiled into the exe (Delphi 7 builds without runtime packages), and compile-time
muses (`muses.md`) are linked in too, so there is no BPL to ship. The todo example's release exe is
about 650 KB.

| What | Example | Ships? | Notes |
|------|---------|--------|-------|
| The program | `CastaliaTodoApp.exe` | yes | the only compiled thing |
| Config | `todo.ini` | yes, as a template | read at start; `CASTALIA_*` environment variables win (`configuration.md`) |
| Views | `views\` (layouts, partials, pages) | yes | Glass Bead reads them from disk at run time; they are **not** compiled into the exe |
| Static files | `public\` (`app.js`, CSS, images) | yes | served by `CastaliaStatic` |
| Native DLLs | `libeay32.dll`, `ssleay32.dll`; `sqlite3.dll` or the Firebird client | only the ones you use | 32-bit, next to the exe (OpenSSL 1.0.x for `EnableTls` and SMTP over TLS; see `tls.md`, `mail.md`, `data.md`) |
| Data | `todos.json`, `blog.db` | **never** | created and changed by the running app |
| Sessions | `sessions\` | **never** | created on first use by the file session store |
| Uploads, logs | wherever you point them | **never** | state, like data |

Two groups, with different rules:

- **Code** (exe, views, static files, DLLs): replaced on every deploy.
- **State** (config in use, data, sessions, uploads, logs): created on the server and kept across
  deploys. A package that overwrites `blog.db` or `todos.json` deletes your users' data, so keep
  them out of the package and out of the folder you copy over.

## Make the app deployable

Four things to settle in the app's `.dpr` before packaging. The examples already follow the first
two.

**1. Every path comes from config, with a relative default.** `views.dir`, `static.dir`,
`session.dir`, the data file and the database path are keys, so the server can point them at a data
folder or another drive without a rebuild.

**2. No secrets in the package.** Do not ship a real `app.key` or password in the ini that goes
into the zip. The signing key and passwords come from the environment or from an ini created on the
server (`CASTALIA_APP_KEY`, `CASTALIA_AUTH_PASSWORD`, ...). Use at least 32 random bytes for the
key (`sessions.md`). The examples print a warning when they run with their built-in development key:
treat that line in a production log as a failed deploy. Keep `Debug` off (`security.md`).

**3. Relative paths resolve against the working directory, not the exe.** The service host sets the
working directory to the exe's folder, so a service just works. A console started from a shortcut,
Task Scheduler or another folder does not: the todo app run from the wrong folder stops with
`Static root not found: public.` Either start it with the right "Start in" folder, or make the
program do it, which is safe in development too (the exe lives in `build\`, which has no `views`):

```pascal
ExePath := ExtractFilePath(ParamStr(0));
if DirectoryExists(ExePath + 'views') then SetCurrentDir(ExePath);   // before Config.LoadFromFile
```

**4. Views: switch off reloading.** `TGlassEngine` re-parses a view when its file changes
(`AutoReload`, on by default). Replaced templates stay in memory until the engine is freed, so in
production set `Views.AutoReload := False`. A deploy restarts the app anyway.

## Build the release exe

`magister build` and the examples' Makefiles compile with `dcc32 -Q -N -E` and no switches for
optimisation or debug information. For the package use the same release switches the framework's
own `make release` uses: optimised, no debug info, no assertions or range checks.

```
mkdir build\obj buildelease
dcc32 -Q -N0build\obj -Ebuild\release -DRELEASE -$D- -$L- -$Y- -$O+ -$C- -$Q- -$R- ^
      -U"..\..\src;%INDY%;%JSON4D%" -I"..\..\src;%ACBRINC%" CastaliaTodoApp.dpr
```

`%INDY%`, `%JSON4D%` and `%ACBRINC%` are the folders from the example `Makefile` (they hang off
`COMPONENTES`). Build with Delphi 7's `dcc32` first on `PATH`. Check that the exe was produced and is
newer than your last edit; a failed compile is easy to miss when an older exe is lying there
(`ci.md` does this for you).

Do not ship a debug build, and do not ship the exe from the `make test` folders.

## Stage the package

Collect the code into one clean folder, never by zipping the project folder (that picks up
`todos.json`, `blog.db`, `sessions\`, `build\` and the `.dcu` files):

```
MyApp-1.4.0\
    CastaliaTodoApp.exe
    todo.ini            template: no secrets, safe defaults
    views\              copied whole (layouts\, partials\, ...)
    public\             copied whole
    libeay32.dll        only if the app uses TLS / SMTP TLS
    ssleay32.dll
    sqlite3.dll         only if the app uses SQLite
    README.txt          how to install and the settings to set (optional, recommended)
```

A PowerShell script that does it (run from the project folder):

```powershell
$ver  = '1.4.0'
$out  = "dist\MyApp-$ver"
Remove-Item -Recurse -Force dist -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $out | Out-Null
Copy-Item build\release\CastaliaTodoApp.exe $out
Copy-Item todo.ini $out
Copy-Item -Recurse views, public $out
# Copy-Item C:\path\to\sqlite3.dll $out        # native libraries the app needs
Compress-Archive -Path $out -DestinationPath "dist\MyApp-$ver.zip"
```

Name the folder or zip after the version of your app (and keep Castalia's own version, from
`magister --version`, in the README so you know which framework build is inside).

## Check the package before you ship it

Test the folder you are about to copy, not the project:

1. Start the exe from inside the staged folder with the production-like settings in the
   environment (a different port, a throwaway key and password).
2. Request a page that uses a layout and an include, a static file, and the health route. On the
   todo example the login page returns 200, which proves `views\` was found. If a page shows an
   `EGlassError` with a template name and line, a view is missing from the package.
3. Start it once from a different folder to confirm the failure is the clear
   `Static root not found` message (or that your `SetCurrentDir` guard works).
4. `magister route:list <exe>` prints the routes the package registers.
5. Look at what the run created next to the exe (`sessions\`, data files). Those are state: the
   folder you ship from must not contain them.

Delete the staging folder's run leftovers before zipping, or stage again.

## Install on the server (first time)

1. Create the folders, for example `C:\apps\myapp` for the code and `D:\data\myapp` for state.
2. Unzip the package into the code folder.
3. Settings: put real values in an ini kept **outside** the code folder you will overwrite, or in
   environment variables. Point state at the data folder (`session.dir`, the data file, the
   database path, the log folder) with absolute paths.
   For a Windows Service the environment can be set per service under
   `HKLM\SYSTEM\CurrentControlSet\Services\<Name>\Environment` (a `REG_MULTI_SZ` of `NAME=value`
   lines). The service account then needs no access to anyone's user environment. (This registry
   route has not been tried here; the ini route has.)
4. Permissions: the service account (`LocalService` by default) needs read on the code folder and
   modify on the data, session, upload and log folders (`service.md`).
5. Database apps: run migrations with the new exe before first start (`<exe> -castalia-migrate`, or
   `magister migrate`), unless the app does it at start (`db.auto_migrate`). Put a SQLite file in
   the data folder, and a 32-bit `sqlite3.dll` beside the exe or named by `db.library`.
6. Install and start: `MyApp.exe -install` from an elevated prompt, then `net start MyApp`. Put a
   reverse proxy in front for the public internet (`deployment.md`).
7. Smoke test: the health route through the proxy, a page, and a login if the app has one.

## Update an installed app

```
net stop MyApp
:: back up the code you are about to replace
robocopy C:\apps\myapp C:\apps\myapp.previous /MIR /XD sessions /XF *.json *.db *.log
:: copy the new package over the code folder (never over state)
robocopy MyApp-1.4.1 C:\apps\myapp /E /XF *.ini
net start MyApp
```

- Replace the **code** (exe, `views\`, `public\`, DLLs) and leave the ini, data and sessions alone.
  The `/XF *.ini` above keeps the server's config; copy a changed ini key by hand when the release
  notes ask for it.
- If a view or static file was **removed** in the new version, `/E` leaves the old one behind:
  use `/MIR` on `views\` and `public\` only if nobody puts files there by hand.
- Stop quickly: the service has about 15 seconds, and `ShutdownTimeoutMs` drains running requests
  first (`deployment.md`).
- Run migrations between stop and start when the release has new ones.
- Roll back by stopping, copying `myapp.previous` back, and starting. Database migrations are not
  undone by that: run `migrate:rollback` first if the release added any (`data.md`).

## Checklist

- [ ] Release flags build, exe newer than the last edit
- [ ] Package built from a clean staging folder: exe, ini template, `views\`, `public\`, only the
      DLLs the app uses
- [ ] No data, sessions, uploads, logs, `.dcu` or build output in it
- [ ] No real secrets in the package; `app.key` and passwords come from the server
- [ ] `Views.AutoReload := False`, `Debug` off
- [ ] Started from the staged folder: layout page 200, static file 200, health route
- [ ] Server: state outside the code folder, permissions for the service account
- [ ] Migrations run, service installed, proxy in front, smoke test passed
- [ ] Previous version kept for rollback
