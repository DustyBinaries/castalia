unit TestCastaliaApp;

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, TestFramework, CastaliaContainer, CastaliaHttp, CastaliaApp;

type
  IRequestId = interface
    ['{B1C2D3E4-0001-4000-8000-0000000000A1}']
    function Id: Integer;
  end;

  ICounter = interface
    ['{B1C2D3E4-0002-4000-8000-0000000000A2}']
  end;

  TTestCastaliaApp = class(TTestCase)
  private
    FApp: TCastaliaApp;
    FNextId: Integer;
    FSingletonMade: Integer;
    function MakeRequestId(AResolver: TCastaliaResolver): IInterface;
    function MakeCounter(AResolver: TCastaliaResolver): IInterface;
    procedure EchoId(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Boom(Req: TCastaliaRequest; Res: TCastaliaResponse);
    function Call(const APath: string): TCastaliaResponse;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure HandlerResolvesScopedService;
    procedure EachRequestGetsItsOwnScope;
    procedure SingletonSharedAcrossRequests;
    procedure ScopeReleasedAfterRequest;
    procedure ScopeReleasedWhenHandlerRaises;
  end;

var
  RequestIdsAlive: Integer = 0;

implementation

type
  TRequestId = class(TInterfacedObject, IRequestId)
  private
    FId: Integer;
  public
    constructor Create(AId: Integer);
    destructor Destroy; override;
    function Id: Integer;
  end;

  TCounter = class(TInterfacedObject, ICounter);

constructor TRequestId.Create(AId: Integer);
begin
  inherited Create;
  FId := AId;
  Inc(RequestIdsAlive);
end;

destructor TRequestId.Destroy;
begin
  Dec(RequestIdsAlive);
  inherited Destroy;
end;

function TRequestId.Id: Integer;
begin
  Result := FId;
end;

procedure TTestCastaliaApp.SetUp;
begin
  RequestIdsAlive := 0;
  FNextId := 0;
  FSingletonMade := 0;
  FApp := TCastaliaApp.Create(0);     { never started: no socket }
  FApp.Container.AddScoped(IRequestId, MakeRequestId);
  FApp.Container.AddSingleton(ICounter, MakeCounter);
  FApp.Router.Get('/id', EchoId);
  FApp.Router.Get('/boom', Boom);
end;

procedure TTestCastaliaApp.TearDown;
begin
  FApp.Free;
end;

function TTestCastaliaApp.MakeRequestId(AResolver: TCastaliaResolver): IInterface;
begin
  Inc(FNextId);
  Result := TRequestId.Create(FNextId);
end;

function TTestCastaliaApp.MakeCounter(AResolver: TCastaliaResolver): IInterface;
begin
  Inc(FSingletonMade);
  Result := TCounter.Create;
end;

procedure TTestCastaliaApp.EchoId(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  A, B: IRequestId;
  C: ICounter;
  Same: string;
begin
  Req.Scope.Require(IRequestId, A);
  Req.Scope.Require(IRequestId, B);      { same scope: same instance }
  Req.Scope.Require(ICounter, C);
  if Pointer(A) = Pointer(B) then Same := 'true' else Same := 'false';
  Res.Json(200, '{"id":' + IntToStr(A.Id) + ',"same":' + Same + '}');
end;

procedure TTestCastaliaApp.Boom(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  A: IRequestId;
begin
  Req.Scope.Require(IRequestId, A);
  raise Exception.Create('boom');
end;

function TTestCastaliaApp.Call(const APath: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('GET', APath);
  try
    Result := TCastaliaResponse.Create;
    FApp.Handle(Req, Result);
    Check(Req.Scope = nil, 'scope detached from request afterwards');
  finally
    Req.Free;
  end;
end;

procedure TTestCastaliaApp.HandlerResolvesScopedService;
var
  Res: TCastaliaResponse;
begin
  Res := Call('/id');
  try
    CheckEquals(200, Res.Status);
    CheckEquals('{"id":1,"same":true}', Res.Body);
  finally
    Res.Free;
  end;
end;

procedure TTestCastaliaApp.EachRequestGetsItsOwnScope;
var
  R1, R2: TCastaliaResponse;
begin
  R1 := Call('/id');
  R2 := Call('/id');
  try
    CheckEquals('{"id":1,"same":true}', R1.Body);
    CheckEquals('{"id":2,"same":true}', R2.Body);
  finally
    R2.Free;
    R1.Free;
  end;
end;

procedure TTestCastaliaApp.SingletonSharedAcrossRequests;
begin
  Call('/id').Free;
  Call('/id').Free;
  CheckEquals(1, FSingletonMade);
end;

procedure TTestCastaliaApp.ScopeReleasedAfterRequest;
begin
  Call('/id').Free;
  CheckEquals(0, RequestIdsAlive, 'scoped instance freed with the scope');
end;

procedure TTestCastaliaApp.ScopeReleasedWhenHandlerRaises;
var
  Res: TCastaliaResponse;
begin
  Res := Call('/boom');
  try
    CheckEquals(500, Res.Status);
    CheckEquals(0, RequestIdsAlive);
  finally
    Res.Free;
  end;
end;

initialization
  RegisterTest(TTestCastaliaApp.Suite);

end.
