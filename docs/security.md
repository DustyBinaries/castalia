# Security notes

What the framework does by default, what it leaves to you, and what was checked in the
phase 8 review (a read-through of the code plus the tests named below; not an external audit).

## Response headers

`TCastaliaApp.SecurityHeaders` (default on) adds `X-Content-Type-Options: nosniff`,
`X-Frame-Options: SAMEORIGIN` and `Referrer-Policy: same-origin` to every response, unless the
handler set that header itself (error pages included). Turn it off if other sites must frame
your pages. `ContentSecurityPolicy` is empty by default because a useful policy depends on
your pages (inline scripts, CDNs): set it once you know them, for instance
`default-src 'self'`. `Server` says `Castalia`, not the Indy version. Over TLS add
`HstsMaxAge` (see `tls.md`).

## Header injection

`SetHeader`/`AddHeader` refuse names and values with CR or LF, so a `Redirect` to a URL built
from input raises (the client gets a 500, nothing is split). Cookie names, paths and domains
are validated and values percent-encoded; error messages stay in the body. Tests:
`TestCastaliaSecurity`, `TestCastaliaSession`.

## Cookies, sessions, CSRF

- Session cookie: HttpOnly, SameSite=Lax, signed, id never taken from the client; it becomes
  `Secure` by itself on a TLS request. Behind a proxy that ends TLS set
  `CookieOptions.Secure := True`.
- Post-login redirects (`IntendedUrl`) only accept local paths (no `//host`, no `\`).
- CSRF tokens, origin checks, login throttling: `auth.md`.

## Input limits

- `MaxBodyBytes` (8 MB) answers 413 before reading a declared body and cuts chunked ones;
  `ReadTimeoutMs` frees silent connections; `MaxConnections` caps threads.
- Multipart: at most 200 parts, every client-supplied name is untrusted (`SafeFileName`,
  `Extension`); uploads are held in memory, so size `MaxBodyBytes` for what you need.
- JSON bodies: flat objects only (`JsonParseFlat`), nested values are rejected.
- Request bodies are not decompressed, so there is no zip-bomb path.

## Static files

Rejects `..`, hidden files, backslashes, drive letters, `:` streams, wildcards, trailing
dot/space and DOS device names, then checks the canonical path is under the root. Tests:
`TestCastaliaStatic`.

## Data

Values are always bound parameters; identifiers are validated and quoted, operators
whitelisted (`CastaliaQuery`). Passwords: PBKDF2-HMAC-SHA256, constant-time comparisons.

## Left to you

- **Rate limiting** beyond the login throttle (use the proxy, or a middleware over `ICache`).
- **Host header**: not validated; do not build absolute URLs from it for emails or redirects.
- **Proxy headers**: `X-Forwarded-*` are not trusted, so `Req.IsSecure` is False behind a
  TLS-terminating proxy.
- **CSP and file types**: serve user uploads from a separate path or host, never inline.
- **TLS**: OpenSSL 1.0.x is end of life (no TLS 1.3); prefer a proxy for the public internet.
- **Request line and header size** are Indy's defaults; the proxy should cap them.
- **Secrets** (`session key`, API keys) come from configuration or the environment, never from
  source.
