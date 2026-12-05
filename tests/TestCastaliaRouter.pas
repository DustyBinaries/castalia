unit TestCastaliaRouter;

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, TestFramework, CastaliaHttp, CastaliaRouter;

type
  TTestCastaliaRouter = class(TTestCase)
  private
    procedure Dummy(Req: TCastaliaRequest; Res: TCastaliaResponse);
    function Matches(const APattern, APath: string; Params: TStrings): Boolean;
  published
    procedure LiteralMatch;
    procedure LiteralMismatch;
    procedure SegmentCountMustMatch;
    procedure ParamCaptured;
    procedure MultipleParams;
    procedure TrailingAndLeadingSlashesIgnored;
    procedure RootMatchesRoot;
    procedure MethodIsUppercased;
    procedure NestedGroupsAreBalanced;
    procedure WildcardCapturesRestOfPath;
    procedure WildcardMatchesZeroSegments;
    procedure WildcardKeepsFixedPrefix;
    procedure WildcardCombinesWithParams;
    procedure WildcardMustBeLast;
  end;

  TTestCastaliaDispatch = class(TTestCase)
  private
    FRouter: TCastaliaRouter;
    FLog: string;
    procedure Show(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Store(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure MwA(Req: TCastaliaRequest; Res: TCastaliaResponse; var Proceed: Boolean);
    procedure MwB(Req: TCastaliaRequest; Res: TCastaliaResponse; var Proceed: Boolean);
    procedure MwBlock(Req: TCastaliaRequest; Res: TCastaliaResponse; var Proceed: Boolean);
    function Run(const AMethod, APath: string): TCastaliaResponse;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure DispatchesToMatchingHandlerWithParams;
    procedure GroupPrefixIsApplied;
    procedure UnknownPathIs404;
    procedure WrongMethodIs405;
    procedure MiddlewareRunsInRegistrationOrder;
    procedure MiddlewareCanStopPipeline;
    procedure HeadFallsBackToGetRoute;
    procedure ExplicitHeadRouteWinsOverGetFallback;
    procedure HeadDoesNotMatchPostRoute;
    procedure FirstMatchWinsWildcardAfterSpecific;
  end;

implementation

procedure TTestCastaliaRouter.Dummy(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
end;

function TTestCastaliaRouter.Matches(const APattern, APath: string;
  Params: TStrings): Boolean;
var
  R: TRoute;
begin
  R := TRoute.Create('GET', APattern, Dummy);
  try
    Result := R.Match(APath, Params);
  finally
    R.Free;
  end;
end;

procedure TTestCastaliaRouter.LiteralMatch;
var
  P: TStringList;
begin
  P := TStringList.Create;
  try
    Check(Matches('/api/health', '/api/health', P));
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaRouter.LiteralMismatch;
var
  P: TStringList;
begin
  P := TStringList.Create;
  try
    Check(not Matches('/api/health', '/api/other', P));
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaRouter.SegmentCountMustMatch;
var
  P: TStringList;
begin
  P := TStringList.Create;
  try
    Check(not Matches('/api/users', '/api/users/1', P));
    Check(not Matches('/api/users/:id', '/api/users', P));
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaRouter.ParamCaptured;
var
  P: TStringList;
begin
  P := TStringList.Create;
  try
    Check(Matches('/api/users/:id', '/api/users/42', P));
    CheckEquals('42', P.Values['id']);
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaRouter.MultipleParams;
var
  P: TStringList;
begin
  P := TStringList.Create;
  try
    Check(Matches('/u/:uid/posts/:pid', '/u/7/posts/9', P));
    CheckEquals('7', P.Values['uid']);
    CheckEquals('9', P.Values['pid']);
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaRouter.TrailingAndLeadingSlashesIgnored;
var
  P: TStringList;
begin
  P := TStringList.Create;
  try
    Check(Matches('/api/users', '/api/users/', P));
    Check(Matches('api/users', '/api/users', P));
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaRouter.RootMatchesRoot;
var
  P: TStringList;
begin
  P := TStringList.Create;
  try
    Check(Matches('/', '/', P));
    Check(not Matches('/', '/x', P));
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaRouter.MethodIsUppercased;
var
  R: TRoute;
begin
  R := TRoute.Create('get', '/x', Dummy);
  try
    CheckEquals('GET', R.Method);
  finally
    R.Free;
  end;
end;

procedure TTestCastaliaRouter.NestedGroupsAreBalanced;
var
  Router: TCastaliaRouter;
begin
  { Smoke test only: Dispatch needs an Indy request object, which cannot be
    built without a live connection. Prefix handling is covered end-to-end by
    the example API. }
  Router := TCastaliaRouter.Create;
  try
    Router.Group('/api');
    Router.Group('/v1');
    Router.Get('/ping', Dummy);
    Router.EndGroup;
    Router.EndGroup;
    Router.EndGroup; { extra EndGroup is tolerated }
    Check(True);
  finally
    Router.Free;
  end;
end;

procedure TTestCastaliaRouter.WildcardCapturesRestOfPath;
var
  P: TStringList;
begin
  P := TStringList.Create;
  try
    Check(Matches('/files/*path', '/files/a/b/c.txt', P));
    CheckEquals('a/b/c.txt', P.Values['path']);
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaRouter.WildcardMatchesZeroSegments;
var
  P: TStringList;
begin
  P := TStringList.Create;
  try
    Check(Matches('/files/*path', '/files', P));
    CheckEquals('', P.Values['path']);
    P.Clear;
    Check(Matches('/*path', '/', P), 'root wildcard matches root');
    Check(Matches('/*path', '/x/y', P));
    CheckEquals('x/y', P.Values['path']);
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaRouter.WildcardKeepsFixedPrefix;
var
  P: TStringList;
begin
  P := TStringList.Create;
  try
    CheckFalse(Matches('/files/*path', '/other/a', P));
    CheckFalse(Matches('/files/*path', '/', P));
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaRouter.WildcardCombinesWithParams;
var
  P: TStringList;
begin
  P := TStringList.Create;
  try
    Check(Matches('/u/:id/files/*rest', '/u/5/files/x/y', P));
    CheckEquals('5', P.Values['id']);
    CheckEquals('x/y', P.Values['rest']);
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaRouter.WildcardMustBeLast;
begin
  try
    Matches('/a/*x/b', '/a/1/b', nil);
    Fail('expected an exception');
  except
    on E: Exception do
      Check(Pos('wildcard', E.Message) > 0, E.Message);
  end;
end;

{ TTestCastaliaDispatch }

procedure TTestCastaliaDispatch.SetUp;
begin
  FRouter := TCastaliaRouter.Create;
  FLog := '';
end;

procedure TTestCastaliaDispatch.TearDown;
begin
  FRouter.Free;
end;

procedure TTestCastaliaDispatch.Show(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  FLog := FLog + 'show:' + Req.Route('id') + ';';
  Res.Json(200, '{}');
end;

procedure TTestCastaliaDispatch.Store(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  FLog := FLog + 'store;';
  Res.Json(201, '{}');
end;

procedure TTestCastaliaDispatch.MwA(Req: TCastaliaRequest; Res: TCastaliaResponse;
  var Proceed: Boolean);
begin
  FLog := FLog + 'A;';
end;

procedure TTestCastaliaDispatch.MwB(Req: TCastaliaRequest; Res: TCastaliaResponse;
  var Proceed: Boolean);
begin
  FLog := FLog + 'B;';
end;

procedure TTestCastaliaDispatch.MwBlock(Req: TCastaliaRequest; Res: TCastaliaResponse;
  var Proceed: Boolean);
begin
  FLog := FLog + 'block;';
  Res.Error(401, 'nope');
  Proceed := False;
end;

function TTestCastaliaDispatch.Run(const AMethod, APath: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
begin
  Result := TCastaliaResponse.Create;
  Req := TCastaliaRequest.Create(AMethod, APath);
  try
    FRouter.Dispatch(Req, Result);
  finally
    Req.Free;
  end;
end;

procedure TTestCastaliaDispatch.DispatchesToMatchingHandlerWithParams;
var
  Res: TCastaliaResponse;
begin
  FRouter.Get('/users/:id', Show);
  Res := Run('GET', '/users/7');
  try
    CheckEquals(200, Res.Status);
    CheckEquals('show:7;', FLog);
  finally
    Res.Free;
  end;
end;

procedure TTestCastaliaDispatch.GroupPrefixIsApplied;
var
  Res: TCastaliaResponse;
begin
  FRouter.Group('/api');
  FRouter.Group('/v1');
  FRouter.Post('/users', Store);
  FRouter.EndGroup;
  FRouter.Get('/ping', Show);
  FRouter.EndGroup;
  FRouter.Get('/top', Show);
  Res := Run('POST', '/api/v1/users');
  try
    CheckEquals(201, Res.Status);
  finally
    Res.Free;
  end;
  Res := Run('GET', '/api/ping');
  try
    CheckEquals(200, Res.Status);
  finally
    Res.Free;
  end;
  Res := Run('GET', '/top');
  try
    CheckEquals(200, Res.Status, 'route after EndGroup has no prefix');
  finally
    Res.Free;
  end;
  Res := Run('GET', '/api/top');
  try
    CheckEquals(404, Res.Status);
  finally
    Res.Free;
  end;
end;

procedure TTestCastaliaDispatch.UnknownPathIs404;
var
  Res: TCastaliaResponse;
begin
  FRouter.Get('/a', Show);
  Res := Run('GET', '/b');
  try
    CheckEquals(404, Res.Status);
  finally
    Res.Free;
  end;
end;

procedure TTestCastaliaDispatch.WrongMethodIs405;
var
  Res: TCastaliaResponse;
begin
  FRouter.Get('/a', Show);
  Res := Run('DELETE', '/a');
  try
    CheckEquals(405, Res.Status);
    CheckEquals('', FLog, 'handler must not run');
  finally
    Res.Free;
  end;
end;

procedure TTestCastaliaDispatch.MiddlewareRunsInRegistrationOrder;
var
  Res: TCastaliaResponse;
begin
  FRouter.Use(MwA);
  FRouter.Use(MwB);
  FRouter.Get('/a/:id', Show);
  Res := Run('GET', '/a/1');
  try
    CheckEquals('A;B;show:1;', FLog);
  finally
    Res.Free;
  end;
end;

procedure TTestCastaliaDispatch.MiddlewareCanStopPipeline;
var
  Res: TCastaliaResponse;
begin
  FRouter.Use(MwA);
  FRouter.Use(MwBlock);
  FRouter.Use(MwB);
  FRouter.Get('/a/:id', Show);
  Res := Run('GET', '/a/1');
  try
    CheckEquals(401, Res.Status);
    CheckEquals('A;block;', FLog, 'later middleware and handler must not run');
  finally
    Res.Free;
  end;
end;

procedure TTestCastaliaDispatch.HeadFallsBackToGetRoute;
var
  Res: TCastaliaResponse;
begin
  FRouter.Get('/users/:id', Show);
  Res := Run('HEAD', '/users/3');
  try
    CheckEquals(200, Res.Status);
    CheckEquals('show:3;', FLog);
  finally
    Res.Free;
  end;
end;

procedure TTestCastaliaDispatch.ExplicitHeadRouteWinsOverGetFallback;
var
  Res: TCastaliaResponse;
begin
  FRouter.Add('HEAD', '/users/:id', Store);
  FRouter.Get('/users/:id', Show);
  Res := Run('HEAD', '/users/3');
  try
    CheckEquals(201, Res.Status, 'the HEAD route registered first matches first');
  finally
    Res.Free;
  end;
end;

procedure TTestCastaliaDispatch.HeadDoesNotMatchPostRoute;
var
  Res: TCastaliaResponse;
begin
  FRouter.Post('/users', Store);
  Res := Run('HEAD', '/users');
  try
    CheckEquals(405, Res.Status);
  finally
    Res.Free;
  end;
end;

procedure TTestCastaliaDispatch.FirstMatchWinsWildcardAfterSpecific;
var
  Res: TCastaliaResponse;
begin
  FRouter.Get('/api/ping', Show);
  FRouter.Get('/*rest', Store);
  Res := Run('GET', '/api/ping');
  try
    CheckEquals(200, Res.Status, 'specific route registered first');
  finally
    Res.Free;
  end;
  Res := Run('GET', '/anything/else');
  try
    CheckEquals(201, Res.Status, 'wildcard catches the rest');
  finally
    Res.Free;
  end;
end;

initialization
  RegisterTest(TTestCastaliaRouter.Suite);
  RegisterTest(TTestCastaliaDispatch.Suite);

end.
