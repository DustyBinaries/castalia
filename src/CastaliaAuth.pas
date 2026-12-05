unit CastaliaAuth;

{$I Castalia.inc}

{ Session-based authentication (ROADMAP phase 6).

      Users := TMemoryUserProvider.Create;            // or your own IUserProvider
      Users.Add('ana@example.com', '1', 'a long passphrase');
      Auth := TCastaliaAuth.Create(Users);
      Auth.LoginPath := '/login';
      Auth.Protect('/admin');                         // everything under /admin needs a login
      App.Router.Use(Sessions.Middleware);
      App.Router.Use(Csrf.Middleware);
      App.Router.Use(Auth.Middleware);

      // the login handler
      case Auth.Attempt(Req, Req.Form('email'), Req.Form('password')) of
        arSuccess:   Res.Redirect(Auth.IntendedUrl(Req, '/admin'));
        arThrottled: Res.Error(429, 'Too many attempts, try again later');
      else
        Res.Error(401, 'Wrong e-mail or password');   // the same answer for "no such user"
      end;
      // the logout handler
      Auth.Logout(Req);

  How it works
    - The user table is yours: implement IUserProvider (find by login -> id + password
      hash; "does this id still exist"). The id is what the session stores, never the
      login (which can change). Password hashes come from CastaliaPassword.
    - Attempt: refuses when the login is throttled; otherwise verifies the password in
      constant time. An unknown login costs the same as a wrong password (a dummy hash is
      verified), so response time does not reveal which logins exist. On success it
      REGENERATES the session id (no session fixation), drops the CSRF token (a fresh one
      is made on the next page) and stores the user id. A hash made with fewer iterations
      than PasswordIterations is upgraded when the provider implements IPasswordRehasher.
    - Logout: Invalidate wipes the whole session and drops its cookie.
    - Middleware guards the prefixes given to Protect (Allow lists exceptions; the login
      page is always allowed). It asks the provider on every guarded request whether the
      user still exists, so a deleted user is logged out at once. An unauthenticated
      request gets a 303 redirect to LoginPath when the client accepts HTML (the page it
      wanted is remembered for IntendedUrl), otherwise a 401 JSON error.
    - Brute-force throttle: more than MaxAttempts failures for the same login within
      WindowSeconds blocks further attempts for that login until the window ends. A
      success clears the count. Trade-off: an attacker can lock a victim's login out for
      a while; there is no per-IP limit because requests do not expose the client
      address yet. Put a rate limit in front (nginx/Caddy) for that.

  Limits (deliberately not here yet): no "remember me" cookie, no roles/permissions, no
  password reset or e-mail verification, no multi-factor, no absolute session lifetime
  (idle timeout is the session store's). }

interface

uses
  Classes, SysUtils, SyncObjs, CastaliaStrings, CastaliaCrypto, CastaliaPassword,
  CastaliaHttp, CastaliaSession, CastaliaCsrf;

const
  { Session keys used by this unit (do not reuse them). }
  AuthUserKey = 'auth.user_id';
  AuthIntendedKey = 'auth.intended';

type
  EAuthError = class(Exception);

  TAuthResult = (arSuccess, arInvalid, arThrottled);

  IUserProvider = interface
    ['{7B1B3E0A-4C2D-4F6B-9E57-2A9C1D8F3B64}']
    { AUserId: the stable key stored in the session. APasswordHash: a CastaliaPassword
      string (anything else never verifies). False when there is no such login. Called
      from many threads: it must be thread-safe. }
    function FindByLogin(const ALogin: TCString; out AUserId, APasswordHash: TCString): Boolean;
    { Is this id still a valid user (not deleted, not disabled)? Checked on every
      guarded request. }
    function Exists(const AUserId: TCString): Boolean;
  end;

  { Optional: implement it next to IUserProvider to let a good login replace a weak
    (low-iteration) hash with a current one. }
  IPasswordRehasher = interface
    ['{C3D9A1E2-58B7-4E0F-8A31-6F2B7D4E9C15}']
    procedure UpdatePasswordHash(const AUserId, ANewHash: TCString);
  end;

  { In-memory users, thread-safe: for tests, examples and small fixed user sets. Logins
    compare case-insensitively and ignore surrounding spaces. }
  TMemoryUserProvider = class(TInterfacedObject, IUserProvider, IPasswordRehasher)
  private
    FLock: TCriticalSection;
    { three parallel lists, one entry per user }
    FLogins: TStringList;          { normalised login }
    FIds: TStringList;
    FHashes: TStringList;
    function IndexOfId(const AUserId: TCString): Integer;
  public
    constructor Create;
    destructor Destroy; override;
    { Hashes APassword (slow on purpose). Raises EAuthError for a duplicate login or id. }
    procedure Add(const ALogin, AUserId, APassword: TCString);
    procedure AddHashed(const ALogin, AUserId, AHash: TCString);
    procedure Remove(const AUserId: TCString);
    function FindByLogin(const ALogin: TCString; out AUserId, APasswordHash: TCString): Boolean;
    function Exists(const AUserId: TCString): Boolean;
    procedure UpdatePasswordHash(const AUserId, ANewHash: TCString);
  end;

  { Counts failures per key (the login). Thread-safe. }
  TLoginThrottle = class
  private
    FLock: TCriticalSection;
    FItems: TStringList;           { key -> TThrottleEntry, sorted }
    FMaxAttempts: Integer;
    FWindowSeconds: Integer;
    function Normalise(const AKey: TCString): TCString;
    procedure SweepLocked;
  public
    constructor Create(AMaxAttempts: Integer = 5; AWindowSeconds: Integer = 900);
    destructor Destroy; override;
    { True while AKey has used up its attempts inside the window. }
    function Blocked(const AKey: TCString): Boolean;
    procedure Fail(const AKey: TCString);
    procedure Reset(const AKey: TCString);
    property MaxAttempts: Integer read FMaxAttempts write FMaxAttempts;
    property WindowSeconds: Integer read FWindowSeconds write FWindowSeconds;
  end;

  TCastaliaAuth = class
  private
    FProvider: IUserProvider;
    FThrottle: TLoginThrottle;
    FLoginPath: TCString;
    FProtected: TStringList;
    FAllowed: TStringList;
    FDummyLock: TCriticalSection;
    FDummyHash: TCString;
    function DummyHash: TCString;
    function IsGuarded(const APath: TCString): Boolean;
    function WantsHtml(Req: TCastaliaRequest): Boolean;
  public
    constructor Create(AProvider: IUserProvider);
    destructor Destroy; override;
    { Router.Use(Auth.Middleware), after Sessions.Middleware (and Csrf.Middleware). }
    procedure Middleware(Req: TCastaliaRequest; Res: TCastaliaResponse;
      var Proceed: Boolean);
    { Paths (and everything under them, PathIsUnder) that need a login. Protect('/')
      guards the whole site. Configure before the server starts. }
    procedure Protect(const APathPrefix: TCString);
    { Exceptions inside a protected area (a public sub-path). LoginPath is always one. }
    procedure Allow(const APathPrefix: TCString);

    function Attempt(Req: TCastaliaRequest; const ALogin, APassword: TCString): TAuthResult;
    procedure Logout(Req: TCastaliaRequest);
    { Id of the logged-in user, '' when nobody is. Reads the session only: the middleware
      is what re-checks that the user still exists, so on an unguarded route it can name
      a user that was deleted a moment ago. }
    function UserId(Req: TCastaliaRequest): TCString;
    function IsAuthenticated(Req: TCastaliaRequest): Boolean;
    { Where to go after logging in: the page that sent the visitor to the login form if
      it is a plain local path, else ADefault. Read once; it is forgotten afterwards. }
    function IntendedUrl(Req: TCastaliaRequest; const ADefault: TCString): TCString;

    { '' (the default) means 401 JSON for everybody and no redirects. }
    property LoginPath: TCString read FLoginPath write FLoginPath;
    property Throttle: TLoginThrottle read FThrottle;
  end;

{ A path that is safe to redirect to: one leading "/", then not "/" or "\" (that would
  be another host), no control characters, no backslash, not too long. }
function IsLocalPath(const APath: TCString): Boolean;

implementation

const
  MaxLoginLength = 254;
  MaxThrottleKeys = 5000;

function IsLocalPath(const APath: TCString): Boolean;
var
  I: Integer;
begin
  Result := False;
  if (Length(APath) < 1) or (Length(APath) > 2000) or (APath[1] <> '/') then Exit;
  if (Length(APath) > 1) and (APath[2] in ['/', '\']) then Exit;
  for I := 1 to Length(APath) do
    if (Ord(APath[I]) < 32) or (APath[I] = '\') or (Ord(APath[I]) = 127) then Exit;
  Result := True;
end;

function NormaliseLogin(const ALogin: TCString): TCString;
begin
  Result := LowerCase(Trim(ALogin));
end;

{ ---- memory user provider ---- }

constructor TMemoryUserProvider.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FLogins := TStringList.Create;
  FIds := TStringList.Create;
  FHashes := TStringList.Create;
end;

destructor TMemoryUserProvider.Destroy;
begin
  FHashes.Free;
  FIds.Free;
  FLogins.Free;
  FLock.Free;
  inherited Destroy;
end;

function TMemoryUserProvider.IndexOfId(const AUserId: TCString): Integer;
var
  I: Integer;
begin
  for I := 0 to FIds.Count - 1 do
    if FIds[I] = AUserId then
    begin
      Result := I;
      Exit;
    end;
  Result := -1;
end;

procedure TMemoryUserProvider.AddHashed(const ALogin, AUserId, AHash: TCString);
var
  Login: TCString;
  I: Integer;
begin
  Login := NormaliseLogin(ALogin);
  if (Login = '') or (AUserId = '') then
    raise EAuthError.Create('A user needs a login and an id');
  FLock.Enter;
  try
    for I := 0 to FLogins.Count - 1 do
      if FLogins[I] = Login then
        raise EAuthError.Create('Duplicate login "' + Login + '"');
    if IndexOfId(AUserId) >= 0 then
      raise EAuthError.Create('Duplicate user id "' + AUserId + '"');
    FLogins.Add(Login);
    FIds.Add(AUserId);
    FHashes.Add(AHash);
  finally
    FLock.Leave;
  end;
end;

procedure TMemoryUserProvider.Add(const ALogin, AUserId, APassword: TCString);
begin
  AddHashed(ALogin, AUserId, HashPassword(APassword));
end;

procedure TMemoryUserProvider.Remove(const AUserId: TCString);
var
  I: Integer;
begin
  FLock.Enter;
  try
    I := IndexOfId(AUserId);
    if I >= 0 then
    begin
      FLogins.Delete(I);
      FIds.Delete(I);
      FHashes.Delete(I);
    end;
  finally
    FLock.Leave;
  end;
end;

function TMemoryUserProvider.FindByLogin(const ALogin: TCString;
  out AUserId, APasswordHash: TCString): Boolean;
var
  Login: TCString;
  I: Integer;
begin
  Result := False;
  AUserId := '';
  APasswordHash := '';
  Login := NormaliseLogin(ALogin);
  FLock.Enter;
  try
    for I := 0 to FLogins.Count - 1 do
      if FLogins[I] = Login then
      begin
        AUserId := FIds[I];
        APasswordHash := FHashes[I];
        Result := True;
        Exit;
      end;
  finally
    FLock.Leave;
  end;
end;

function TMemoryUserProvider.Exists(const AUserId: TCString): Boolean;
begin
  FLock.Enter;
  try
    Result := IndexOfId(AUserId) >= 0;
  finally
    FLock.Leave;
  end;
end;

procedure TMemoryUserProvider.UpdatePasswordHash(const AUserId, ANewHash: TCString);
var
  I: Integer;
begin
  FLock.Enter;
  try
    I := IndexOfId(AUserId);
    if I >= 0 then FHashes[I] := ANewHash;
  finally
    FLock.Leave;
  end;
end;

{ ---- login throttle ---- }

type
  TThrottleEntry = class
    Count: Integer;
    Started: TDateTime;
  end;

constructor TLoginThrottle.Create(AMaxAttempts, AWindowSeconds: Integer);
begin
  inherited Create;
  if AMaxAttempts < 1 then AMaxAttempts := 5;
  if AWindowSeconds < 1 then AWindowSeconds := 900;
  FMaxAttempts := AMaxAttempts;
  FWindowSeconds := AWindowSeconds;
  FLock := TCriticalSection.Create;
  FItems := TStringList.Create;
  FItems.Sorted := True;
  FItems.CaseSensitive := True;
  FItems.Duplicates := dupError;
end;

destructor TLoginThrottle.Destroy;
var
  I: Integer;
begin
  for I := 0 to FItems.Count - 1 do
    FItems.Objects[I].Free;
  FItems.Free;
  FLock.Free;
  inherited Destroy;
end;

function TLoginThrottle.Normalise(const AKey: TCString): TCString;
begin
  Result := NormaliseLogin(AKey);
  if Length(Result) > MaxLoginLength then Result := Copy(Result, 1, MaxLoginLength);
end;

procedure TLoginThrottle.SweepLocked;
var
  I: Integer;
begin
  for I := FItems.Count - 1 downto 0 do
    if (Now - TThrottleEntry(FItems.Objects[I]).Started) * 86400 > FWindowSeconds then
    begin
      FItems.Objects[I].Free;
      FItems.Delete(I);
    end;
end;

function TLoginThrottle.Blocked(const AKey: TCString): Boolean;
var
  I: Integer;
  E: TThrottleEntry;
begin
  Result := False;
  FLock.Enter;
  try
    I := FItems.IndexOf(Normalise(AKey));
    if I < 0 then Exit;
    E := TThrottleEntry(FItems.Objects[I]);
    if (Now - E.Started) * 86400 > FWindowSeconds then
    begin
      E.Free;
      FItems.Delete(I);
      Exit;
    end;
    Result := E.Count >= FMaxAttempts;
  finally
    FLock.Leave;
  end;
end;

procedure TLoginThrottle.Fail(const AKey: TCString);
var
  I: Integer;
  Key: TCString;
  E: TThrottleEntry;
begin
  Key := Normalise(AKey);
  FLock.Enter;
  try
    I := FItems.IndexOf(Key);
    if I >= 0 then
    begin
      E := TThrottleEntry(FItems.Objects[I]);
      if (Now - E.Started) * 86400 > FWindowSeconds then
      begin
        E.Count := 0;                    { the old window is over: start a new one }
        E.Started := Now;
      end;
    end
    else
    begin
      { unknown logins are tracked too (otherwise the throttle would tell which exist),
        so bound the memory an attacker can make us spend }
      if FItems.Count >= MaxThrottleKeys then SweepLocked;
      if FItems.Count >= MaxThrottleKeys then Exit;
      E := TThrottleEntry.Create;
      E.Started := Now;
      FItems.AddObject(Key, E);
    end;
    Inc(E.Count);
  finally
    FLock.Leave;
  end;
end;

procedure TLoginThrottle.Reset(const AKey: TCString);
var
  I: Integer;
begin
  FLock.Enter;
  try
    I := FItems.IndexOf(Normalise(AKey));
    if I >= 0 then
    begin
      FItems.Objects[I].Free;
      FItems.Delete(I);
    end;
  finally
    FLock.Leave;
  end;
end;

{ ---- auth ---- }

constructor TCastaliaAuth.Create(AProvider: IUserProvider);
begin
  inherited Create;
  if AProvider = nil then
    raise EAuthError.Create('A user provider is required');
  FProvider := AProvider;
  FThrottle := TLoginThrottle.Create;
  FProtected := TStringList.Create;
  FAllowed := TStringList.Create;
  FDummyLock := TCriticalSection.Create;
end;

destructor TCastaliaAuth.Destroy;
begin
  FDummyLock.Free;
  FAllowed.Free;
  FProtected.Free;
  FThrottle.Free;
  inherited Destroy;
end;

procedure TCastaliaAuth.Protect(const APathPrefix: TCString);
begin
  if (APathPrefix = '') or (APathPrefix[1] <> '/') then
    raise EAuthError.Create('A protected path must start with "/"');
  FProtected.Add(APathPrefix);
end;

procedure TCastaliaAuth.Allow(const APathPrefix: TCString);
begin
  if (APathPrefix = '') or (APathPrefix[1] <> '/') then
    raise EAuthError.Create('An allowed path must start with "/"');
  FAllowed.Add(APathPrefix);
end;

function TCastaliaAuth.IsGuarded(const APath: TCString): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to FProtected.Count - 1 do
    if PathIsUnder(APath, FProtected[I]) then
    begin
      Result := True;
      Break;
    end;
  if not Result then Exit;
  if (FLoginPath <> '') and PathIsUnder(APath, FLoginPath) then
  begin
    Result := False;
    Exit;
  end;
  for I := 0 to FAllowed.Count - 1 do
    if PathIsUnder(APath, FAllowed[I]) then
    begin
      Result := False;
      Exit;
    end;
end;

function TCastaliaAuth.WantsHtml(Req: TCastaliaRequest): Boolean;
begin
  Result := Pos('text/html', LowerCase(Req.Header('Accept'))) > 0;
end;

{ Verified for logins that do not exist, so they cost what a wrong password costs. }
function TCastaliaAuth.DummyHash: TCString;
begin
  FDummyLock.Enter;
  try
    if FDummyHash = '' then
      FDummyHash := HashPassword(RandomHex(16));
    Result := FDummyHash;
  finally
    FDummyLock.Leave;
  end;
end;

function NeedSession(Req: TCastaliaRequest): TCastaliaSession;
begin
  Result := SessionOf(Req);
  if Result = nil then
    raise EAuthError.Create('Authentication needs the session middleware: add ' +
      'Router.Use(Sessions.Middleware) before Auth.Middleware');
end;

function TCastaliaAuth.Attempt(Req: TCastaliaRequest;
  const ALogin, APassword: TCString): TAuthResult;
var
  S: TCastaliaSession;
  Id, Hash: TCString;
  Rehasher: IPasswordRehasher;
  Found, Good: Boolean;
begin
  S := NeedSession(Req);
  if FThrottle.Blocked(ALogin) then
  begin
    Result := arThrottled;
    Exit;
  end;
  Id := '';
  Hash := '';
  Found := (ALogin <> '') and (Length(ALogin) <= MaxLoginLength) and
    FProvider.FindByLogin(ALogin, Id, Hash);
  if Found and (Id = '') then Found := False;      { a provider bug must not log anyone in }
  if Found then
    Good := VerifyPassword(APassword, Hash)
  else
  begin
    VerifyPassword(APassword, DummyHash);          { same cost, result ignored }
    Good := False;
  end;
  if not Good then
  begin
    FThrottle.Fail(ALogin);
    Result := arInvalid;
    Exit;
  end;
  FThrottle.Reset(ALogin);
  if PasswordNeedsRehash(Hash) and Supports(FProvider, IPasswordRehasher, Rehasher) then
    Rehasher.UpdatePasswordHash(Id, HashPassword(APassword));
  S.Regenerate;                                    { no session fixation }
  S.Forget(CsrfSessionKey);                        { the next page gets a fresh token }
  S.Put(AuthUserKey, Id);
  Result := arSuccess;
end;

procedure TCastaliaAuth.Logout(Req: TCastaliaRequest);
begin
  NeedSession(Req).Invalidate;
end;

function TCastaliaAuth.UserId(Req: TCastaliaRequest): TCString;
var
  S: TCastaliaSession;
begin
  S := SessionOf(Req);
  if S = nil then
    Result := ''
  else
    Result := S.Get(AuthUserKey);
end;

function TCastaliaAuth.IsAuthenticated(Req: TCastaliaRequest): Boolean;
begin
  Result := UserId(Req) <> '';
end;

function TCastaliaAuth.IntendedUrl(Req: TCastaliaRequest; const ADefault: TCString): TCString;
var
  S: TCastaliaSession;
begin
  S := NeedSession(Req);
  Result := S.Get(AuthIntendedKey);
  if Result <> '' then S.Forget(AuthIntendedKey);
  if not IsLocalPath(Result) then Result := ADefault;
end;

procedure TCastaliaAuth.Middleware(Req: TCastaliaRequest; Res: TCastaliaResponse;
  var Proceed: Boolean);
var
  S: TCastaliaSession;
  Id: TCString;
begin
  if not IsGuarded(Req.Path) then Exit;
  S := NeedSession(Req);
  Id := S.Get(AuthUserKey);
  if (Id <> '') and not FProvider.Exists(Id) then
  begin
    S.Invalidate;                                  { the user is gone: end that session }
    Id := '';
  end;
  if Id <> '' then Exit;

  Proceed := False;
  if (FLoginPath <> '') and WantsHtml(Req) then
  begin
    if ((Req.Method = 'GET') or (Req.Method = 'HEAD')) and IsLocalPath(Req.Path) then
      S.Put(AuthIntendedKey, Req.Path);
    Res.Redirect(FLoginPath, 303);
  end
  else
    Res.Error(401, 'Authentication required');
end;

end.
