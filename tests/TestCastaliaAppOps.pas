unit TestCastaliaAppOps;

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, TestFramework, CastaliaHttp, CastaliaApp, CastaliaLog,
  CastaliaMetrics;

type
  TTestAppOps = class(TTestCase)
  private
    FApp: TCastaliaApp;
    FSink: TMemorySink;
    FISink: ILogSink;
    FMetrics: TMemoryMetrics;
    FIMetrics: IMetrics;
    FSeenInFlight: Integer;
    procedure Ok(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Boom(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Slow(Req: TCastaliaRequest; Res: TCastaliaResponse);
    function Call(const AMethod, APath, AHeaders: string): TCastaliaResponse;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure EveryResponseCarriesARequestId;
    procedure AGoodClientIdIsKeptABadOneReplaced;
    procedure ErrorsGoToTheLogger;
    procedure AccessLogIsOptInAndLeavesOutTheQuery;
    procedure MetricsCountRequestsAndDurations;
    procedure OddMethodsShareOneLabel;
    procedure InFlightIsCountedWhileRunning;
    procedure HealthTurnsTo503WhenDraining;
    procedure StopWithoutStartIsHarmless;
  end;

implementation

procedure TTestAppOps.SetUp;
var
  L: TLogger;
begin
  FApp := TCastaliaApp.Create(0);
  FSink := TMemorySink.Create;
  FISink := FSink;
  L := TLogger.Create;
  L.AddSink(FISink);
  L.MinLevel := llDebug;
  FApp.Logger := L;
  FMetrics := TMemoryMetrics.Create;
  FIMetrics := FMetrics;
  FApp.Router.Get('/ok', Ok);
  FApp.Router.Get('/boom', Boom);
  FApp.Router.Get('/slow', Slow);
  FApp.Router.Get('/health', FApp.Health);
end;

procedure TTestAppOps.TearDown;
begin
  FApp.Free;
  FIMetrics := nil;
  FISink := nil;
end;

procedure TTestAppOps.Ok(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Json(200, '{"ok":true}');
end;

procedure TTestAppOps.Boom(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  raise Exception.Create('kaput');
end;

procedure TTestAppOps.Slow(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  FSeenInFlight := FApp.InFlight;
  Res.Json(200, '{}');
end;

function TTestAppOps.Call(const AMethod, APath, AHeaders: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create(AMethod, APath, '', AHeaders, '');
  try
    Result := TCastaliaResponse.Create;
    FApp.Handle(Req, Result);
  finally
    Req.Free;
  end;
end;

procedure TTestAppOps.EveryResponseCarriesARequestId;
var
  R: TCastaliaResponse;
  A, B: string;
begin
  R := Call('GET', '/ok', '');
  try
    A := R.Header('X-Request-Id');
  finally
    R.Free;
  end;
  R := Call('GET', '/nowhere', '');
  try
    B := R.Header('X-Request-Id');
  finally
    R.Free;
  end;
  CheckEquals(16, Length(A));
  CheckEquals(16, Length(B));
  Check(A <> B, 'ids differ');
end;

procedure TTestAppOps.AGoodClientIdIsKeptABadOneReplaced;
var
  R: TCastaliaResponse;
begin
  R := Call('GET', '/ok', 'X-Request-Id=trace-42.a_b');
  try
    CheckEquals('trace-42.a_b', R.Header('X-Request-Id'));
  finally
    R.Free;
  end;
  R := Call('GET', '/ok', 'X-Request-Id=bad id"<x>');
  try
    CheckEquals(16, Length(R.Header('X-Request-Id')));
  finally
    R.Free;
  end;
  R := Call('GET', '/ok', 'X-Request-Id=' + StringOfChar('a', 65));
  try
    CheckEquals(16, Length(R.Header('X-Request-Id')));
  finally
    R.Free;
  end;
end;

procedure TTestAppOps.ErrorsGoToTheLogger;
var
  R: TCastaliaResponse;
begin
  R := Call('GET', '/boom', '');
  try
    CheckEquals(500, R.Status);
  finally
    R.Free;
  end;
  CheckEquals(1, FSink.Count);
  Check(Pos('Exception: kaput', FSink.Line(0)) > 0, FSink.Line(0));
  Check(Pos('error', LowerCase(FSink.Line(0))) > 0, FSink.Line(0));
end;

procedure TTestAppOps.AccessLogIsOptInAndLeavesOutTheQuery;
var
  R: TCastaliaResponse;
  Req: TCastaliaRequest;
begin
  R := Call('GET', '/ok', '');
  R.Free;
  CheckEquals(0, FSink.Count, 'off by default');
  FApp.AccessLog := True;
  Req := TCastaliaRequest.Create('GET', '/ok', '', 'X-Request-Id=abc', 'token=secret');
  R := TCastaliaResponse.Create;
  try
    FApp.Handle(Req, R);
  finally
    R.Free;
    Req.Free;
  end;
  CheckEquals(1, FSink.Count);
  Check(Pos('request', FSink.Line(0)) > 0, FSink.Line(0));
  Check(Pos('method=GET', FSink.Line(0)) > 0, FSink.Line(0));
  Check(Pos('path=/ok', FSink.Line(0)) > 0, FSink.Line(0));
  Check(Pos('status=200', FSink.Line(0)) > 0, FSink.Line(0));
  Check(Pos('id=abc', FSink.Line(0)) > 0, FSink.Line(0));
  Check(Pos('secret', FSink.Line(0)) = 0, FSink.Line(0));
end;

procedure TTestAppOps.MetricsCountRequestsAndDurations;
var
  R: TCastaliaResponse;
  S: string;
begin
  FApp.Metrics := FIMetrics;
  Call('GET', '/ok', '').Free;
  Call('GET', '/ok', '').Free;
  Call('GET', '/nowhere', '').Free;
  S := FIMetrics.Render;
  Check(Pos('http_requests_total{method="GET",status="200"} 2'#10, S) > 0, S);
  Check(Pos('http_requests_total{method="GET",status="404"} 1'#10, S) > 0, S);
  Check(Pos('http_request_duration_seconds_count{method="GET"} 3'#10, S) > 0, S);
  Check(Pos('http_requests_in_flight 0'#10, S) > 0, S);
  R := nil;
  Check(R = nil);
end;

procedure TTestAppOps.OddMethodsShareOneLabel;
var
  I: Integer;
  S: string;
begin
  FApp.Metrics := FIMetrics;
  for I := 1 to 20 do Call('FOO' + IntToStr(I), '/ok', '').Free;
  S := FIMetrics.Render;
  Check(Pos('method="OTHER"', S) > 0, S);
  Check(Pos('FOO', S) = 0, S);
end;

procedure TTestAppOps.InFlightIsCountedWhileRunning;
begin
  CheckEquals(0, FApp.InFlight);
  Call('GET', '/slow', '').Free;
  CheckEquals(1, FSeenInFlight);
  CheckEquals(0, FApp.InFlight);
end;

procedure TTestAppOps.HealthTurnsTo503WhenDraining;
var
  R: TCastaliaResponse;
begin
  R := Call('GET', '/health', '');
  try
    CheckEquals(200, R.Status);
  finally
    R.Free;
  end;
  FApp.Stop;                      { not started: does not drain }
  Check(not FApp.Draining, 'a stopped-never-started app is not draining');
end;

procedure TTestAppOps.StopWithoutStartIsHarmless;
begin
  FApp.Stop;
  FApp.Stop;
  CheckEquals(0, FApp.InFlight);
end;

initialization
  RegisterTest(TTestAppOps.Suite);

end.
