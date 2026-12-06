# Static files (`CastaliaStatic`)

`TCastaliaStaticFiles` serves files from a folder: web pages, CSS, scripts, images.
It is a route handler, so it works with the [router](router.md) like any other.

## Usage

```pascal
uses CastaliaStatic;

Static := TCastaliaStaticFiles.Create('public');   // raises EStaticError if missing
Static.MaxAge := 3600;                             // optional, see Caching

App.Router.Get('/api/health', App.Health);         // your routes first...
Static.Mount(App.Router, '');                      // ...then files at the site root
// or under a prefix:
Static.Mount(App.Router, '/assets');               // /assets/css/app.css -> public\css\app.css
```

`Mount` registers `GET <prefix>/*path` (see [wildcard segments](router.md#wildcard-segments)).
You can also register `Static.Serve` yourself on any route whose last segment is `*path`.

**Order matters.** The first matching route wins, so mounting at the root
(`Mount(Router, '')`) must come **after** the API routes; otherwise the catch-all
would answer everything. The relative folder is resolved against the current
directory once, when the object is created.

Free the object after the app stops. It holds no open files.

## What gets served

| Request | Result |
|---------|--------|
| a file | `200`, streamed from disk with the right `Content-Type` |
| a directory | its `IndexFile` (default `index.html`), or `404` if there is none |
| anything else | `404 {"error":"Not found"}` |
| `HEAD` | answered by the `GET` route: same headers, including `Content-Length`, no body |
| `POST` etc. on a file path | `405` with `Allow: GET` |

Files are streamed, never loaded into memory, and are binary-safe.

### Content types

By extension, case-insensitively: `html htm css js mjs json map txt md csv xml svg png
jpg jpeg gif webp ico woff woff2 ttf pdf wasm zip`. Text-like types carry
`charset=utf-8`. Everything else is `application/octet-stream`. Every response also
sends `X-Content-Type-Options: nosniff`. `MimeTypeFor(FileName)` exposes the table.

### Caching

Each file response carries `ETag` (from size and modification time) and
`Last-Modified`, and the handler answers conditional requests:

- `If-None-Match` matching the ETag (a weak `W/` form, a list, or `*` also match)
  gives `304 Not Modified` with no body.
- Otherwise `If-Modified-Since` equal to the `Last-Modified` we sent gives `304`.
  `If-None-Match` takes precedence when both are present.

`Cache-Control` is `no-cache` by default: browsers keep a copy but ask before using
it, and the answer is a cheap 304. Set `MaxAge := N` to send
`public, max-age=N` so clients skip the request for N seconds.

## Security

Only files inside the root are ever served. Every request that does not resolve to
one gets the same plain `404`, so probing reveals nothing about what exists.

A request is refused if any path segment:

- is `.` or `..`, or starts with `.` (so `.env`, `.git`, and other hidden files are
  never served),
- contains `\ : * ? " < > |` or a control character. That covers drive letters,
  UNC paths and NTFS alternate data streams such as `file.css::$DATA`,
- ends with `.` or a space. Windows ignores those, so `app.css.` would otherwise
  alias `app.css`,
- is a DOS device name: `CON PRN AUX NUL COM1-9 LPT1-9`, with or without an extension.

As a last check the final canonical path must still start with the root folder
(including its trailing `\`, so a sibling folder named `public2` is not reachable
from `public`).

These rules are independent layers; the tests remove them one at a time to check that
each one is covered. Percent-encoded forms (`%2e%2e`, `%2f`, `%5c`, double encoding,
`%00`) were also verified against the live server.

**Not protected against:** symbolic links and junctions inside the served folder are
followed. Do not put a link to a sensitive location in a served directory. Do not
serve a folder that also contains secrets (configuration, the todo data file, source).
Serve a dedicated `public` folder.

## Limits

Not built yet: `Range` requests (so no resumable downloads or video seeking), gzip
(the roadmap item is still open), directory listings, and redirecting `/dir` to
`/dir/` (so use root-relative URLs such as `/css/app.css` in pages). The unit is
Windows-only for now (it reads file times through `TSearchRec.FindData`).

## Thread safety

Configure (`MaxAge`, `IndexFile`) before the server starts. `Serve` only reads, so
Indy threads can call it concurrently.

## Related API

- `TCastaliaResponse.SendFile(FileName, ContentType)`: what `Serve` uses to stream a
  file. See [HTTP](http.md#tcastaliaresponse).
- `CStrToFileName` / `FileNameToCStr` in [Strings](strings.md): request paths are UTF-8
  `TCString`s, and Delphi 7 file APIs want the ANSI code page. `Serve` converts, so
  `/caf<e-acute>.txt` finds the file whatever the code page.
- `HttpDate(UtcDateTime)` (now in `CastaliaDates`, see `dates.md`): the `Last-Modified` format
  (`Thu, 03 Dec 2026 14:18:18 GMT`). `If-Modified-Since` is parsed and compared as a date
  (304 when the file is no newer); a value that is not a valid HTTP date is ignored.

## Testing

`tests/TestCastaliaStatic.pas` builds a temporary folder tree (including a secret file
outside the root and a sibling folder) and covers serving, index files, every refusal
rule above, conditional requests, HEAD, non-ASCII names and root mounting.
