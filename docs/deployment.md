# Deployment

Castalia is Delphi 7 on Windows, so a deployment is one Windows executable plus its folders.
This page collects the decisions you make when putting it in production. The pieces are
documented in detail elsewhere; this is the order to read them in.

## Platforms

| Platform | Status |
|----------|--------|
| Windows (tested on Windows 10) | supported |
| Linux (FPC, Delphi Linux, Kylix) | **not supported, no plan**: Delphi 7 has no Linux target, and the framework uses Win32 directly (`RtlGenRandom`, `WinSvc`, Windows file names in `CastaliaStatic`) |

A Linux machine is still useful as the **reverse proxy** in front of the Windows host (below).
Nothing here has been run under Wine.

## Recommended shape

```
internet --> nginx or Caddy (TLS, compression, static files, rate limits)
                 --> http://127.0.0.1:8080  Castalia as a Windows Service
```

The reasons are in `tls.md` and `security.md`: Castalia's own TLS rides on OpenSSL 1.0.x
(TLS 1.2 at best, end of life, one certificate, no renewal), Indy serves one thread per
connection, and the framework has no rate limiting beyond the login throttle. A proxy fixes
all three. Direct TLS with `App.EnableTls` is fine for an intranet.

## 1. Build

The full recipe (release flags, a clean staging folder, checking the package, updating) is in
[`packaging.md`](packaging.md); this is the summary.

Compile with Delphi 7's `dcc32` (`magister build`, or `make` in the example). Ship the
release build from `build\` together with:

- the config file (`<app>.ini`), `views\`, `public\` and any data folders the app uses;
- for TLS or SMTP over TLS only: the 32-bit OpenSSL 1.0.x DLLs (`libeay32.dll`,
  `ssleay32.dll`) next to the exe;
- for the database layer: the 32-bit `sqlite3.dll` or the Firebird 2.5 client
  (`library` config key).

Consider building with FastMM4 as the memory manager: it roughly doubles throughput
(`loadtest.md`). Check `magister --version` / `CHANGELOG.md` for the release you are shipping.

## 2. Configure

Configuration is an INI file with `CASTALIA_*` environment overrides (`configuration.md`), so
secrets can live in the service's environment instead of the file. Settings to review before
going live:

| Setting | Default | Note |
|---------|---------|------|
| `Debug` | off | **keep off**: it shows exception details to the client |
| `MaxBodyBytes` | 8 MB | set it to what your largest upload needs; the proxy limit should match |
| `ReadTimeoutMs` | 30000 | bounds slow clients |
| `MaxConnections` | 0 (unlimited) | each connection is a thread: cap it |
| `ShutdownTimeoutMs` | 5000 | must stay below the 15 s Windows allows a service to stop |
| `AppKey` (signs cookies, passed to `TSessionManager.Create`) | you supply it | at least 32 random bytes, read from config or the environment (`CASTALIA_*` override), never a literal in source (`sessions.md`) |
| `AccessLog` (off by default), logger `MinLevel` | console | a service has no console: log to a file sink (`logging.md`) |

Behind a TLS-ending proxy `Req.IsSecure` stays False, because `X-Forwarded-*` headers are not
trusted. Set `CookieOptions.Secure := True` yourself so the session cookie is marked `Secure`
(`security.md`).

## 3. Run as a Windows Service

From an elevated prompt:

    MyApp.exe -install
    net start MyApp

`LocalService` has few rights: give it modify access to the folders the app writes (sessions,
SQLite file, uploads, log folder) or install under another account with `sc config`. The
service starts in the exe's folder, so relative paths work. The host logs its own progress to
`C:\Windows\Temp\<Name>.service.log`. If a service never starts, event 7045 in the System log
shows the installed command line (`service.md`).

Updating: `net stop MyApp`, replace the exe, `net start MyApp`. `Stop` drains running requests
for up to `ShutdownTimeoutMs` first and `Health` answers 503 meanwhile, so a load balancer
moves away. Run database migrations as a separate step with the new exe
(`MyApp.exe -castalia-migrate`, or `magister migrate` from the project) before starting it,
unless the app applies them at start (`db.auto_migrate`).

## 4. Put a proxy in front

Both examples assume Castalia listens on `127.0.0.1:8080` and the proxy owns ports 80 and 443.
They are the usual minimal setups and have not been run against Castalia here: check them
against your proxy version.

**Caddy** (obtains and renews certificates by itself):

    example.com {
        encode gzip
        request_body {
            max_size 8MB
        }
        reverse_proxy 127.0.0.1:8080
    }

**nginx:**

    server {
        listen 443 ssl;
        server_name example.com;
        ssl_certificate     /path/fullchain.pem;
        ssl_certificate_key /path/privkey.pem;

        client_max_body_size 8m;
        gzip on;

        location / {
            proxy_pass http://127.0.0.1:8080;
            proxy_http_version 1.1;
            proxy_set_header Host $host;
            proxy_set_header X-Forwarded-For $remote_addr;
            proxy_set_header X-Forwarded-Proto $scheme;
        }
    }
    server {
        listen 80;
        server_name example.com;
        return 301 https://$host$request_uri;
    }

Also at the proxy: `Strict-Transport-Security` (the app only sends HSTS on its own TLS
listener), a limit on header sizes, and rate limiting for `/login` and any API
(`limit_req` in nginx). Let the proxy compress and serve large static files; leave
Castalia's `Compression` off unless you accept the BREACH trade-off (`http.md`).

Keep the app port closed in Windows Firewall to everything but the proxy (or bind to
localhost, which is what the setups above rely on).

## 5. Watch it

- Health: register the `Health` handler on a route (for example `/health`) and point the proxy
  or monitor at it. It answers 200, then 503 while draining.
- Metrics: the Metrics muse serves Prometheus text on `metrics.path`; it refuses to load
  without `metrics.token` or an explicit `metrics.public=true` (`metrics.md`).
- Logs: JSON lines with a request id (`X-Request-Id` is also on every response and can be
  logged by the proxy). Rotate with the file sink's rotation.
- Leaks: `make test-leaks` / `make load-leaks` before a release (`loadtest.md`).

## Checklist

- [ ] `Debug` off, secrets from the environment
- [ ] Proxy (or `EnableTls`) in front, plain http only on localhost
- [ ] `CookieOptions.Secure := True` behind a proxy
- [ ] `MaxBodyBytes`, `MaxConnections`, `ReadTimeoutMs` set; proxy limits match
- [ ] File log sink; service account can write the log and data folders
- [ ] Migrations run; health and metrics endpoints reachable by the monitor only
- [ ] Windows Firewall closes the app port to everyone but the proxy
