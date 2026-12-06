# Muses

A muse is a plugin that is compiled into your program. It is a unit with one class that
adds services, routes, middleware, jobs or tasks to the app, so a feature can be written
once and installed into many apps. `CastaliaMuse` is the runtime part, the `magister`
commands manage the files. (Runtime DLL muses are not built.)

## Writing one

```pascal
type
  TMailerMuse = class(TCastaliaMuse)
  public
    function Name: TCString; override;                       // 'mailer'
    function Requires: TCString; override;                   // 'queue, auth' (optional)
    procedure Register(AContext: TMuseContext); override;
    procedure Boot(AContext: TMuseContext); override;
  end;

procedure TMailerMuse.Register(AContext: TMuseContext);
begin
  AContext.App.Router.Get('/mail/status', Status);
  AContext.App.Container.AddInstance(IMailer, CreateSmtpMailer(AContext.Config));
end;
```

- `Register` runs for every muse first, `Boot` afterwards for every muse, so `Boot` can use
  what any other muse registered (a muse added first can still read a service registered
  by one added later).
- The context gives the `App` and a `Config` (never nil). Keys of a muse start with its
  name: `mailer.host`. Keep what you need from the context, not the context: it is freed
  after loading. Route handlers may be methods of the muse object, which lives as long as
  the program.
- `Requires` lists muse names. They load first; a missing one or a cycle raises
  `EMuseError` before anything runs. Otherwise muses load in the order they were added.
- A failing `Register` or `Boot` is reported as `EMuseError` naming the muse.
- Names are 1..50 letters, digits, `_` and `-`, unique ignoring case.

`TMuseRegistry` (`Add`, `LoadAll(Context)`, `Has`, `Count`) does the loading and can be
used without Magister: add muses by hand and call `LoadAll` before `App.Start`.

## With Magister

A project made by `magister new` has `muses/Muses.pas` (generated: do not edit) and its
program calls `LoadMuses(App, Config)` before `Start`. Each muse lives in
`muses/<name>/`: a `muse.ini` and the unit.

    magister make:muse Mailer              muses/mailer/muse.ini + MailerMuse.pas
    magister muse:install <folder>         copy a folder that holds a muse.ini (--force replaces)
    magister muse:remove <name>
    magister muse:list                     name, version, description, [MISSING: ...]
    magister muse:sync                     rewrite Muses.pas after editing by hand

`muse.ini`:

    [muse]
    name=mailer
    version=1.0.0
    description=SMTP mailer and queued mail
    unit=MailerMuse
    class=TMailerMuse
    requires=

The folder must be named after the muse. `build` puts `muses` and every folder under it on
the unit path (and the Castalia folder on the include path, so a muse may
`{$I Castalia.inc}`), so installing is: run a command, rebuild. A program made before muses
existed needs `Muses` in its `uses` and one `LoadMuses(App, Config);` line (the commands tell
you when it is missing); put it before `RunRouteListCommand` so `route:list` shows the routes
of muses.

## The Mailer muse

`muses/mailer` in this repository is the first one: it registers an `IMailer` built from the
`mail.*` settings and, when the app has a `Worker`, the `castalia.mail` job.

    magister muse:install C:\dev\castalia\muses\mailer

then `Req.Scope.Require(IMailer, Mailer)` in a handler, `QueueMail(Store, Message)` for
background delivery. Pass your own `IMailer` to `TMailerMuse.Create` to skip SMTP. See
`mail.md`; its tests are in `tests/TestCastaliaMuse.pas`.

## Not built

Template directives from muses (added when a muse needs them: a hook on the context),
muse commands for Magister, a muse version/compatibility check, config validation per
muse, and runtime (DLL) muses.
