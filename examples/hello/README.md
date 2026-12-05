# Castalia hello world (example)

The smallest complete Castalia program: a few routes, an upload form and gzip, hosted
by `CastaliaService` so the same executable is a console app and a Windows Service.
Build with `make` (see `Makefile`; needs Indy 10 and json4delphi like the other examples).

    build\CastaliaHello.exe            console, port 8080 (Ctrl+C stops it)
    build\CastaliaHello.exe 9000       the same on port 9000
    build\CastaliaHello.exe -install   register the service (elevated prompt)
    net start CastaliaHello
    build\CastaliaHello.exe -uninstall

| Route | |
|-------|---|
| `GET /` | HTML page (gzipped when the browser accepts it) |
| `GET /hello/:name` | plain text greeting; `:name(alpha)` rejects anything but letters |
| `GET /upload`, `POST /upload` | a multipart form; the handler reports the file's cleaned name, type, extension and size without saving it (1 MB limit) |
| `GET /health` | `{"status":"ok", ...}` |

See [Hosting as a Windows Service](../../docs/service.md).
