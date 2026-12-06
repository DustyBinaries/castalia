unit TestCastaliaSecurity;

{ Security review checks (docs/security.md): default response headers, Secure session
  cookies on TLS, header injection through redirects and error messages. }

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, TestFramework, CastaliaHttp, CastaliaApp, CastaliaSession;

type
  TTestSecurity = class(TTestCase)
  private
    FApp: TCastaliaApp;
    FSessions: TSessionManager;
    FStore: ISessionStore;
    procedure Plain(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Framed(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure UsesSession(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure BadRedirect(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure EchoError(Req: TCastaliaRequest; Res: TCastaliaResponse);
    function Call(const APath: string; ASecure: Boolean = False): TCastaliaResponse;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure DefaultHeadersAreSent;
    procedure AHandlerCanOverrideThem;
    procedure TheyCanBeSwitchedOff;
    procedure ContentSecurityPolicyIsOptIn;
    procedure ErrorResponsesGetThemToo;
    procedure SessionCookieIsSecureOnlyOverTls;
    procedure RedirectWithNewlineIsRefused;
    procedure ErrorMessageWithNewlineStaysInTheBody;
  end;

implementation

procedure TTestSecurity.SetUp;
begin
  FStore := TMemorySessionStore.Create(60);
  FSessions := TSessionManager.Create(FStore, 'k3y-k3y-k3y-k3y-k3y-k3y-k3y-k3y-0123');
  FApp := TCastaliaApp.Create(0);
  FApp.Router.Use(FSessions.Middleware);
  FApp.AddFinisher(FSessions.Finish);
  FApp.Router.Get('/plain', Plain);
  FApp.Router.Get('/framed', Framed);
  FApp.Router.Get('/session', UsesSession);
  FApp.Router.Get('/redirect', BadRedirect);
  FApp.Router.Get('/error', EchoError);
end;

procedure TTestSecurity.TearDown;
begin
  FApp.Free;
  FSessions.Free;
  FStore := nil;
end;

procedure TTestSecurity.Plain(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Text(200, 'hi');
end;

procedure TTestSecurity.Framed(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.SetHeader('X-Frame-Options', 'DENY');
  Res.Text(200, 'hi');
end;

procedure TTestSecurity.UsesSession(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  SessionOf(Req).Put('a', 'b');
  Res.Text(200, 'ok');
end;

procedure TTestSecurity.BadRedirect(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Redirect('/ok'#13#10'Set-Cookie: evil=1');
end;

procedure TTestSecurity.EchoError(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Error(400, 'bad'#13#10'Set-Cookie: evil=1');
end;

function TTestSecurity.Call(const APath: string; ASecure: Boolean): TCastaliaResponse;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('GET', APath);
  try
    Req.IsSecure := ASecure;
    Result := TCastaliaResponse.Create;
    FApp.Handle(Req, Result);
  finally
    Req.Free;
  end;
end;

procedure TTestSecurity.DefaultHeadersAreSent;
var
  R: TCastaliaResponse;
begin
  R := Call('/plain');
  try
    CheckEquals('nosniff', R.Header('X-Content-Type-Options'));
    CheckEquals('SAMEORIGIN', R.Header('X-Frame-Options'));
    CheckEquals('same-origin', R.Header('Referrer-Policy'));
    CheckEquals('', R.Header('Content-Security-Policy'));
  finally
    R.Free;
  end;
end;

procedure TTestSecurity.AHandlerCanOverrideThem;
var
  R: TCastaliaResponse;
begin
  R := Call('/framed');
  try
    CheckEquals('DENY', R.Header('X-Frame-Options'));
    CheckEquals('nosniff', R.Header('X-Content-Type-Options'));
  finally
    R.Free;
  end;
end;

procedure TTestSecurity.TheyCanBeSwitchedOff;
var
  R: TCastaliaResponse;
begin
  FApp.SecurityHeaders := False;
  R := Call('/plain');
  try
    CheckEquals('', R.Header('X-Frame-Options'));
    CheckEquals('', R.Header('X-Content-Type-Options'));
  finally
    R.Free;
  end;
end;

procedure TTestSecurity.ContentSecurityPolicyIsOptIn;
var
  R: TCastaliaResponse;
begin
  FApp.ContentSecurityPolicy := 'default-src ''self''';
  R := Call('/plain');
  try
    CheckEquals('default-src ''self''', R.Header('Content-Security-Policy'));
  finally
    R.Free;
  end;
end;

procedure TTestSecurity.ErrorResponsesGetThemToo;
var
  R: TCastaliaResponse;
begin
  R := Call('/nowhere');
  try
    CheckEquals(404, R.Status);
    CheckEquals('nosniff', R.Header('X-Content-Type-Options'));
  finally
    R.Free;
  end;
end;

procedure TTestSecurity.SessionCookieIsSecureOnlyOverTls;
var
  R: TCastaliaResponse;
  L: TStringList;
begin
  L := TStringList.Create;
  try
    R := Call('/session', False);
    try
      R.HeaderAll('Set-Cookie', L);
      CheckEquals(1, L.Count);
      Check(Pos('Secure', L[0]) = 0, 'plain http: ' + L[0]);
    finally
      R.Free;
    end;
    L.Clear;
    R := Call('/session', True);
    try
      R.HeaderAll('Set-Cookie', L);
      CheckEquals(1, L.Count);
      Check(Pos('; Secure', L[0]) > 0, 'tls: ' + L[0]);
      Check(Pos('HttpOnly', L[0]) > 0, L[0]);
    finally
      R.Free;
    end;
  finally
    L.Free;
  end;
end;

procedure TTestSecurity.RedirectWithNewlineIsRefused;
var
  R: TCastaliaResponse;
begin
  R := Call('/redirect');
  try
    CheckEquals(500, R.Status, 'the handler raised, the client gets a 500');
    CheckEquals('', R.Header('Set-Cookie'));
    CheckEquals('', R.Header('Location'));
  finally
    R.Free;
  end;
end;

procedure TTestSecurity.ErrorMessageWithNewlineStaysInTheBody;
var
  R: TCastaliaResponse;
begin
  R := Call('/error');
  try
    CheckEquals(400, R.Status);
    CheckEquals('', R.Header('Set-Cookie'));
  finally
    R.Free;
  end;
end;

initialization
  RegisterTest(TTestSecurity.Suite);

end.
