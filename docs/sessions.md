# Cookies and sessions (`CastaliaCookies`, `CastaliaSession`, `CastaliaCrypto`)

## Cookies

```pascal
Res.SetCookie('theme', 'dark', DefaultCookieOptions);
Theme := Req.Cookie('theme', 'light');

Res.SetSignedCookie('uid', '42', AppKey, DefaultCookieOptions);   // tamper-proof, NOT secret
if Req.SignedCookie('uid', AppKey, Uid) then ...
Res.DeleteCookie('theme', DefaultCookieOptions);   // same Path/Domain as when it was set
```

`TCookieOptions` has `Path`, `Domain`, `MaxAge` (`< 0` = session cookie), `Secure`,
`HttpOnly` and `SameSite` (`ssLax`, `ssStrict`, `ssNone`, `ssUnset`).
`DefaultCookieOptions` is `Path=/`, **HttpOnly**, **SameSite=Lax**, host-only, session
cookie. `Secure` is off because development runs on plain http: turn it on behind https.

What the framework does for you:

- Values are percent-encoded as UTF-8 on the way out and decoded on the way in, so a
  value can hold `;`, `,`, spaces or line breaks without ever breaking out of the header.
- Names, paths and domains are validated; a CR, LF, `;` or other illegal character raises
  `ECookieError` (header injection). `Res.SetHeader`/`AddHeader` refuse CR/LF too.
- Browser rules are enforced so mistakes fail in development: `SameSite=None` needs
  `Secure`; a `__Host-` name needs `Secure`, `Path=/` and no `Domain`; `__Secure-` needs `Secure`.
- If the client sends a name twice, the first one wins.
- A signed value is `value.signature`; the signature is HMAC-SHA256 over the cookie
  **name** and value, so it cannot be replayed under another name. Signing proves the
  server wrote it. It does not hide it: never put secrets in a cookie. The key must be at
  least 16 bytes (use 32+ random bytes from configuration, never a literal in source).

Several cookies are several `Set-Cookie` headers: `Res.AddHeader` appends and keeps
duplicates, `SetHeader` replaces every header of that name, `HeaderAll(Name, List)` reads
them all.

## Sessions

```pascal
Sessions := TSessionManager.Create(TFileSessionStore.Create('sessions', 7200), AppKey);
App.Router.Use(Sessions.Middleware);     // before the handlers
App.AddFinisher(Sessions.Finish);        // after them: saves, sets the cookie
...
S := SessionOf(Req);                     // in a handler (nil if the middleware is not installed)
S.Put('user_id', '42');
Id := S.Get('user_id');
// in a controller: Session.Put(...), Session.Get(...)
```

The browser holds only a random 256-bit id in a signed cookie (`castalia_session`,
HttpOnly, SameSite=Lax); the data lives on the server.

| Member | |
|--------|---|
| `Get(Name, Default)`, `Has`, `Put`, `Forget`, `Clear`, `Count` | string values, case-sensitive keys |
| `Flash(Name, Value)`, `GetFlash(Name, Default)`, `HasFlash` | a message for the **next** request only |
| `Regenerate` | new id, same data, old id deleted: call after login and other privilege changes |
| `Invalidate` | wipe everything and drop the cookie (logout) |
| `Id`, `IsNew` | |

Behaviour worth knowing:

- **Lazy.** Nothing is loaded, stored or set until a handler touches the session, so static
  files and stateless API calls stay cookie-free. A request that never touches it does not
  consume flash messages either (a stylesheet fetched between a redirect and the page
  does not eat the "saved" notice).
- **No session fixation.** An id the store does not know is never adopted: the client gets
  a fresh one. An unsigned or wrongly signed cookie is ignored.
- **Empty sessions are not stored**; removing the last value deletes the session and its cookie.
- A request that ends in an error still saves its session changes (finishers run after the
  error response is built).
- Keys cannot be empty, contain `=` or control characters, or start with `_flash.`
  (`ESessionError`).
- Parallel requests from one browser that change the session race: the last save wins.
- Idle sessions expire on the server after the store's timeout, renewed by each request
  that uses the session.
- Hold a store in an `ISessionStore` variable (or pass it straight to
  `TSessionManager.Create`): stores are reference counted.

### Stores

| Store | |
|-------|---|
| `TMemorySessionStore.Create(IdleSeconds)` | fast, lost on restart, grows with the number of sessions |
| `TFileSessionStore.Create(Folder, IdleSeconds)` | one `sess_<id>.json` per session, written atomically, survives restarts. One lock serialises access: fine for a modest site. Keep the folder outside anything served (`public/`) and readable only by the app. Idle time comes from the file's modification time |

Both sweep expired sessions occasionally by themselves; `Store.Collect` does it on demand.
Implement `ISessionStore` (`Load`, `Save`, `Delete`, `Collect`) for another backend; the
database store arrives with the data layer. Session ids are validated (64 lowercase hex
digits) before they reach a store or a file name.

### Setting it up for production

- Read the key from configuration (`CASTALIA_APP_KEY`); the todo example warns when it
  runs with its built-in development key.
- Set `Sessions.CookieOptions.Secure := True` once you serve https.
- Sessions do not make a request trustworthy by themselves: see
  [Authentication and CSRF](auth.md), which are built on top of them.

## Helpers in `CastaliaCrypto`

`Sha256Hex/Raw`, `HmacSha256Hex/Raw`, `ToHex`, `SecureEquals` (constant-time compare),
`RandomBytes/RandomHex` (Windows `RtlGenRandom`; raises if the OS cannot supply random
bytes, never falls back to `Random`). They are checked against the NIST and RFC 4231
test vectors. They are for signing and tokens. Passwords are stored with
[`CastaliaPassword`](auth.md#passwords-castaliapassword) (salted PBKDF2, built on
`Pbkdf2Sha256` here).
