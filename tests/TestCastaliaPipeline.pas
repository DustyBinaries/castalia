unit TestCastaliaPipeline;

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, TestFramework, CastaliaHttp, CastaliaRouter,
  CastaliaRouteConstraints;

type
  { Logs "name:before" / "name:after" around Next.Run. }
  TLoggingMiddleware = class(TInterfacedObject, IMiddleware)
  private
    FLog: TStrings;
    FName: string;
    FStop: Boolean;
    FCallNextTwice: Boolean;
  public
    constructor Create(ALog: TStrings; const AName: string; AStop: Boolean = False);
    procedure Handle(Req: TCastaliaRequest; Res: TCastaliaResponse;
      Next: IMiddlewareNext);
    property CallNextTwice: Boolean read FCallNextTwice write FCallNextTwice;
  end;

  { Adds a header after the rest of the pipeline ran, saying what the response was. }
  TAfterMiddleware = class(TInterfacedObject, IMiddleware)
  public
    procedure Handle(Req: TCastaliaRequest; Res: TCastaliaResponse;
      Next: IMiddlewareNext);
  end;

  TTestPipeline = class(TTestCase)
  private
    FRouter: TCastaliaRouter;
    FLog: TStringList;
    procedure Handler(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure ProcMw(Req: TCastaliaRequest; Res: TCastaliaResponse; var Proceed: Boolean);
    procedure ProcStop(Req: TCastaliaRequest; Res: TCastaliaResponse; var Proceed: Boolean);
    function Run(const APath: string = '/x'): TCastaliaResponse;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure InterfaceMiddlewareWrapsTheHandler;
    procedure MiddlewareRunsInRegistrationOrderAndUnwindsInReverse;
    procedure ProcAndInterfaceMiddlewareInterleave;
    procedure NotCallingNextStopsThePipeline;
    procedure ProcStopSkipsLaterInterfaceMiddleware;
    procedure CallingNextTwiceRunsTheHandlerOnce;
    procedure MiddlewareCanChangeTheResponseAfterwards;
    procedure NilMiddlewareIsRejected;
    procedure UnknownRouteStillPassesThroughMiddleware;
  end;

  TTestFrozenRouter = class(TTestCase)
  private
    FHit: string;
    procedure Hit(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Mw(Req: TCastaliaRequest; Res: TCastaliaResponse; var Proceed: Boolean);
    function Build(AFreeze: Boolean): TCastaliaRouter;
    function Call(ARouter: TCastaliaRouter; const AMethod, APath: string): string;
  published
    procedure FrozenRouterAnswersLikeTheUnfrozenOne;
    procedure LiteralStartRouteRegisteredAfterParamStartKeepsItsOrder;
    procedure LiteralFirstSegmentIsCaseSensitive;
    procedure RootRouteIsIndexed;
    procedure WildcardFirstRouteMatchesEverything;
    procedure MethodNotAllowedStillListsAllowedMethods;
    procedure FreezeLocksRegistration;
    procedure FreezeTwiceIsHarmless;
    procedure NamedRoutesStillWorkAfterFreeze;
  end;

implementation

{ TLoggingMiddleware }

constructor TLoggingMiddleware.Create(ALog: TStrings; const AName: string;
  AStop: Boolean);
begin
  inherited Create;
  FLog := ALog;
  FName := AName;
  FStop := AStop;
end;

procedure TLoggingMiddleware.Handle(Req: TCastaliaRequest; Res: TCastaliaResponse;
  Next: IMiddlewareNext);
begin
  FLog.Add(FName + ':before');
  if FStop then
    Res.Error(403, 'stopped by ' + FName)
  else
  begin
    Next.Run;
    if FCallNextTwice then Next.Run;
  end;
  FLog.Add(FName + ':after');
end;

{ TAfterMiddleware }

procedure TAfterMiddleware.Handle(Req: TCastaliaRequest; Res: TCastaliaResponse;
  Next: IMiddlewareNext);
begin
  Next.Run;
  Res.SetHeader('X-Seen-Status', IntToStr(Res.Status));
end;

{ TTestPipeline }

procedure TTestPipeline.SetUp;
begin
  FRouter := TCastaliaRouter.Create;
  FLog := TStringList.Create;
  FRouter.Get('/x', Handler);
end;

procedure TTestPipeline.TearDown;
begin
  FLog.Free;
  FRouter.Free;
end;

procedure TTestPipeline.Handler(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  FLog.Add('handler');
  Res.Json(200, '{}');
end;

procedure TTestPipeline.ProcMw(Req: TCastaliaRequest; Res: TCastaliaResponse;
  var Proceed: Boolean);
begin
  FLog.Add('proc');
end;

procedure TTestPipeline.ProcStop(Req: TCastaliaRequest; Res: TCastaliaResponse;
  var Proceed: Boolean);
begin
  FLog.Add('procstop');
  Res.Error(401, 'no');
  Proceed := False;
end;

function TTestPipeline.Run(const APath: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('GET', APath);
  try
    Result := TCastaliaResponse.Create;
    FRouter.Dispatch(Req, Result);
  finally
    Req.Free;
  end;
end;

procedure TTestPipeline.InterfaceMiddlewareWrapsTheHandler;
var
  Res: TCastaliaResponse;
begin
  FRouter.UseMiddleware(TLoggingMiddleware.Create(FLog, 'a'));
  Res := Run;
  try
    CheckEquals('a:before,handler,a:after', FLog.CommaText);
    CheckEquals(200, Res.Status);
  finally
    Res.Free;
  end;
end;

procedure TTestPipeline.MiddlewareRunsInRegistrationOrderAndUnwindsInReverse;
begin
  FRouter.UseMiddleware(TLoggingMiddleware.Create(FLog, 'a'));
  FRouter.UseMiddleware(TLoggingMiddleware.Create(FLog, 'b'));
  Run.Free;
  CheckEquals('a:before,b:before,handler,b:after,a:after', FLog.CommaText);
end;

procedure TTestPipeline.ProcAndInterfaceMiddlewareInterleave;
begin
  FRouter.Use(ProcMw);
  FRouter.UseMiddleware(TLoggingMiddleware.Create(FLog, 'a'));
  FRouter.Use(ProcMw);
  Run.Free;
  CheckEquals('proc,a:before,proc,handler,a:after', FLog.CommaText);
end;

procedure TTestPipeline.NotCallingNextStopsThePipeline;
var
  Res: TCastaliaResponse;
begin
  FRouter.UseMiddleware(TLoggingMiddleware.Create(FLog, 'gate', True));
  FRouter.UseMiddleware(TLoggingMiddleware.Create(FLog, 'inner'));
  Res := Run;
  try
    CheckEquals('gate:before,gate:after', FLog.CommaText);
    CheckEquals(403, Res.Status);
  finally
    Res.Free;
  end;
end;

procedure TTestPipeline.ProcStopSkipsLaterInterfaceMiddleware;
var
  Res: TCastaliaResponse;
begin
  FRouter.Use(ProcStop);
  FRouter.UseMiddleware(TLoggingMiddleware.Create(FLog, 'a'));
  Res := Run;
  try
    CheckEquals('procstop', FLog.CommaText);
    CheckEquals(401, Res.Status);
  finally
    Res.Free;
  end;
end;

procedure TTestPipeline.CallingNextTwiceRunsTheHandlerOnce;
var
  M: TLoggingMiddleware;
begin
  M := TLoggingMiddleware.Create(FLog, 'a');
  M.CallNextTwice := True;
  FRouter.UseMiddleware(M);
  Run.Free;
  CheckEquals('a:before,handler,a:after', FLog.CommaText);
end;

procedure TTestPipeline.MiddlewareCanChangeTheResponseAfterwards;
var
  Res: TCastaliaResponse;
begin
  FRouter.UseMiddleware(TAfterMiddleware.Create);
  Res := Run;
  try
    CheckEquals('200', Res.Header('X-Seen-Status'));
  finally
    Res.Free;
  end;
  Res := Run('/missing');
  try
    CheckEquals('404', Res.Header('X-Seen-Status'), 'sees the 404 the router made');
  finally
    Res.Free;
  end;
end;

procedure TTestPipeline.NilMiddlewareIsRejected;
var
  Raised: Boolean;
  M: IMiddleware;
begin
  Raised := False;
  M := nil;
  try
    FRouter.UseMiddleware(M);
  except
    on ERouteError do Raised := True;
  end;
  Check(Raised);
end;

procedure TTestPipeline.UnknownRouteStillPassesThroughMiddleware;
var
  Res: TCastaliaResponse;
begin
  FRouter.UseMiddleware(TLoggingMiddleware.Create(FLog, 'a'));
  Res := Run('/nowhere');
  try
    CheckEquals('a:before,a:after', FLog.CommaText);
    CheckEquals(404, Res.Status);
  finally
    Res.Free;
  end;
end;

{ TTestFrozenRouter }

procedure TTestFrozenRouter.Hit(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  { the route's own name (set by Named) identifies who answered }
  Res.Json(200, '{"route":"' + Req.RouteName + '"}');
end;

procedure TTestFrozenRouter.Mw(Req: TCastaliaRequest; Res: TCastaliaResponse;
  var Proceed: Boolean);
begin
end;

function TTestFrozenRouter.Build(AFreeze: Boolean): TCastaliaRouter;
begin
  Result := TCastaliaRouter.Create;
  Result.Get('/', Hit).Named('root');
  Result.Get('/users', Hit).Named('users.index');
  Result.Post('/users', Hit).Named('users.store');
  Result.Get('/users/:id(int)', Hit).Named('users.show');
  Result.Get('/users/me', Hit).Named('users.me');        
  Result.Get('/Users/CaseSensitive', Hit).Named('users.case');
  Result.Get('/:slug/about', Hit).Named('slug.about');
  Result.Get('/files/*path', Hit).Named('files');
  Result.Get('/api/v1/items', Hit).Named('api.items');
  Result.Delete('/api/v1/items/:id', Hit).Named('api.items.delete');
  Result.Get('/*rest', Hit).Named('catchall');
  if AFreeze then Result.Freeze;
end;

function TTestFrozenRouter.Call(ARouter: TCastaliaRouter;
  const AMethod, APath: string): string;
var
  Req: TCastaliaRequest;
  Res: TCastaliaResponse;
begin
  Req := TCastaliaRequest.Create(AMethod, APath);
  try
    Res := TCastaliaResponse.Create;
    try
      ARouter.Dispatch(Req, Res);
      Result := IntToStr(Res.Status) + ' ' + Res.Body + ' ' + Res.Header('Allow');
    finally
      Res.Free;
    end;
  finally
    Req.Free;
  end;
end;

procedure TTestFrozenRouter.FrozenRouterAnswersLikeTheUnfrozenOne;
const
  Paths: array[0..21] of string = (
    '/', '', '//', '/users', '/users/', '/users/7', '/users/me', '/users/x',
    '/users/7/extra', '/Users/CaseSensitive', '/users/casesensitive',
    '/about/about', '/files', '/files/a/b/c', '/api/v1/items', '/api/v1/items/3',
    '/api/v1', '/zzz', '/zzz/about', '/USERS', '/Files/x', '/api/v1/items/3/4');
  Methods: array[0..3] of string = ('GET', 'POST', 'DELETE', 'HEAD');
var
  Plain, Frozen: TCastaliaRouter;
  I, J: Integer;
begin
  Plain := Build(False);
  Frozen := Build(True);
  try
    for I := Low(Paths) to High(Paths) do
      for J := Low(Methods) to High(Methods) do
        CheckEquals(Call(Plain, Methods[J], Paths[I]),
          Call(Frozen, Methods[J], Paths[I]),
          Methods[J] + ' ' + Paths[I]);
  finally
    Frozen.Free;
    Plain.Free;
  end;
end;

procedure TTestFrozenRouter.LiteralStartRouteRegisteredAfterParamStartKeepsItsOrder;
var
  R: TCastaliaRouter;
begin
  R := TCastaliaRouter.Create;
  try
    R.Get('/:a/x', Hit).Named('param.first');
    R.Get('/users/x', Hit).Named('literal.second');
    R.Freeze;
    Check(Pos('param.first', Call(R, 'GET', '/users/x')) > 0,
      'first registered route still wins');
  finally
    R.Free;
  end;
end;

procedure TTestFrozenRouter.LiteralFirstSegmentIsCaseSensitive;
var
  R: TCastaliaRouter;
begin
  R := Build(True);
  try
    Check(Pos('users.case', Call(R, 'GET', '/Users/CaseSensitive')) > 0);
    Check(Pos('users.case', Call(R, 'GET', '/users/casesensitive')) = 0);
  finally
    R.Free;
  end;
end;

procedure TTestFrozenRouter.RootRouteIsIndexed;
var
  R: TCastaliaRouter;
begin
  R := Build(True);
  try
    Check(Pos('"root"', Call(R, 'GET', '/')) > 0);
    Check(Pos('"root"', Call(R, 'GET', '')) > 0);
  finally
    R.Free;
  end;
end;

procedure TTestFrozenRouter.WildcardFirstRouteMatchesEverything;
var
  R: TCastaliaRouter;
begin
  R := Build(True);
  try
    Check(Pos('"catchall"', Call(R, 'GET', '/never/seen/before')) > 0);
  finally
    R.Free;
  end;
end;

procedure TTestFrozenRouter.MethodNotAllowedStillListsAllowedMethods;
var
  R: TCastaliaRouter;
  Answer: string;
begin
  R := TCastaliaRouter.Create;
  try
    R.Get('/thing', Hit);
    R.Post('/thing', Hit);
    R.Freeze;
    Answer := Call(R, 'DELETE', '/thing');
    Check(Pos('405', Answer) = 1, Answer);
    Check(Pos('GET, POST', Answer) > 0, Answer);
  finally
    R.Free;
  end;
end;

procedure TTestFrozenRouter.FreezeLocksRegistration;
var
  R: TCastaliaRouter;
  Raised: Integer;
begin
  R := TCastaliaRouter.Create;
  try
    R.Get('/a', Hit);
    CheckFalse(R.Frozen);
    R.Freeze;
    Check(R.Frozen);
    Raised := 0;
    try R.Get('/b', Hit); except on ERouteError do Inc(Raised); end;
    try R.Group('/g'); except on ERouteError do Inc(Raised); end;
    try R.Use(Mw); except on ERouteError do Inc(Raised); end;
    CheckEquals(3, Raised, 'Add, Group and Use all refuse');
    CheckEquals(1, R.RouteCount);
  finally
    R.Free;
  end;
end;

procedure TTestFrozenRouter.FreezeTwiceIsHarmless;
var
  R: TCastaliaRouter;
begin
  R := Build(True);
  try
    R.Freeze;
    Check(Pos('"users.index"', Call(R, 'GET', '/users')) > 0);
  finally
    R.Free;
  end;
end;

procedure TTestFrozenRouter.NamedRoutesStillWorkAfterFreeze;
var
  R: TCastaliaRouter;
begin
  R := Build(True);
  try
    CheckEquals('/users/42', R.UrlFor('users.show', ['id', 42]));
  finally
    R.Free;
  end;
end;

initialization
  RegisterTest(TTestPipeline.Suite);
  RegisterTest(TTestFrozenRouter.Suite);

end.
