# Authentication and CSRF (`CastaliaPassword`, `CastaliaCsrf`, `CastaliaAuth`)

Login, logout, protected areas and request forgery protection, built on
[sessions](sessions.md). Wire-up order matters: sessions first, then CSRF, then the auth guard.

```pascal
Sessions := TSessionManager.Create(TFileSessionStore.Create('sessions', 7200), AppKey);
Csrf     := TCsrfProtection.Create;
Users    := TMyUserProvider.Create;            // your IUserProvider (a table, the data layer, ...)
Auth     := TCastaliaAuth.Create(Users);
Auth.LoginPath := '/login';
Auth.Protect('/admin');                        // everything under /admin needs a login
Csrf.Exempt('/api');                           // routes that use an API key instead of the cookie

App.Router.Use(Sessions.Middleware);
App.Router.Use(Csrf.Middleware);
App.Router.Use(Auth.Middleware);
App.AddFinisher(Sessions.Finish);
```

The login handler (`Req.Form` reads an `application/x-www-form-urlencoded` body):

```pascal
procedure TLoginController.Post(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  case Auth.Attempt(Req, Req.Form('email'), Req.Form('password')) of
    arSuccess:   Res.Redirect(Auth.IntendedUrl(Req, '/admin'));
    arThrottled: Res.Error(429, 'Too many attempts, try again later');
  else
    Res.Error(401, 'Wrong e-mail or password');   // the same answer for "no such user"
  end;
end;
```

and in the page that shows the form: `Csrf.HiddenField(Req)` inside the `<form>`.
`Auth.Logout(Req)` ends the session. In handlers, `Auth.UserId(Req)` is the logged-in
user's id (`''` = nobody).

## Passwords (`CastaliaPassword`)

```pascal
Stored := HashPassword('correct horse');       // store this string
if VerifyPassword(Typed, Stored) then ...
if PasswordNeedsRehash(Stored) then ...
```

PBKDF2-HMAC-SHA256 with a random 16-byte salt per password, stored as
`pbkdf2-sha256$<iterations>$<salt hex>$<hash hex>`, so the cost can rise later without
breaking old hashes. `VerifyPassword` is constant-time and returns `False` for anything
malformed, foreign, absurdly cheap or absurdly expensive stored values (a hostile row cannot
stall a thread). Passwords are their UTF-8 bytes, 1 to 1024 of them; nothing is trimmed or
normalised.

**Cost.** `PasswordIterations` (default 120000) is the cost of *new* hashes and the bar
`PasswordNeedsRehash` measures against. It is pure Pascal on Delphi 7: **one hash takes about
0.45 s on the development machine**. That is CPU a login request costs on its Indy thread,
which is why the login throttle exists. OWASP suggests 600000; raise `PasswordIterations` at
start-up if your hardware and traffic allow, lower it only in tests. Measure on the
production machine.

If your provider also implements `IPasswordRehasher.UpdatePasswordHash`, a successful login
upgrades a weak stored hash to the current cost automatically.

## Users (`IUserProvider`)

```pascal
IUserProvider = interface
  function FindByLogin(const ALogin: TCString; out AUserId, APasswordHash: TCString): Boolean;
  function Exists(const AUserId: TCString): Boolean;
end;
```

`AUserId` is the stable key kept in the session (never the login, which can change).
`Exists` is asked on every guarded request, so a deleted or disabled user is logged out at
once. Both are called from many threads at once: keep them thread-safe.
`TMemoryUserProvider` is a ready, thread-safe implementation for tests, examples and a small
fixed set of users (`Add(Login, Id, Password)`, `AddHashed`, `Remove`); logins compare
ignoring case and surrounding spaces.

## What `Attempt` does

1. Refuses (`arThrottled`) if that login has used up its failures (below), before doing any hashing.
2. Looks the login up and verifies the password. **An unknown login costs the same as a wrong
   password** (a dummy hash is verified), so neither the answer nor the response time reveals
   which logins exist. Give both the same message.
3. On failure: counts it, returns `arInvalid`.
4. On success: clears the count, **regenerates the session id** (a session id planted before
   login is useless: no session fixation), **drops the CSRF token** (the next page gets a fresh
   one), stores the user id, and upgrades a weak hash if the provider can.

`Logout` calls `Session.Invalidate`: all session data is wiped, the id is dead on the server
(a copy of the old cookie does not work) and the cookie is removed.

### Login throttle

More than `Auth.Throttle.MaxAttempts` (5) failures for the same login (compared ignoring case)
inside `WindowSeconds` (900) block further attempts for that login, even with the right
password, until the window ends. Unknown logins are counted too, so the throttle does not leak
which exist; memory is bounded. A success clears the count.

Trade-offs, on purpose: someone can lock a victim's login out for 15 minutes by failing on it,
and there is **no per-client limit** because requests do not expose the client address yet.
Put a rate limit in front (nginx/Caddy) for that.

## The guard (`Auth.Middleware`)

`Protect(prefix)` guards a path and everything under it (`/admin` covers `/admin` and
`/admin/users`, not `/administrator`; `Protect('/')` guards the whole site). `Allow(prefix)`
makes exceptions inside it, and `LoginPath` is always open. Router middleware is global, so
the guard works on paths; there is no per-route attribute yet.

An unauthenticated request to a guarded path gets:

- a `303` redirect to `LoginPath` when the client sends `Accept: text/html`; for a `GET`/`HEAD`
  the page it wanted is remembered and `IntendedUrl(Req, Default)` returns it once after
  login. Only plain local paths are accepted (`//host`, `\`, control characters and full URLs
  are not), so it cannot become an open redirect;
- otherwise (APIs, `fetch`, no `Accept`) a `401` JSON error. Leave `LoginPath` empty to always
  answer 401.

Prefix guards match the path the router sees. They protect routes, not files: never put
private files under a folder served by `CastaliaStatic`.

## CSRF (`TCsrfProtection`)

A browser attaches your session cookie to any request to your site, including ones fired by a
form on another site. `SameSite=Lax` (the cookie default) stops most of it; the token closes
the rest.

- Each session has a random 256-bit token, created when a page asks for it:
  `Csrf.Token(Req)` (for a `<meta>` tag or a `fetch` header) or `Csrf.HiddenField(Req)` (a
  `<input type="hidden" name="_token">` for hand-written forms).
- `GET`, `HEAD`, `OPTIONS` and `TRACE` are never checked: they must not change anything.
  Everything else must send the token back in the `X-CSRF-Token` header or the `_token` form
  field. It is compared in constant time. A missing or wrong token is a `403` and the
  handler never runs. A failed check never creates a session.
- If the browser sends an `Origin` header it must be this site (the `Host` header) or listed
  in `Csrf.TrustOrigin('https://app.example.com')`; `Origin: null` is refused.
- Login and logout rotate the token (see above), so a token seen before is dead after.
- `Csrf.Exempt('/api')` skips the check for a path and below (whole segments only). Use it only
  for routes authenticated by something a browser does not send on its own (an API key header,
  a bearer token) and never for cookie-authenticated ones.

Not covered: JSON bodies are not searched for the token (send the header); the token is the
same for the whole session (no per-request masking), so keep it out of URLs and logs; and
CSRF protection does not stop XSS, which can read the token. Put the CSRF middleware **before**
the auth guard, so the login form itself is protected from login CSRF.

If the session middleware is missing, `Csrf` and `Auth` raise (a 500) rather than let
requests through unchecked.

## Not built yet

"Remember me" cookies, roles/permissions, password reset and e-mail verification,
multi-factor, an absolute session lifetime (idle expiry is the session store's), per-client
rate limiting, and a database-backed user provider (arrives with the data layer).

## Tests

`tests/TestCastaliaAuth.pas`: PBKDF2 against RFC 7914 / `hashlib` vectors, password format and
abuse cases, `Req.Form`/`Res.Redirect`, and the CSRF and login flows run through the real app
pipeline with a simulated browser (cookie jar). The Indy-specific form-body behaviour is
covered with a real `TIdHTTPRequestInfo`; it was also exercised end to end over HTTP with `curl`.
