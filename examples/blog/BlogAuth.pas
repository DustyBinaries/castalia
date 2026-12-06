unit BlogAuth;

{ Sign-in for the admin area: sessions, CSRF and a path guard on /admin (the same
  stack as the todo example). Install registers the middleware in the order that
  matters (sessions, csrf, auth), the session finisher, and:
    GET  /login    the form
    POST /login    Auth.Attempt; 303 to the wanted page, 401/429 re-show the form
    POST /logout   ends the session and goes back to the home page }

interface

uses
  SysUtils, CastaliaStrings, CastaliaHttp, CastaliaApp, CastaliaSession, CastaliaCsrf,
  CastaliaAuth, CastaliaGlassBead, BlogView;

type
  TBlogAuth = class
  private
    FCsrf: TCsrfProtection;
    FAuth: TCastaliaAuth;
    FView: IBlogView;
    procedure ShowForm(Req: TCastaliaRequest; Res: TCastaliaResponse;
      AStatus: Integer; const AMessage: TCString);
  public
    constructor Create(AProvider: IUserProvider);
    destructor Destroy; override;
    { The view service; set it before the first request. }
    procedure SetView(AView: IBlogView);
    procedure Install(App: TCastaliaApp; Sessions: TSessionManager);
    procedure LoginForm(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure LoginSubmit(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Logout(Req: TCastaliaRequest; Res: TCastaliaResponse);
    property Auth: TCastaliaAuth read FAuth;
    property Csrf: TCsrfProtection read FCsrf;
  end;

implementation

constructor TBlogAuth.Create(AProvider: IUserProvider);
begin
  inherited Create;
  FCsrf := TCsrfProtection.Create;
  FAuth := TCastaliaAuth.Create(AProvider);
  FAuth.LoginPath := '/login';
  FAuth.Protect('/admin');
end;

destructor TBlogAuth.Destroy;
begin
  FView := nil;
  FAuth.Free;
  FCsrf.Free;
  inherited;
end;

procedure TBlogAuth.SetView(AView: IBlogView);
begin
  FView := AView;
end;

procedure TBlogAuth.Install(App: TCastaliaApp; Sessions: TSessionManager);
begin
  App.Router.Use(Sessions.Middleware);
  App.Router.Use(FCsrf.Middleware);      { before Auth: the login form is protected too }
  App.Router.Use(FAuth.Middleware);
  App.AddFinisher(Sessions.Finish);
  App.Router.Get('/login', LoginForm);
  App.Router.Post('/login', LoginSubmit);
  App.Router.Post('/logout', Logout);
end;

procedure TBlogAuth.ShowForm(Req: TCastaliaRequest; Res: TCastaliaResponse;
  AStatus: Integer; const AMessage: TCString);
var
  Data: TGlassValue;
begin
  Data := TGlassValue.Create(gkMap);
  try
    Data.SetStr('error', AMessage);
    FView.Render(Req, Res, AStatus, 'login', Data);
  finally
    Data.Free;
  end;
end;

procedure TBlogAuth.LoginForm(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  if FAuth.IsAuthenticated(Req) then
    Res.Redirect('/admin')
  else
    ShowForm(Req, Res, 200, '');
end;

procedure TBlogAuth.LoginSubmit(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  case FAuth.Attempt(Req, Req.Form('user'), Req.Form('password')) of
    arSuccess:   Res.Redirect(FAuth.IntendedUrl(Req, '/admin'));
    arThrottled: ShowForm(Req, Res, 429, 'Too many attempts, try again later.');
  else
    ShowForm(Req, Res, 401, 'Wrong user or password.');
  end;
end;

procedure TBlogAuth.Logout(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  FAuth.Logout(Req);
  Res.Redirect('/');
end;

end.
