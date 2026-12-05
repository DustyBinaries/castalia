unit TodoAuth;

{ Login for the todo app: the whole Phase 6 stack in one place (the pages are Glass Bead views).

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
  CastaliaSession, CastaliaCsrf, CastaliaAuth, CastaliaGlassBead;

type
  TTodoAuth = class
  private
    FCsrf: TCsrfProtection;
    FAuth: TCastaliaAuth;
    FViews: TGlassEngine;
    procedure ShowForm(Req: TCastaliaRequest; Res: TCastaliaResponse;
      AStatus: Integer; const AMessage: TCString);
  public
    { AViews (not owned) finds the login page and the layout. }
    constructor Create(AProvider: IUserProvider; AViews: TGlassEngine);
    destructor Destroy; override;
    { Sessions stays owned by the caller. Call before App.Start, after the log middleware. }
    procedure Install(App: TCastaliaApp; Sessions: TSessionManager);
    procedure LoginForm(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure LoginSubmit(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Logout(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure CsrfToken(Req: TCastaliaRequest; Res: TCastaliaResponse);
    (* Renders a view as the response. AData (not freed) gets "csrf" (the token, for a
      meta tag) and "csrf_field" (a ready hidden input: print it with the raw output tag). *)
    procedure RenderView(Req: TCastaliaRequest; Res: TCastaliaResponse;
      AStatus: Integer; const AView: TCString; AData: TGlassValue);
    property Auth: TCastaliaAuth read FAuth;
    property Csrf: TCsrfProtection read FCsrf;
  end;

implementation

constructor TTodoAuth.Create(AProvider: IUserProvider; AViews: TGlassEngine);
begin
  inherited Create;
  FViews := AViews;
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

procedure TTodoAuth.RenderView(Req: TCastaliaRequest; Res: TCastaliaResponse;
  AStatus: Integer; const AView: TCString; AData: TGlassValue);
begin
  AData.SetStr('csrf', FCsrf.Token(Req));
  AData.SetStr('csrf_field', FCsrf.HiddenField(Req));
  Res.Status := AStatus;
  Res.ContentType := 'text/html; charset=utf-8';
  Res.SetHeader('Cache-Control', 'no-store');       { pages carry a session token }
  Res.Body := FViews.Render(AView, AData);
end;

procedure TTodoAuth.ShowForm(Req: TCastaliaRequest; Res: TCastaliaResponse;
  AStatus: Integer; const AMessage: TCString);
var
  Data: TGlassValue;
begin
  Data := TGlassValue.Create(gkMap);
  try
    Data.SetStr('error', AMessage);
    RenderView(Req, Res, AStatus, 'login', Data);
  finally
    Data.Free;
  end;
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
