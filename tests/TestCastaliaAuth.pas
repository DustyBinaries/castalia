unit TestCastaliaAuth;

{ Password hashing, form parsing/redirect, CSRF protection and authentication. }

{$I ..\src\Castalia.inc}

interface

uses
  Classes, Contnrs, SysUtils, IdCustomHTTPServer, TestFramework, CastaliaStrings, CastaliaCrypto,
  CastaliaHttp, CastaliaApp, CastaliaSession, CastaliaPassword, CastaliaCsrf,
  CastaliaAuth;

type
  TTestPassword = class(TTestCase)
  private
    FSavedIterations: Integer;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure Pbkdf2Rfc7914AndSha256Vectors;
    procedure Pbkdf2MultiBlockOutput;
    procedure Pbkdf2KeysAroundTheBlockSize;
    procedure Pbkdf2RejectsBadParameters;
    procedure HashHasTheDocumentedFormat;
    procedure VerifyRoundTrip;
    procedure WrongPasswordFails;
    procedure SaltsDiffer;
    procedure Utf8PasswordsWork;
    procedure EmptyPasswordIsRefused;
    procedure OverlongPasswordIsRefused;
    procedure MalformedStoredHashesNeverVerify;
    procedure AbsurdStoredIterationCountsAreRefused;
    procedure VerifyUsesTheStoredIterationCount;
    procedure NeedsRehashComparesIterations;
  end;

  TTestHttpExtras = class(TTestCase)
  published
    procedure FormDecodesPercentAndPlus;
    procedure FormFirstValueWinsAndNamesAreCaseSensitive;
    procedure FormIgnoresOtherContentTypes;
    procedure FormToleratesJunk;
    procedure IndyFormBodyIsReadFromFormParams;
    procedure IndyJsonBodyIsStillReadFromPostStream;
    procedure RedirectSetsStatusAndLocation;
    procedure RedirectRejectsHeaderInjection;
    procedure RedirectNeedsA3xxStatus;
    procedure PathIsUnderRespectsBoundaries;
    procedure IsLocalPathRejectsOtherHosts;
  end;

  { Simulates one browser: keeps the session cookie between requests. }
  TBrowserCase = class(TTestCase)
  private
    FResponses: TObjectList;
    function SetCookieValue(const ASetCookie: string): string;
  protected
    FApp: TCastaliaApp;
    FSessions: TSessionManager;
    FStore: ISessionStore;
    FJar: string;
    FSavedIterations: Integer;
    procedure SetUp; override;
    procedure TearDown; override;
    function Send(const AMethod, APath, ABody, AHeaders: string): TCastaliaResponse;
    function Get(const APath: string; const AHeaders: string = ''): TCastaliaResponse;
    function PostForm(const APath, ABody: string; const AHeaders: string = ''): TCastaliaResponse;
    function SessionIdInJar: string;
    function Field(const ABody, AName: string): string;
  end;

  TTestCsrf = class(TBrowserCase)
  private
    FCsrf: TCsrfProtection;
    FChanged: Integer;
    procedure HToken(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure HField(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure HRotate(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure HChange(Req: TCastaliaRequest; Res: TCastaliaResponse);
    function TokenNow: string;
    function Changed: Integer;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure SafeMethodsAreNeverBlocked;
    procedure PostWithoutASessionIs403AndSetsNoCookie;
    procedure PostWithoutATokenIs403;
    procedure ValidHeaderTokenPasses;
    procedure ValidFormFieldPasses;
    procedure WrongTokenIs403;
    procedure TokenOfAnotherSessionIs403;
    procedure PutPatchDeleteAreChecked;
    procedure TokenIsStableWithinASession;
    procedure TokensDifferBetweenSessions;
    procedure RotateIssuesANewToken;
    procedure HiddenFieldCarriesTheToken;
    procedure ExemptPathsSkipTheCheck;
    procedure ExemptMatchesWholeSegmentsOnly;
    procedure ForeignOriginIsRefusedEvenWithAToken;
    procedure NullOriginIsRefused;
    procedure SameOriginAndMissingOriginPass;
    procedure TrustedOriginPasses;
    procedure BadConfigurationRaises;
    procedure WithoutSessionMiddlewareItIsAnError;
  end;

  TBrokenProvider = class(TInterfacedObject, IUserProvider)
  public
    function FindByLogin(const ALogin: TCString; out AUserId, APasswordHash: TCString): Boolean;
    function Exists(const AUserId: TCString): Boolean;
  end;

  TTestAuth = class(TBrowserCase)
  private
    FUsers: TMemoryUserProvider;
    FProvider: IUserProvider;
    FCsrf: TCsrfProtection;
    FAuth: TCastaliaAuth;
    procedure HLoginPage(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure HLogin(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure HLogout(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure HPage(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure HMe(Req: TCastaliaRequest; Res: TCastaliaResponse);
    function Token: string;
    function Login(const ALogin, APassword: string): TCastaliaResponse;
    function LoginOk: TCastaliaResponse;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure GoodLoginSucceeds;
    procedure WrongPasswordAndUnknownLoginAreTheSameAnswer;
    procedure EmptyCredentialsFail;
    procedure LoginRegeneratesTheSessionId;
    procedure OldSessionIdIsUselessAfterLogin;
    procedure LoginRotatesTheCsrfToken;
    procedure LoginNeedsACsrfToken;
    procedure ThrottleBlocksAfterTooManyFailures;
    procedure ThrottleBlocksEvenTheRightPassword;
    procedure ThrottleIsPerLoginAndCaseInsensitive;
    procedure UnknownLoginsAreThrottledToo;
    procedure SuccessClearsTheFailureCount;
    procedure ThrottleWindowExpires;
    procedure GuardedPathWithoutLoginIs401ForApiClients;
    procedure GuardedPathRedirectsBrowsersToTheLoginPage;
    procedure IntendedUrlIsRememberedAndUsedOnce;
    procedure PostsAreNotRememberedAsIntended;
    procedure ForeignLookingIntendedUrlIsNeverUsed;
    procedure LoginPageAndAllowedPathsAreOpen;
    procedure ProtectMatchesWholeSegmentsOnly;
    procedure LoggedInUserReachesGuardedPaths;
    procedure LogoutEndsTheSession;
    procedure DeletedUserIsLoggedOutAtOnce;
    procedure WeakHashesAreUpgradedOnLogin;
    procedure ProviderReturningAnEmptyIdNeverLogsIn;
    procedure AttemptWithoutSessionMiddlewareIsAnError;
    procedure ProtectRejectsRelativePaths;
    procedure MemoryProviderRules;
  end;

implementation

const
  TestKey = 'a-test-signing-key-of-32-bytes!!';
  Site = 'site.test';

{ ---- password ---- }

procedure TTestPassword.SetUp;
begin
  FSavedIterations := PasswordIterations;
  PasswordIterations := 1000;              { fast; the format and logic do not change }
end;

procedure TTestPassword.TearDown;
begin
  PasswordIterations := FSavedIterations;
end;

procedure TTestPassword.Pbkdf2Rfc7914AndSha256Vectors;
begin
  { expected values computed with Python's hashlib.pbkdf2_hmac }
  CheckEquals('120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
    ToHex(Pbkdf2Sha256('password', 'salt', 1, 32)));
  CheckEquals('ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43',
    ToHex(Pbkdf2Sha256('password', 'salt', 2, 32)));
  CheckEquals('c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a',
    ToHex(Pbkdf2Sha256('password', 'salt', 4096, 32)));
end;

procedure TTestPassword.Pbkdf2MultiBlockOutput;
begin
  { RFC 7914 section 11 (dkLen 64 = two blocks) and a 40-byte output with long inputs }
  CheckEquals('55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc' +
    '49ca9cccf179b645991664b39d77ef317c71b845b1e30bd509112041d3a19783',
    ToHex(Pbkdf2Sha256('passwd', 'salt', 1, 64)));
  CheckEquals('348c89dbcbd32b2f32d814b8116e84cf2b17347ebc1800181c4e2a1fb8dd53e1' +
    'c635518c7dac47e9',
    ToHex(Pbkdf2Sha256('passwordPASSWORDpassword',
      'saltSALTsaltSALTsaltSALTsaltSALTsalt', 4096, 40)));
end;

procedure TTestPassword.Pbkdf2KeysAroundTheBlockSize;
begin
  { HMAC pads a key up to 64 bytes and hashes a longer one first: both edges and the
    long path, checked against Python's hashlib.pbkdf2_hmac }
  CheckEquals('f8a04d441cbf044fcfcc492ce74e7b1cef6fdeaf4526d687edbc819f0300855f',
    ToHex(Pbkdf2Sha256(StringOfChar('a', 64), 'salt', 3, 32)), '64 bytes');
  CheckEquals('4afd8eda1227ba57eff25d7df2a645bc0759ef0054192865b075c70a5c7a4a4e',
    ToHex(Pbkdf2Sha256(StringOfChar('a', 65), 'salt', 3, 32)), '65 bytes');
  CheckEquals('338c89a22703aed3e2d593f2febdd48122aedc8ee805d48b5aa2a6b2c2d3db60',
    ToHex(Pbkdf2Sha256(StringOfChar('a', 100), 'salt', 3, 32)), '100 bytes');
end;

procedure TTestPassword.Pbkdf2RejectsBadParameters;
var
  Raised: Boolean;
begin
  Raised := False;
  try
    Pbkdf2Sha256('a', 'b', 0, 32);
  except
    on ECryptoError do Raised := True;
  end;
  Check(Raised, 'zero iterations');
  Raised := False;
  try
    Pbkdf2Sha256('a', 'b', 1, 0);
  except
    on ECryptoError do Raised := True;
  end;
  Check(Raised, 'zero length');
end;

procedure TTestPassword.HashHasTheDocumentedFormat;
var
  H: string;
begin
  H := HashPassword('secret');
  CheckEquals('pbkdf2-sha256$1000$', Copy(H, 1, 19));
  { scheme$iterations$32 hex salt$64 hex hash }
  CheckEquals(19 + 32 + 1 + 64, Length(H));
end;

procedure TTestPassword.VerifyRoundTrip;
begin
  Check(VerifyPassword('correct horse battery staple',
    HashPassword('correct horse battery staple')));
end;

procedure TTestPassword.WrongPasswordFails;
var
  H: string;
begin
  H := HashPassword('secret');
  Check(not VerifyPassword('Secret', H), 'case differs');
  Check(not VerifyPassword('secret ', H), 'trailing space is part of the password');
  Check(not VerifyPassword('secre', H));
end;

procedure TTestPassword.SaltsDiffer;
begin
  Check(HashPassword('same') <> HashPassword('same'));
end;

procedure TTestPassword.Utf8PasswordsWork;
var
  P, H: string;
begin
  P := 'senha-a' + #$C3#$A7 + #$C3#$A3 + 'o-' + #$E2#$82#$AC;      { UTF-8 bytes }
  H := HashPassword(P);
  Check(VerifyPassword(P, H));
  Check(not VerifyPassword('senha-acao-E', H));
end;

procedure TTestPassword.EmptyPasswordIsRefused;
var
  Raised: Boolean;
begin
  Raised := False;
  try
    HashPassword('');
  except
    on ECryptoError do Raised := True;
  end;
  Check(Raised, 'hashing an empty password');
  Check(not VerifyPassword('', HashPassword('x')), 'verifying an empty password');
end;

procedure TTestPassword.OverlongPasswordIsRefused;
var
  Long, H: string;
  Raised: Boolean;
begin
  Long := StringOfChar('a', MaxPasswordBytes);
  H := HashPassword(Long);                               { exactly at the limit is fine }
  Check(VerifyPassword(Long, H));
  Raised := False;
  try
    HashPassword(Long + 'a');
  except
    on ECryptoError do Raised := True;
  end;
  Check(Raised, 'hashing one byte over the limit');
  Check(not VerifyPassword(Long + 'a', H), 'verifying one byte over the limit');
end;

procedure TTestPassword.MalformedStoredHashesNeverVerify;
var
  Good, Salt, Hash: string;
begin
  Good := HashPassword('pw');
  Salt := Copy(Good, 20, 32);
  Hash := Copy(Good, 53, 64);
  Check(VerifyPassword('pw', Good), 'sanity');
  Check(not VerifyPassword('pw', ''));
  Check(not VerifyPassword('pw', 'pw'));
  Check(not VerifyPassword('pw', 'pbkdf2-sha256'));
  Check(not VerifyPassword('pw', 'pbkdf2-sha256$1000$' + Salt));
  Check(not VerifyPassword('pw', 'pbkdf2-sha1$1000$' + Salt + '$' + Hash), 'other scheme');
  Check(not VerifyPassword('pw', 'pbkdf2-sha256$abc$' + Salt + '$' + Hash), 'iterations not a number');
  Check(not VerifyPassword('pw', 'pbkdf2-sha256$$' + Salt + '$' + Hash), 'no iterations');
  Check(not VerifyPassword('pw', 'pbkdf2-sha256$1000$' + Salt + '$' + Copy(Hash, 1, 62)), 'short hash');
  Check(not VerifyPassword('pw', 'pbkdf2-sha256$1000$' + Salt + '$' + Hash + '00'), 'long hash');
  Check(not VerifyPassword('pw', 'pbkdf2-sha256$1000$' + Salt + '$' + UpperCase(Hash)), 'uppercase hex');
  Check(not VerifyPassword('pw', 'pbkdf2-sha256$1000$zz' + Copy(Salt, 3, 30) + '$' + Hash), 'bad hex');
  Check(not VerifyPassword('pw', 'pbkdf2-sha256$1000$' + Copy(Salt, 1, 8) + '$' + Hash), 'salt too short');
  Check(not VerifyPassword('pw', Good + '$extra'), 'extra part ends up in the hash');
end;

procedure TTestPassword.AbsurdStoredIterationCountsAreRefused;
var
  Good, Salt, Hash: string;
begin
  Good := HashPassword('pw');
  Salt := Copy(Good, 20, 32);
  Hash := Copy(Good, 53, 64);
  { too weak, too heavy (a hostile row must not stall a thread), or overflowing }
  Check(not VerifyPassword('pw', 'pbkdf2-sha256$999$' + Salt + '$' + Hash));
  Check(not VerifyPassword('pw', 'pbkdf2-sha256$10000001$' + Salt + '$' + Hash));
  Check(not VerifyPassword('pw', 'pbkdf2-sha256$99999999$' + Salt + '$' + Hash));
  Check(not VerifyPassword('pw', 'pbkdf2-sha256$999999999999$' + Salt + '$' + Hash));
end;

procedure TTestPassword.VerifyUsesTheStoredIterationCount;
var
  H: string;
begin
  H := HashPassword('pw');                    { 1000 }
  PasswordIterations := 5000;                 { raising the bar must not break old hashes }
  Check(VerifyPassword('pw', H));
end;

procedure TTestPassword.NeedsRehashComparesIterations;
var
  H: string;
begin
  H := HashPassword('pw');                    { 1000 }
  Check(not PasswordNeedsRehash(H), 'same cost');
  PasswordIterations := 2000;
  Check(PasswordNeedsRehash(H), 'weaker than the current cost');
  PasswordIterations := 500 + 500;
  Check(not PasswordNeedsRehash(H));
  Check(PasswordNeedsRehash('garbage'), 'foreign hashes are replaced');
  Check(PasswordNeedsRehash(''), 'empty');
end;

{ ---- form / redirect / paths ---- }

const
  FormType = 'Content-Type=application/x-www-form-urlencoded';

procedure TTestHttpExtras.FormDecodesPercentAndPlus;
var
  R: TCastaliaRequest;
begin
  R := TCastaliaRequest.Create('POST', '/x', 'name=Ana+Maria&mail=ana%40example.com&e=&x=1%2B1',
    FormType);
  try
    CheckEquals('Ana Maria', R.Form('name'));
    CheckEquals('ana@example.com', R.Form('mail'));
    CheckEquals('', R.Form('e', 'default'), 'present but empty is not the default');
    CheckEquals('1+1', R.Form('x'), 'an encoded plus stays a plus');
    CheckEquals('dflt', R.Form('missing', 'dflt'));
  finally
    R.Free;
  end;
end;

procedure TTestHttpExtras.FormFirstValueWinsAndNamesAreCaseSensitive;
var
  R: TCastaliaRequest;
begin
  R := TCastaliaRequest.Create('POST', '/x', 'a=1&a=2&A=3', FormType);
  try
    CheckEquals('1', R.Form('a'));
    CheckEquals('3', R.Form('A'));
  finally
    R.Free;
  end;
end;

procedure TTestHttpExtras.FormIgnoresOtherContentTypes;
var
  R: TCastaliaRequest;
begin
  R := TCastaliaRequest.Create('POST', '/x', 'a=1', 'Content-Type=application/json');
  try
    CheckEquals('', R.Form('a'));
  finally
    R.Free;
  end;
  R := TCastaliaRequest.Create('POST', '/x', 'a=1');
  try
    CheckEquals('none', R.Form('a', 'none'));
  finally
    R.Free;
  end;
  R := TCastaliaRequest.Create('POST', '/x', 'a=1', FormType + '; charset=UTF-8');
  try
    CheckEquals('1', R.Form('a'), 'parameters after the type are fine');
  finally
    R.Free;
  end;
end;

procedure TTestHttpExtras.FormToleratesJunk;
var
  R: TCastaliaRequest;
begin
  R := TCastaliaRequest.Create('POST', '/x', '&&a&=v&b=%zz&c=%&d==', FormType);
  try
    CheckEquals('', R.Form('a', 'x'), 'a bare name has an empty value');
    CheckEquals('v', R.Form('', 'x'), 'an empty name is addressable but harmless');
    CheckEquals('=', R.Form('d'), 'only the first = separates');
  finally
    R.Free;
  end;
end;

procedure TTestHttpExtras.IndyFormBodyIsReadFromFormParams;
var
  Info: TIdHTTPRequestInfo;
  R: TCastaliaRequest;
begin
  { Indy consumes a urlencoded body into FormParams and frees PostStream: Req.Body and
    Req.Form must still see it (found with a live server; the in-memory constructor
    cannot show this) }
  Info := TIdHTTPRequestInfo.Create(nil);
  try
    Info.RawHeaders.Add('Content-Type: application/x-www-form-urlencoded');
    Info.FormParams := 'login=ana&password=secret+pass&_token=abc%40';
    R := TCastaliaRequest.Create(Info);
    try
      CheckEquals('login=ana&password=secret+pass&_token=abc%40', R.Body);
      CheckEquals('ana', R.Form('login'));
      CheckEquals('secret pass', R.Form('password'));
      CheckEquals('abc@', R.Form('_token'));
    finally
      R.Free;
    end;
  finally
    Info.Free;
  end;
end;

procedure TTestHttpExtras.IndyJsonBodyIsStillReadFromPostStream;
var
  Info: TIdHTTPRequestInfo;
  Stream: TMemoryStream;
  R: TCastaliaRequest;
  Json: string;
begin
  Json := '{"name":"Ana"}';
  Info := TIdHTTPRequestInfo.Create(nil);
  try
    Info.RawHeaders.Add('Content-Type: application/json');
    Stream := TMemoryStream.Create;
    Stream.WriteBuffer(Json[1], Length(Json));
    Info.PostStream := Stream;                 { the request info owns and frees it }
    R := TCastaliaRequest.Create(Info);
    try
      CheckEquals(Json, R.Body);
      CheckEquals('', R.Form('name'), 'not a form');
    finally
      R.Free;
    end;
  finally
    Info.Free;
  end;
end;

procedure TTestHttpExtras.RedirectSetsStatusAndLocation;
var
  R: TCastaliaResponse;
begin
  R := TCastaliaResponse.Create;
  try
    R.Json(200, '{"x":1}');
    R.Redirect('/login');
    CheckEquals(303, R.Status);
    CheckEquals('/login', R.Header('Location'));
    CheckEquals('', R.Body, 'a previous body is dropped');
    R.Redirect('/moved', 301);
    CheckEquals(301, R.Status);
    CheckEquals('/moved', R.Header('Location'), 'replaces, never duplicates');
  finally
    R.Free;
  end;
end;

procedure TTestHttpExtras.RedirectRejectsHeaderInjection;
var
  R: TCastaliaResponse;
  Raised: Boolean;
begin
  R := TCastaliaResponse.Create;
  try
    Raised := False;
    try
      R.Redirect('/ok'#13#10'Set-Cookie: evil=1');
    except
      on Exception do Raised := True;
    end;
    Check(Raised);
    CheckEquals('', R.Header('Set-Cookie'));
  finally
    R.Free;
  end;
end;

procedure TTestHttpExtras.RedirectNeedsA3xxStatus;
var
  R: TCastaliaResponse;
  Raised: Boolean;
begin
  R := TCastaliaResponse.Create;
  try
    Raised := False;
    try
      R.Redirect('/x', 200);
    except
      on Exception do Raised := True;
    end;
    Check(Raised);
  finally
    R.Free;
  end;
end;

procedure TTestHttpExtras.PathIsUnderRespectsBoundaries;
begin
  Check(PathIsUnder('/admin', '/admin'));
  Check(PathIsUnder('/admin/users', '/admin'));
  Check(PathIsUnder('/admin/users', '/admin/'), 'a trailing slash on the prefix is ignored');
  Check(not PathIsUnder('/administrator', '/admin'));
  Check(not PathIsUnder('/adm', '/admin'));
  Check(not PathIsUnder('/Admin', '/admin'), 'case-sensitive like the router');
  Check(PathIsUnder('/anything', '/'));
  Check(PathIsUnder('/anything', ''));
  Check(PathIsUnder('/', '/'));
end;

procedure TTestHttpExtras.IsLocalPathRejectsOtherHosts;
begin
  Check(IsLocalPath('/'));
  Check(IsLocalPath('/admin/page'));
  Check(IsLocalPath('/a?b=c#d'));
  Check(not IsLocalPath(''));
  Check(not IsLocalPath('admin'));
  Check(not IsLocalPath('//evil.example/x'), 'protocol-relative URL');
  Check(not IsLocalPath('/\evil.example'), 'browsers treat \ as /');
  Check(not IsLocalPath('/a\b'));
  Check(not IsLocalPath('http://evil.example'));
  Check(not IsLocalPath('/a'#13#10'Set-Cookie: x'));
  Check(not IsLocalPath('/a'#0'b'));
  Check(not IsLocalPath('/' + StringOfChar('a', 2000)));
end;

{ ---- browser simulation ---- }

procedure TBrowserCase.SetUp;
begin
  FSavedIterations := PasswordIterations;
  PasswordIterations := 1000;
  FResponses := TObjectList.Create(True);
  FStore := TMemorySessionStore.Create(60);
  FSessions := TSessionManager.Create(FStore, TestKey);
  FApp := TCastaliaApp.Create(0);
  FApp.Router.Use(FSessions.Middleware);
  FApp.AddFinisher(FSessions.Finish);
  FJar := '';
end;

procedure TBrowserCase.TearDown;
begin
  FApp.Free;
  FSessions.Free;
  FResponses.Free;
  PasswordIterations := FSavedIterations;
end;

function TBrowserCase.SetCookieValue(const ASetCookie: string): string;
var
  P: Integer;
begin
  Result := Copy(ASetCookie, Pos('=', ASetCookie) + 1, MaxInt);
  P := Pos(';', Result);
  if P > 0 then Result := Copy(Result, 1, P - 1);
end;

function TBrowserCase.Send(const AMethod, APath, ABody, AHeaders: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
  Headers: string;
  Cookies: TStringList;
  I: Integer;
begin
  Headers := AHeaders;
  if FJar <> '' then
  begin
    if Headers <> '' then Headers := Headers + '|';
    Headers := Headers + 'Cookie=' + FSessions.CookieName + '=' + UrlEncode(FJar);
  end;
  Req := TCastaliaRequest.Create(AMethod, APath, ABody, Headers, '');
  Result := TCastaliaResponse.Create;
  FResponses.Add(Result);
  try
    FApp.Handle(Req, Result);
  finally
    Req.Free;
  end;
  Cookies := TStringList.Create;
  try
    Result.HeaderAll('Set-Cookie', Cookies);
    for I := 0 to Cookies.Count - 1 do
      if Pos(FSessions.CookieName + '=', Cookies[I]) = 1 then
        if Pos('Max-Age=0', Cookies[I]) > 0 then
          FJar := ''
        else
          FJar := UrlDecode(SetCookieValue(Cookies[I]));
  finally
    Cookies.Free;
  end;
end;

function TBrowserCase.Get(const APath, AHeaders: string): TCastaliaResponse;
begin
  Result := Send('GET', APath, '', AHeaders);
end;

function TBrowserCase.PostForm(const APath, ABody, AHeaders: string): TCastaliaResponse;
var
  H: string;
begin
  H := FormType;
  if AHeaders <> '' then H := H + '|' + AHeaders;
  Result := Send('POST', APath, ABody, H);
end;

function TBrowserCase.SessionIdInJar: string;
begin
  Result := Copy(FJar, 1, Pos('.', FJar) - 1);
end;

function TBrowserCase.Field(const ABody, AName: string): string;
var
  P, E: Integer;
begin
  Result := '';
  P := Pos('"' + AName + '":"', ABody);
  if P = 0 then Exit;
  P := P + Length(AName) + 4;
  E := P;
  while (E <= Length(ABody)) and (ABody[E] <> '"') do Inc(E);
  Result := Copy(ABody, P, E - P);
end;

{ ---- CSRF ---- }

procedure TTestCsrf.SetUp;
begin
  inherited SetUp;
  FCsrf := TCsrfProtection.Create;
  FChanged := 0;
  FApp.Router.Use(FCsrf.Middleware);
  FApp.Router.Get('/token', HToken);
  FApp.Router.Get('/field', HField);
  FApp.Router.Get('/rotate', HRotate);
  FApp.Router.Post('/change', HChange);
  FApp.Router.Put('/change', HChange);
  FApp.Router.Patch('/change', HChange);
  FApp.Router.Delete('/change', HChange);
  FApp.Router.Post('/api/change', HChange);
  FApp.Router.Post('/apiary/change', HChange);
end;

procedure TTestCsrf.TearDown;
begin
  FCsrf.Free;
  inherited TearDown;
end;

procedure TTestCsrf.HToken(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Json(200, '{"token":"' + FCsrf.Token(Req) + '"}');
end;

procedure TTestCsrf.HField(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Json(200, '{"html":"' + StringReplace(FCsrf.HiddenField(Req), '"', '\"', [rfReplaceAll]) + '"}');
end;

procedure TTestCsrf.HRotate(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  FCsrf.Rotate(Req);
  Res.Json(200, '{"ok":true}');
end;

procedure TTestCsrf.HChange(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Inc(FChanged);
  Res.Json(200, '{"changed":true}');
end;

function TTestCsrf.TokenNow: string;
begin
  Result := Field(Get('/token').Body, 'token');
end;

function TTestCsrf.Changed: Integer;
begin
  Result := FChanged;
end;

procedure TTestCsrf.SafeMethodsAreNeverBlocked;
var
  R: TCastaliaResponse;
begin
  R := Get('/token');
  CheckEquals(200, R.Status);
  R := Send('HEAD', '/token', '', '');
  CheckEquals(200, R.Status);
  R := Send('OPTIONS', '/nowhere', '', '');
  CheckEquals(404, R.Status, 'the router answers; CSRF did not interfere');
end;

procedure TTestCsrf.PostWithoutASessionIs403AndSetsNoCookie;
var
  R: TCastaliaResponse;
begin
  R := PostForm('/change', 'x=1');
  CheckEquals(403, R.Status);
  CheckEquals(0, Changed, 'the handler must not run');
  CheckEquals('', R.Header('Set-Cookie'), 'a rejected request must not create a session');
end;

procedure TTestCsrf.PostWithoutATokenIs403;
begin
  TokenNow;                                          { a session with a token exists }
  CheckEquals(403, PostForm('/change', 'x=1').Status);
  CheckEquals(0, Changed);
end;

procedure TTestCsrf.ValidHeaderTokenPasses;
var
  T: string;
begin
  T := TokenNow;
  CheckEquals(200, Send('POST', '/change', '{"a":1}',
    'Content-Type=application/json|X-CSRF-Token=' + T).Status);
  CheckEquals(1, Changed);
end;

procedure TTestCsrf.ValidFormFieldPasses;
var
  T: string;
begin
  T := TokenNow;
  CheckEquals(200, PostForm('/change', 'x=1&_token=' + T).Status);
  CheckEquals(1, Changed);
end;

procedure TTestCsrf.WrongTokenIs403;
var
  T, Wrong: string;
begin
  T := TokenNow;
  Wrong := Copy(T, 1, Length(T) - 1) + 'x';
  CheckEquals(403, PostForm('/change', '_token=' + Wrong).Status, 'one char off');
  CheckEquals(403, PostForm('/change', '_token=').Status, 'empty');
  CheckEquals(403, PostForm('/change', '_token=' + T + T).Status, 'longer');
  CheckEquals(403, PostForm('/change', '_token=' + Copy(T, 1, 10)).Status, 'prefix');
  CheckEquals(403, Send('POST', '/change', '', 'X-CSRF-Token=' + Wrong).Status);
  CheckEquals(0, Changed);
end;

procedure TTestCsrf.TokenOfAnotherSessionIs403;
var
  Mine, Theirs: string;
begin
  Theirs := TokenNow;                                { another browser's token }
  FJar := '';
  Mine := TokenNow;
  Check(Mine <> Theirs);
  CheckEquals(403, PostForm('/change', '_token=' + Theirs).Status);
  CheckEquals(200, PostForm('/change', '_token=' + Mine).Status);
end;

procedure TTestCsrf.PutPatchDeleteAreChecked;
var
  T: string;
begin
  T := TokenNow;
  CheckEquals(403, Send('PUT', '/change', '', '').Status);
  CheckEquals(403, Send('PATCH', '/change', '', '').Status);
  CheckEquals(403, Send('DELETE', '/change', '', '').Status);
  CheckEquals(200, Send('PUT', '/change', '', 'X-CSRF-Token=' + T).Status);
  CheckEquals(200, Send('PATCH', '/change', '', 'X-CSRF-Token=' + T).Status);
  CheckEquals(200, Send('DELETE', '/change', '', 'X-CSRF-Token=' + T).Status);
end;

procedure TTestCsrf.TokenIsStableWithinASession;
begin
  CheckEquals(TokenNow, TokenNow);
  CheckEquals(64, Length(TokenNow), '256 bits as hex');
end;

procedure TTestCsrf.TokensDifferBetweenSessions;
var
  A, B: string;
begin
  A := TokenNow;
  FJar := '';
  B := TokenNow;
  Check(A <> B);
end;

procedure TTestCsrf.RotateIssuesANewToken;
var
  Old: string;
begin
  Old := TokenNow;
  Get('/rotate');
  Check(TokenNow <> Old);
  CheckEquals(403, PostForm('/change', '_token=' + Old).Status, 'the old token is dead');
end;

procedure TTestCsrf.HiddenFieldCarriesTheToken;
var
  Html, T: string;
begin
  Html := Get('/field').Body;
  T := TokenNow;
  Check(Pos('type=\"hidden\"', Html) > 0, Html);
  Check(Pos('name=\"_token\"', Html) > 0, Html);
  Check(Pos('value=\"' + T + '\"', Html) > 0, Html);
end;

procedure TTestCsrf.ExemptPathsSkipTheCheck;
begin
  FCsrf.Exempt('/api');
  CheckEquals(200, PostForm('/api/change', 'x=1').Status);
  CheckEquals(1, Changed);
end;

procedure TTestCsrf.ExemptMatchesWholeSegmentsOnly;
begin
  FCsrf.Exempt('/api');
  CheckEquals(403, PostForm('/apiary/change', 'x=1').Status);
  CheckEquals(0, Changed);
end;

procedure TTestCsrf.ForeignOriginIsRefusedEvenWithAToken;
var
  T: string;
begin
  T := TokenNow;
  CheckEquals(403, PostForm('/change', '_token=' + T,
    'Host=' + Site + '|Origin=http://evil.example').Status);
  CheckEquals(403, PostForm('/change', '_token=' + T,
    'Host=' + Site + '|Origin=http://' + Site + '.evil.example').Status, 'look-alike');
  CheckEquals(403, PostForm('/change', '_token=' + T, 'Origin=http://' + Site).Status,
    'no Host to compare with');
  CheckEquals(0, Changed);
end;

procedure TTestCsrf.NullOriginIsRefused;
var
  T: string;
begin
  T := TokenNow;
  CheckEquals(403, PostForm('/change', '_token=' + T, 'Host=' + Site + '|Origin=null').Status);
end;

procedure TTestCsrf.SameOriginAndMissingOriginPass;
var
  T: string;
begin
  T := TokenNow;
  CheckEquals(200, PostForm('/change', '_token=' + T,
    'Host=' + Site + '|Origin=http://' + Site).Status, 'http');
  CheckEquals(200, PostForm('/change', '_token=' + T,
    'Host=' + Site + '|Origin=https://' + Site).Status, 'https (TLS ends at a proxy)');
  CheckEquals(200, PostForm('/change', '_token=' + T,
    'Host=' + Site + ':8080|Origin=http://' + UpperCase(Site) + ':8080').Status, 'port, case');
  CheckEquals(200, PostForm('/change', '_token=' + T).Status, 'no Origin header');
end;

procedure TTestCsrf.TrustedOriginPasses;
var
  T: string;
begin
  FCsrf.TrustOrigin('https://app.example.com');
  T := TokenNow;
  CheckEquals(200, PostForm('/change', '_token=' + T,
    'Host=' + Site + '|Origin=https://app.example.com').Status);
  CheckEquals(403, PostForm('/change', '_token=' + T,
    'Host=' + Site + '|Origin=https://other.example.com').Status);
  { a trusted origin still needs the token }
  CheckEquals(403, PostForm('/change', 'x=1',
    'Host=' + Site + '|Origin=https://app.example.com').Status);
end;

procedure TTestCsrf.BadConfigurationRaises;
var
  Raised: Boolean;
begin
  Raised := False;
  try FCsrf.Exempt('api'); except on ECsrfError do Raised := True; end;
  Check(Raised, 'exempt path without a slash');
  Raised := False;
  try FCsrf.TrustOrigin('app.example.com'); except on ECsrfError do Raised := True; end;
  Check(Raised, 'origin without a scheme');
  Raised := False;
  try FCsrf.TrustOrigin('https://app.example.com/'); except on ECsrfError do Raised := True; end;
  Check(Raised, 'origin with a trailing slash');
end;

procedure TTestCsrf.WithoutSessionMiddlewareItIsAnError;
var
  App: TCastaliaApp;
  Csrf: TCsrfProtection;
  Req: TCastaliaRequest;
  Res: TCastaliaResponse;
begin
  App := TCastaliaApp.Create(0);
  Csrf := TCsrfProtection.Create;
  try
    App.Router.Use(Csrf.Middleware);
    App.Router.Post('/change', HChange);
    Req := TCastaliaRequest.Create('POST', '/change', 'x=1', FormType);
    Res := TCastaliaResponse.Create;
    try
      App.Handle(Req, Res);
      CheckEquals(500, Res.Status, 'a misconfiguration must fail closed, not open');
      CheckEquals(0, Changed);
    finally
      Res.Free;
      Req.Free;
    end;
  finally
    Csrf.Free;
    App.Free;
  end;
end;

{ ---- auth ---- }

function TBrokenProvider.FindByLogin(const ALogin: TCString;
  out AUserId, APasswordHash: TCString): Boolean;
begin
  AUserId := '';                                     { the bug under test }
  APasswordHash := HashPassword('secret');
  Result := True;
end;

function TBrokenProvider.Exists(const AUserId: TCString): Boolean;
begin
  Result := True;
end;

procedure TTestAuth.SetUp;
begin
  inherited SetUp;
  FUsers := TMemoryUserProvider.Create;
  FProvider := FUsers;
  FUsers.Add('ana@example.com', '1', 'secret pass');
  FUsers.Add('bob@example.com', '2', 'another one');
  FCsrf := TCsrfProtection.Create;
  FAuth := TCastaliaAuth.Create(FProvider);
  FAuth.LoginPath := '/login';
  FAuth.Protect('/admin');
  FAuth.Allow('/admin/public');
  FApp.Router.Use(FCsrf.Middleware);
  FApp.Router.Use(FAuth.Middleware);
  FApp.Router.Get('/login', HLoginPage);
  FApp.Router.Post('/login', HLogin);
  FApp.Router.Post('/logout', HLogout);
  FApp.Router.Get('/admin/page', HPage);
  FApp.Router.Get('/admin/public/info', HPage);
  FApp.Router.Get('/administrator', HPage);
  FApp.Router.Post('/admin/post', HPage);
  FApp.Router.Get('/me', HMe);
end;

procedure TTestAuth.TearDown;
begin
  FAuth.Free;
  FCsrf.Free;
  FProvider := nil;
  FUsers := nil;
  inherited TearDown;
end;

procedure TTestAuth.HLoginPage(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Json(200, '{"token":"' + FCsrf.Token(Req) + '"}');
end;

procedure TTestAuth.HLogin(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  case FAuth.Attempt(Req, Req.Form('login'), Req.Form('password')) of
    arSuccess:
      Res.Json(200, '{"ok":true,"next":"' + FAuth.IntendedUrl(Req, '/home') + '"}');
    arThrottled:
      Res.Error(429, 'Too many attempts');
  else
    Res.Error(401, 'Wrong login or password');
  end;
end;

procedure TTestAuth.HLogout(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  FAuth.Logout(Req);
  Res.Json(200, '{"ok":true}');
end;

procedure TTestAuth.HPage(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Json(200, '{"user":"' + FAuth.UserId(Req) + '"}');
end;

procedure TTestAuth.HMe(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  if FAuth.IsAuthenticated(Req) then
    Res.Json(200, '{"user":"' + FAuth.UserId(Req) + '","auth":"yes"}')
  else
    Res.Json(200, '{"user":"","auth":"no"}');
end;

function TTestAuth.Token: string;
begin
  Result := Field(Get('/login').Body, 'token');
end;

function TTestAuth.Login(const ALogin, APassword: string): TCastaliaResponse;
begin
  Result := PostForm('/login', 'login=' + UrlEncode(ALogin) + '&password=' +
    UrlEncode(APassword) + '&_token=' + Token);
end;

function TTestAuth.LoginOk: TCastaliaResponse;
begin
  Result := Login('ana@example.com', 'secret pass');
end;

procedure TTestAuth.GoodLoginSucceeds;
var
  R: TCastaliaResponse;
begin
  R := LoginOk;
  CheckEquals(200, R.Status, R.Body);
  CheckEquals('1', Field(Get('/me').Body, 'user'));
  Check(Pos('"auth":"yes"', Get('/me').Body) > 0, 'IsAuthenticated');
end;

procedure TTestAuth.WrongPasswordAndUnknownLoginAreTheSameAnswer;
var
  A, B: TCastaliaResponse;
begin
  A := Login('ana@example.com', 'wrong');
  B := Login('nobody@example.com', 'wrong');
  CheckEquals(401, A.Status);
  CheckEquals(401, B.Status);
  CheckEquals(A.Body, B.Body, 'the message must not reveal whether the login exists');
  CheckEquals('', Field(Get('/me').Body, 'user'));
end;

procedure TTestAuth.EmptyCredentialsFail;
begin
  CheckEquals(401, Login('', 'secret pass').Status);
  CheckEquals(401, Login('ana@example.com', '').Status);
  CheckEquals(401, Login('', '').Status);
  CheckEquals(401, Login(StringOfChar('a', 300), 'x').Status, 'overlong login');
end;

procedure TTestAuth.LoginRegeneratesTheSessionId;
var
  Before: string;
begin
  Token;                                             { the visitor already has a session }
  Before := SessionIdInJar;
  Check(Before <> '');
  CheckEquals(200, PostForm('/login', 'login=ana%40example.com&password=' +
    UrlEncode('secret pass') + '&_token=' + Field(Get('/login').Body, 'token')).Status);
  Check(SessionIdInJar <> '');
  Check(SessionIdInJar <> Before, 'the id must change at login (session fixation)');
end;

procedure TTestAuth.OldSessionIdIsUselessAfterLogin;
var
  OldJar: string;
  R: TCastaliaResponse;
begin
  Token;
  OldJar := FJar;                                    { what an attacker could have planted }
  LoginOk;
  CheckEquals('1', Field(Get('/me').Body, 'user'));
  FJar := OldJar;
  R := Get('/admin/page', 'Accept=application/json');
  CheckEquals(401, R.Status);
end;

procedure TTestAuth.LoginRotatesTheCsrfToken;
var
  Before, After: string;
begin
  Before := Token;
  LoginOk;
  After := Token;
  Check(After <> Before, 'a token seen before login must not survive it');
end;

procedure TTestAuth.LoginNeedsACsrfToken;
begin
  Token;
  CheckEquals(403, PostForm('/login', 'login=ana%40example.com&password=' +
    UrlEncode('secret pass')).Status, 'login CSRF is real');
  CheckEquals('', Field(Get('/me').Body, 'user'));
end;

procedure TTestAuth.ThrottleBlocksAfterTooManyFailures;
var
  I: Integer;
begin
  for I := 1 to 5 do
    CheckEquals(401, Login('ana@example.com', 'wrong' + IntToStr(I)).Status);
  CheckEquals(429, Login('ana@example.com', 'wrong again').Status);
end;

procedure TTestAuth.ThrottleBlocksEvenTheRightPassword;
var
  I: Integer;
begin
  for I := 1 to 5 do Login('ana@example.com', 'wrong');
  CheckEquals(429, LoginOk.Status, 'otherwise the throttle would be bypassed by guessing');
  CheckEquals('', Field(Get('/me').Body, 'user'));
end;

procedure TTestAuth.ThrottleIsPerLoginAndCaseInsensitive;
var
  I: Integer;
begin
  for I := 1 to 5 do Login('ana@example.com', 'wrong');
  CheckEquals(429, Login('  ANA@Example.com ', 'secret pass').Status, 'same login, other spelling');
  CheckEquals(200, Login('bob@example.com', 'another one').Status, 'other users are unaffected');
end;

procedure TTestAuth.UnknownLoginsAreThrottledToo;
var
  I: Integer;
begin
  for I := 1 to 5 do Login('ghost@example.com', 'x');
  CheckEquals(429, Login('ghost@example.com', 'x').Status,
    'otherwise the throttle would reveal which logins exist');
end;

procedure TTestAuth.SuccessClearsTheFailureCount;
var
  I: Integer;
begin
  for I := 1 to 4 do Login('ana@example.com', 'wrong');
  CheckEquals(200, LoginOk.Status);
  Send('POST', '/logout', '', 'X-CSRF-Token=' + Token);
  for I := 1 to 4 do
    CheckEquals(401, Login('ana@example.com', 'wrong').Status);
  CheckEquals(200, LoginOk.Status, 'four more failures are fine after a success');
end;

procedure TTestAuth.ThrottleWindowExpires;
var
  T: TLoginThrottle;
begin
  T := TLoginThrottle.Create(2, 1);
  try
    T.Fail('x');
    T.Fail('x');
    Check(T.Blocked('x'));
    Sleep(1300);
    Check(not T.Blocked('x'), 'the window is over');
    T.Fail('x');
    Check(not T.Blocked('x'), 'a new window starts from zero');
    T.Reset('x');
    T.Fail('x');
    T.Fail('x');
    Check(T.Blocked('x'));
    T.Reset('x');
    Check(not T.Blocked('x'));
  finally
    T.Free;
  end;
end;

procedure TTestAuth.GuardedPathWithoutLoginIs401ForApiClients;
var
  R: TCastaliaResponse;
begin
  R := Get('/admin/page', 'Accept=application/json');
  CheckEquals(401, R.Status);
  CheckEquals('', R.Header('Location'));
  R := Get('/admin/page');
  CheckEquals(401, R.Status, 'no Accept header: not a browser, so no redirect');
end;

procedure TTestAuth.GuardedPathRedirectsBrowsersToTheLoginPage;
var
  R: TCastaliaResponse;
begin
  R := Get('/admin/page', 'Accept=text/html,application/xhtml+xml');
  CheckEquals(303, R.Status);
  CheckEquals('/login', R.Header('Location'));
end;

procedure TTestAuth.IntendedUrlIsRememberedAndUsedOnce;
var
  R: TCastaliaResponse;
begin
  Get('/admin/page', 'Accept=text/html');
  R := LoginOk;
  CheckEquals('/admin/page', Field(R.Body, 'next'));
  Send('POST', '/logout', '', 'X-CSRF-Token=' + Token);
  R := LoginOk;
  CheckEquals('/home', Field(R.Body, 'next'), 'used once: now the default');
end;

procedure TTestAuth.PostsAreNotRememberedAsIntended;
var
  R: TCastaliaResponse;
begin
  Token;
  PostForm('/admin/post', 'x=1&_token=' + Field(Get('/login').Body, 'token'),
    'Accept=text/html');
  R := LoginOk;
  CheckEquals('/home', Field(R.Body, 'next'), 'the default, not /admin/post');
end;

procedure TTestAuth.ForeignLookingIntendedUrlIsNeverUsed;
var
  S: TCastaliaSession;
  Req: TCastaliaRequest;
begin
  { even if a bad value got into the session, IntendedUrl must not return it }
  Req := TCastaliaRequest.Create('GET', '/x');
  try
    Req.Session := TCastaliaSession.Create(FStore, '');
    S := SessionOf(Req);
    S.Put(AuthIntendedKey, '//evil.example/phish');
    CheckEquals('/home', FAuth.IntendedUrl(Req, '/home'));
    S.Put(AuthIntendedKey, 'http://evil.example');
    CheckEquals('/home', FAuth.IntendedUrl(Req, '/home'));
    S.Put(AuthIntendedKey, '/fine/page');
    CheckEquals('/fine/page', FAuth.IntendedUrl(Req, '/home'));
    CheckEquals('/home', FAuth.IntendedUrl(Req, '/home'), 'read once');
  finally
    Req.Free;
  end;
end;

procedure TTestAuth.LoginPageAndAllowedPathsAreOpen;
begin
  CheckEquals(200, Get('/login').Status);
  CheckEquals(200, Get('/admin/public/info').Status, 'Allow() exception inside a guarded area');
  CheckEquals(200, Get('/me').Status, 'unguarded');
end;

procedure TTestAuth.ProtectMatchesWholeSegmentsOnly;
begin
  CheckEquals(200, Get('/administrator').Status, '/admin must not cover /administrator');
  CheckEquals(401, Get('/admin/page', 'Accept=application/json').Status);
end;

procedure TTestAuth.LoggedInUserReachesGuardedPaths;
var
  R: TCastaliaResponse;
begin
  LoginOk;
  R := Get('/admin/page', 'Accept=application/json');
  CheckEquals(200, R.Status);
  CheckEquals('1', Field(R.Body, 'user'));
end;

procedure TTestAuth.LogoutEndsTheSession;
var
  OldJar: string;
begin
  LoginOk;
  OldJar := FJar;
  CheckEquals(200, Send('POST', '/logout', '', 'X-CSRF-Token=' + Token).Status);
  CheckEquals('', FJar, 'the cookie is dropped');
  CheckEquals(401, Get('/admin/page', 'Accept=application/json').Status);
  { a copy of the old cookie (stolen, or kept by a browser) must not work either }
  FJar := OldJar;
  CheckEquals(401, Get('/admin/page', 'Accept=application/json').Status);
end;

procedure TTestAuth.DeletedUserIsLoggedOutAtOnce;
begin
  LoginOk;
  CheckEquals(200, Get('/admin/page', 'Accept=application/json').Status);
  FUsers.Remove('1');
  CheckEquals(401, Get('/admin/page', 'Accept=application/json').Status);
  CheckEquals('', Field(Get('/me').Body, 'user'), 'the session was ended, not just refused');
end;

procedure TTestAuth.WeakHashesAreUpgradedOnLogin;
var
  Id, Hash: string;
begin
  FUsers.Add('old@example.com', '9', 'old password');     { hashed at 1000 }
  PasswordIterations := 2000;
  CheckEquals(200, Login('old@example.com', 'old password').Status);
  FUsers.FindByLogin('old@example.com', Id, Hash);
  CheckEquals('pbkdf2-sha256$2000$', Copy(Hash, 1, 19), 'upgraded');
  Check(VerifyPassword('old password', Hash), 'still the same password');
  CheckEquals(401, Login('old@example.com', 'wrong').Status);
  FUsers.FindByLogin('old@example.com', Id, Hash);
  CheckEquals('pbkdf2-sha256$2000$', Copy(Hash, 1, 19), 'a failed login changes nothing');
end;

procedure TTestAuth.ProviderReturningAnEmptyIdNeverLogsIn;
var
  Auth: TCastaliaAuth;
  Req: TCastaliaRequest;
begin
  Auth := TCastaliaAuth.Create(TBrokenProvider.Create);
  try
    Req := TCastaliaRequest.Create('POST', '/login');
    try
      Req.Session := TCastaliaSession.Create(FStore, '');
      Check(Auth.Attempt(Req, 'anyone', 'secret') = arInvalid);
      CheckEquals('', Auth.UserId(Req));
    finally
      Req.Free;
    end;
  finally
    Auth.Free;
  end;
end;

procedure TTestAuth.AttemptWithoutSessionMiddlewareIsAnError;
var
  Req: TCastaliaRequest;
  Raised: Boolean;
begin
  Req := TCastaliaRequest.Create('POST', '/login');
  try
    Raised := False;
    try
      FAuth.Attempt(Req, 'ana@example.com', 'secret pass');
    except
      on EAuthError do Raised := True;
    end;
    Check(Raised);
    CheckEquals('', FAuth.UserId(Req), 'UserId is just empty without a session');
    Check(not FAuth.IsAuthenticated(Req));
  finally
    Req.Free;
  end;
end;

procedure TTestAuth.ProtectRejectsRelativePaths;
var
  Raised: Boolean;
begin
  Raised := False;
  try FAuth.Protect('admin'); except on EAuthError do Raised := True; end;
  Check(Raised);
  Raised := False;
  try FAuth.Allow(''); except on EAuthError do Raised := True; end;
  Check(Raised);
end;

procedure TTestAuth.MemoryProviderRules;
var
  Raised: Boolean;
  Id, Hash: string;
begin
  Raised := False;
  try FUsers.Add('ANA@example.com', '77', 'x'); except on EAuthError do Raised := True; end;
  Check(Raised, 'logins are unique ignoring case');
  Raised := False;
  try FUsers.Add('new@example.com', '1', 'x'); except on EAuthError do Raised := True; end;
  Check(Raised, 'ids are unique');
  Raised := False;
  try FUsers.Add('', '5', 'x'); except on EAuthError do Raised := True; end;
  Check(Raised, 'login required');
  Check(FUsers.FindByLogin('  Ana@EXAMPLE.com', Id, Hash));
  CheckEquals('1', Id);
  Check(FUsers.Exists('2'));
  FUsers.Remove('2');
  Check(not FUsers.Exists('2'));
  Check(not FUsers.FindByLogin('bob@example.com', Id, Hash));
end;

initialization
  RegisterTest(TTestPassword.Suite);
  RegisterTest(TTestHttpExtras.Suite);
  RegisterTest(TTestCsrf.Suite);
  RegisterTest(TTestAuth.Suite);

end.
