# HTTPS

`TCastaliaApp.EnableTls` makes the server speak TLS 1.1/1.2 on its port through Indy's OpenSSL
handler. It needs the 32-bit **OpenSSL 1.0.x** DLLs (`libeay32.dll`, `ssleay32.dll`, for
example ACBr's `DLLs/OpenSSL/1.0.2.21/x86`) next to the program or in a folder you name.

```pascal
App := TCastaliaApp.Create(8443);
App.EnableTls('cert.pem', 'key.pem', '', 'C:\openssl');   // before Start
App.HstsMaxAge := 31536000;                               // optional
App.Start;
```

- `cert.pem`: certificate, then the intermediate chain; `key.pem`: private key (the same file
  works). The third argument opens an encrypted key.
- Missing files or DLLs raise `ETlsError`; the app never falls back to plain http.
- `App.Secure` and `Req.IsSecure` tell handlers. Turn on `CookieOptions.Secure` for sessions.
- `HstsMaxAge > 0` adds `Strict-Transport-Security` to responses of TLS requests. Browsers then
  refuse plain http to the host for that long, so enable it only once https is settled.
- A bad handshake or a plain http request to the TLS port is logged at Debug and the server
  carries on.

From configuration: `EnableTlsFromConfig(App, Config)` reads `tls.cert`, `tls.key` (default
the cert file), `tls.key_password`, `tls.ssl_lib_path`, `tls.hsts_max_age`; without `tls.cert`
it does nothing (returns False).

## Limits

- OpenSSL 1.0.x means TLS 1.2 at best, no TLS 1.3, and old ciphers; the 1.0.x line gets no
  fixes any more. For an internet-facing site put nginx or Caddy in front (they end TLS and can
  also serve static files and compress) and keep Castalia on plain http on localhost. In that
  setup `Req.IsSecure` stays False: trust your own `X-Forwarded-Proto` rule if you need it.
- No client certificates, no SNI with several certificates, no automatic renewal: restart to
  load a new certificate.
- One port is either TLS or plain; run a proxy to redirect http to https.

Tests: `TestCastaliaTls` (live server on localhost, skipped without the DLLs).
