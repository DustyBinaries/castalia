unit CastaliaCsrf;

{$I Castalia.inc}

{ CSRF protection (ROADMAP phase 6).

      Csrf := TCsrfProtection.Create;
      Csrf.Exempt('/api');                    // endpoints that use another credential
      App.Router.Use(Sessions.Middleware);    // the session first ...
      App.Router.Use(Csrf.Middleware);        // ... then CSRF, before the auth guard
      ...
      Html := '<form method="post">' + Csrf.HiddenField(Req) + ...    // in a page
      Token := Csrf.Token(Req);               // for a <meta> tag / a fetch() header

  The problem: a browser attaches your session cookie to ANY request to your site, also
  to one fired by a form on another site. SameSite=Lax cookies (the default here) already
  stop most of that, but not everything (old browsers, same-site subdomains, GET-with-
  side-effects mistakes), so every state-changing request must also prove it came from a
  page of yours.

  How it works
    - Each session gets a random 256-bit token, created the first time a page asks for it
      (Token / HiddenField) and kept in the session. Another site can neither read it
      (same-origin policy) nor guess it.
    - GET, HEAD, OPTIONS and TRACE pass untouched: they must never change anything.
      Every other method must send the token back, either in the X-CSRF-Token header
      (fetch/XHR) or in the "_token" field of an application/x-www-form-urlencoded body
      (plain forms). It is compared in constant time with the session's token.
    - Defence in depth: when the browser sends an Origin header it must be this site
      (the Host header) or a TrustOrigin entry; "null" never passes.
    - A request without a session, or with a missing/wrong token, gets 403 and the
      handler never runs. A failed check never creates a session.
    - Logging in or out rotates the token (TCastaliaAuth does it), so a token seen
      before a login is useless afterwards.

  What it does NOT do
    - It does not protect endpoints you Exempt: do that only for routes that are
      authenticated by something a browser does not send by itself (an API key header,
      a bearer token), never for cookie-authenticated routes.
    - JSON bodies are not searched for the token: send the header.
    - The token is the same for the whole session (no per-request masking). Do not put it
      in a URL or a log; keep it in hidden fields, a meta tag, or a header.
    - It is not a substitute for XSS protection: a script running in your page can read
      the token. }

interface

uses
  Classes, SysUtils, CastaliaStrings, CastaliaCrypto, CastaliaHttp, CastaliaSession;

const
  { Session key holding the token; TCastaliaAuth forgets it on login. }
  CsrfSessionKey = 'csrf.token';

type
  ECsrfError = class(Exception);

  TCsrfProtection = class
  private
    FExempt: TStringList;
    FTrusted: TStringList;
    FHeaderName: TCString;
    FFieldName: TCString;
    function IsSafeMethod(const AMethod: TCString): Boolean;
    function OriginAllowed(Req: TCastaliaRequest): Boolean;
    function Submitted(Req: TCastaliaRequest): TCString;
  public
    constructor Create;
    destructor Destroy; override;
    { Router.Use(Csrf.Middleware), after Sessions.Middleware. }
    procedure Middleware(Req: TCastaliaRequest; Res: TCastaliaResponse;
      var Proceed: Boolean);
    { Skips the check for this path and everything under it (PathIsUnder). Configure
      before the server starts. }
    procedure Exempt(const APathPrefix: TCString);
    { Accepts requests whose Origin header is exactly this origin ('https://app.example.com'),
      for a front end served from another site. Configure before the server starts. }
    procedure TrustOrigin(const AOrigin: TCString);
    { The session's token, created on first use. Needs the session middleware. }
    function Token(Req: TCastaliaRequest): TCString;
    { '<input type="hidden" name="_token" value="...">' for hand-written forms. }
    function HiddenField(Req: TCastaliaRequest): TCString;
    { Drops the session's token; the next Token call makes a new one. }
    procedure Rotate(Req: TCastaliaRequest);
    { True when the request is allowed (safe method, exempt path, or valid token and
      origin). The middleware uses this; handlers can call it for custom flows. }
    function Check(Req: TCastaliaRequest): Boolean;
    property HeaderName: TCString read FHeaderName write FHeaderName;
    property FieldName: TCString read FFieldName write FFieldName;
  end;

implementation

function NeedSession(Req: TCastaliaRequest): TCastaliaSession;
begin
  Result := SessionOf(Req);
  if Result = nil then
    raise ECsrfError.Create('CSRF protection needs the session middleware: add ' +
      'Router.Use(Sessions.Middleware) before Router.Use(Csrf.Middleware)');
end;

constructor TCsrfProtection.Create;
begin
  inherited Create;
  FExempt := TStringList.Create;
  FTrusted := TStringList.Create;
  FHeaderName := 'X-CSRF-Token';
  FFieldName := '_token';
end;

destructor TCsrfProtection.Destroy;
begin
  FTrusted.Free;
  FExempt.Free;
  inherited Destroy;
end;

procedure TCsrfProtection.Exempt(const APathPrefix: TCString);
begin
  if (APathPrefix = '') or (APathPrefix[1] <> '/') then
    raise ECsrfError.Create('An exempt path must start with "/"');
  FExempt.Add(APathPrefix);
end;

procedure TCsrfProtection.TrustOrigin(const AOrigin: TCString);
begin
  if (Pos('://', AOrigin) = 0) or (AOrigin[Length(AOrigin)] = '/') then
    raise ECsrfError.Create('A trusted origin looks like "https://host[:port]" (no path)');
  FTrusted.Add(LowerCase(AOrigin));
end;

function TCsrfProtection.IsSafeMethod(const AMethod: TCString): Boolean;
begin
  Result := (AMethod = 'GET') or (AMethod = 'HEAD') or (AMethod = 'OPTIONS') or
    (AMethod = 'TRACE');
end;

function TCsrfProtection.OriginAllowed(Req: TCastaliaRequest): Boolean;
var
  Origin, Host: TCString;
  P: Integer;
begin
  Origin := Trim(Req.Header('Origin'));
  if Origin = '' then
  begin
    Result := True;          { not sent (old browsers, non-browser clients): the token decides }
    Exit;
  end;
  Origin := LowerCase(Origin);
  if FTrusted.IndexOf(Origin) >= 0 then
  begin
    Result := True;
    Exit;
  end;
  P := Pos('://', Origin);
  if P = 0 then
  begin
    Result := False;         { "null" and anything unparseable }
    Exit;
  end;
  Host := LowerCase(Trim(Req.Header('Host')));
  Result := (Host <> '') and (Copy(Origin, P + 3, MaxInt) = Host);
end;

function TCsrfProtection.Submitted(Req: TCastaliaRequest): TCString;
begin
  Result := Trim(Req.Header(FHeaderName));
  if Result = '' then Result := Req.Form(FFieldName);
end;

function TCsrfProtection.Check(Req: TCastaliaRequest): Boolean;
var
  I: Integer;
  S: TCastaliaSession;
  Expected, Got: TCString;
begin
  Result := True;
  if IsSafeMethod(Req.Method) then Exit;
  for I := 0 to FExempt.Count - 1 do
    if PathIsUnder(Req.Path, FExempt[I]) then Exit;
  Result := False;
  S := NeedSession(Req);
  if not OriginAllowed(Req) then Exit;
  Got := Submitted(Req);
  if Got = '' then Exit;
  Expected := S.Get(CsrfSessionKey);       { '' when this session never had a token }
  if Expected = '' then Exit;
  Result := SecureEquals(Expected, Got);
end;

procedure TCsrfProtection.Middleware(Req: TCastaliaRequest; Res: TCastaliaResponse;
  var Proceed: Boolean);
begin
  if not Check(Req) then
  begin
    Res.Error(403, 'CSRF token missing or invalid');
    Proceed := False;
  end;
end;

function TCsrfProtection.Token(Req: TCastaliaRequest): TCString;
var
  S: TCastaliaSession;
begin
  S := NeedSession(Req);
  Result := S.Get(CsrfSessionKey);
  if Result = '' then
  begin
    Result := RandomHex(32);
    S.Put(CsrfSessionKey, Result);
  end;
end;

function TCsrfProtection.HiddenField(Req: TCastaliaRequest): TCString;
begin
  { the token is hex and the field name is ours, so there is nothing to HTML-escape }
  Result := '<input type="hidden" name="' + FFieldName + '" value="' + Token(Req) + '">';
end;

procedure TCsrfProtection.Rotate(Req: TCastaliaRequest);
begin
  NeedSession(Req).Forget(CsrfSessionKey);
end;

end.
