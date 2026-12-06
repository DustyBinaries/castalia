unit TestMetricsMuse;

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, TestFramework, CastaliaHttp, CastaliaApp, CastaliaConfig,
  CastaliaMuse, CastaliaMetrics, MetricsMuse;

type
  TTestMetricsMuse = class(TTestCase)
  private
    FApp: TCastaliaApp;
    FReg: TMuseRegistry;
    FCtx: TMuseContext;
    FConfig: TCastaliaConfig;
    procedure Load(const AConfigLines: string; const AMetrics: IMetrics = nil);
    function Get(const APath, AHeaders: string): TCastaliaResponse;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure RefusesToStartWithoutATokenOrPublic;
    procedure TheTokenGuardsThePage;
    procedure PublicNeedsNoToken;
    procedure PathCanBeChanged;
    procedure RequestsShowUpOnThePage;
    procedure TheContainerHasTheSameMetrics;
  end;

implementation

procedure TTestMetricsMuse.SetUp;
begin
  FApp := TCastaliaApp.Create(0);
  FReg := TMuseRegistry.Create;
  FConfig := TCastaliaConfig.Create;
  FCtx := TMuseContext.Create(FApp, FConfig);
end;

procedure TTestMetricsMuse.TearDown;
begin
  FCtx.Free;
  FReg.Free;
  FApp.Free;
  FConfig.Free;
end;

procedure TTestMetricsMuse.Load(const AConfigLines: string; const AMetrics: IMetrics);
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    L.Text := StringReplace(AConfigLines, '|', #13#10, [rfReplaceAll]);
    FConfig.LoadFromStrings(L);
  finally
    L.Free;
  end;
  FReg.Add(TMetricsMuse.Create(AMetrics));
  FReg.LoadAll(FCtx);
end;

function TTestMetricsMuse.Get(const APath, AHeaders: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('GET', APath, '', AHeaders, '');
  try
    Result := TCastaliaResponse.Create;
    FApp.Handle(Req, Result);
  finally
    Req.Free;
  end;
end;

procedure TTestMetricsMuse.RefusesToStartWithoutATokenOrPublic;
begin
  try
    Load('');
    Fail('opened a metrics page with no protection decision');
  except
    on E: EMuseError do
      Check(Pos('metrics', E.Message) > 0, E.Message);
  end;
end;

procedure TTestMetricsMuse.TheTokenGuardsThePage;
var
  R: TCastaliaResponse;
begin
  Load('metrics.token=s3cret');
  R := Get('/metrics', '');
  try
    CheckEquals(401, R.Status);
  finally
    R.Free;
  end;
  R := Get('/metrics', 'Authorization=Bearer wrong');
  try
    CheckEquals(401, R.Status);
  finally
    R.Free;
  end;
  R := Get('/metrics', 'Authorization=Bearer s3cret');
  try
    CheckEquals(200, R.Status);
    Check(Pos('text/plain', R.ContentType) > 0, R.ContentType);
  finally
    R.Free;
  end;
end;

procedure TTestMetricsMuse.PublicNeedsNoToken;
var
  R: TCastaliaResponse;
begin
  Load('metrics.public=true');
  R := Get('/metrics', '');
  try
    CheckEquals(200, R.Status);
  finally
    R.Free;
  end;
end;

procedure TTestMetricsMuse.PathCanBeChanged;
var
  R: TCastaliaResponse;
begin
  Load('metrics.public=true|metrics.path=/internal/m');
  R := Get('/internal/m', '');
  try
    CheckEquals(200, R.Status);
  finally
    R.Free;
  end;
  R := Get('/metrics', '');
  try
    CheckEquals(404, R.Status);
  finally
    R.Free;
  end;
end;

procedure TTestMetricsMuse.RequestsShowUpOnThePage;
var
  R: TCastaliaResponse;
begin
  Load('metrics.public=true');
  Get('/nowhere', '').Free;
  R := Get('/metrics', '');
  try
    Check(Pos('http_requests_total{method="GET",status="404"} 1', R.Body) > 0, R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestMetricsMuse.TheContainerHasTheSameMetrics;
var
  Found: IMetrics;
  Mine: IMetrics;
begin
  Mine := TMemoryMetrics.Create;
  Load('metrics.public=true', Mine);
  Check(FApp.Container.Resolve(IMetrics, Found));
  Check(Found = Mine, 'the one given');
  Check(FApp.Metrics = Mine, 'and the app uses it');
end;

initialization
  RegisterTest(TTestMetricsMuse.Suite);

end.
