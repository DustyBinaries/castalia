unit TodoAuth;

{ Login for the todo app: the whole Phase 6 stack in one place.

    sessions  cookie + file store                 (CastaliaSession)
    csrf      token for every non-GET request     (CastaliaCsrf)
    auth      Protect('/') guards the whole site  (CastaliaAuth, CastaliaPassword)

  Install() registers the middleware in the order that matters (sessions, csrf, auth),
  the session finisher, and these routes (before the static files):
    GET  /login       the form (with the CSRF hidden field)
    POST /login       Auth.Attempt; 303 to the page that was wanted, 401/429 re-show the form
    POST /logout      ends the session
    GET  /api/csrf    the CSRF token as JSON, for the page's fetch() calls }

interface

uses
  SysUtils, CastaliaStrings, CastaliaHttp, CastaliaRouter, CastaliaApp,
  CastaliaSession, CastaliaCsrf, CastaliaAuth;

type
  TTodoAuth = class
  private
    FCsrf: TCsrfProtection;
    FAuth: TCastaliaAuth;
    procedure ShowForm(Req: TCastaliaRequest; Res: TCastaliaResponse;
      AStatus: Integer; const AMessage: TCString);
  public
    constructor Create(AProvider: IUserProvider);
    destructor Destroy; override;
    { Sessions stays owned by the caller. Call before App.Start, after the log middleware. }
    procedure Install(App: TCastaliaApp; Sessions: TSessionManager);
    procedure LoginForm(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure LoginSubmit(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Logout(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure CsrfToken(Req: TCastaliaRequest; Res: TCastaliaResponse);
    property Auth: TCastaliaAuth read FAuth;
    property Csrf: TCsrfProtection read FCsrf;
  end;

function HtmlEscape(const S: TCString): TCString;

implementation

function HtmlEscape(const S: TCString): TCString;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do
    case S[I] of
      '&': Result := Result + '&amp;';
      '<': Result := Result + '&lt;';
      '>': Result := Result + '&gt;';
      '"': Result := Result + '&quot;';
      '''': Result := Result + '&#39;';
    else
      Result := Result + S[I];
    end;
end;

constructor TTodoAuth.Create(AProvider: IUserProvider);
begin
  inherited Create;
  FCsrf := TCsrfProtection.Create;
  FAuth := TCastaliaAuth.Create(AProvider);
  FAuth.LoginPath := '/login';
  FAuth.Protect('/');          { the page, the API and the static files }
end;

destructor TTodoAuth.Destroy;
begin
  FAuth.Free;
  FCsrf.Free;
  inherited;
end;

procedure TTodoAuth.Install(App: TCastaliaApp; Sessions: TSessionManager);
begin
  App.Router.Use(Sessions.Middleware);
  App.Router.Use(FCsrf.Middleware);      { before Auth: the login form itself is protected }
  App.Router.Use(FAuth.Middleware);
  App.AddFinisher(Sessions.Finish);
  App.Router.Get('/login', LoginForm);
  App.Router.Post('/login', LoginSubmit);
  App.Router.Post('/logout', Logout);
  App.Router.Get('/api/csrf', CsrfToken);
end;

procedure TTodoAuth.ShowForm(Req: TCastaliaRequest; Res: TCastaliaResponse;
  AStatus: Integer; const AMessage: TCString);
var
  Msg: TCString;
begin
  Msg := '';
  if AMessage <> '' then Msg := '<p class="err">' + HtmlEscape(AMessage) + '</p>';
  Res.Status := AStatus;
  Res.ContentType := 'text/html; charset=utf-8';
  Res.SetHeader('Cache-Control', 'no-store');
  Res.Body :=
    '<!doctype html><meta charset="utf-8">' +
    '<meta name="viewport" content="width=device-width, initial-scale=1">' +
    '<title>Castalia TODO - sign in</title>' +
    '<style>body{font:16px system-ui,sans-serif;max-width:20rem;margin:3rem auto;padding:0 1rem}' +
    'label,input,button{display:block;width:100%;box-sizing:border-box}' +
    'input{padding:.4rem;margin:.2rem 0 .8rem}.err{color:#b00020}</style>' +
    '<h1>Sign in</h1>' + Msg +
    '<form method="post" action="/login">' + FCsrf.HiddenField(Req) +
    '<label for="u">User</label><input id="u" name="user" autocomplete="username" required autofocus>' +
    '<label for="p">Password</label><input id="p" name="password" type="password" ' +
    'autocomplete="current-password" required>' +
    '<button>Sign in</button></form>';
end;

procedure TTodoAuth.LoginForm(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  if FAuth.IsAuthenticated(Req) then
    Res.Redirect('/')
  else
    ShowForm(Req, Res, 200, '');
end;

procedure TTodoAuth.LoginSubmit(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  case FAuth.Attempt(Req, Req.Form('user'), Req.Form('password')) of
    arSuccess:   Res.Redirect(FAuth.IntendedUrl(Req, '/'));
    arThrottled: ShowForm(Req, Res, 429, 'Too many attempts, try again later.');
  else
    ShowForm(Req, Res, 401, 'Wrong user or password.');   { same text for unknown users }
  end;
end;

procedure TTodoAuth.Logout(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  FAuth.Logout(Req);
  Res.NoContent;
end;

procedure TTodoAuth.CsrfToken(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.SetHeader('Cache-Control', 'no-store');
  Res.Json(200, '{"token":"' + FCsrf.Token(Req) + '"}');   { hex: nothing to escape }
end;

end.
