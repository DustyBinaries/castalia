unit MetricsMuse;

{$I Castalia.inc}

(* The Metrics muse (docs/metrics.md, docs/muses.md).

  Register: makes a TMemoryMetrics (or uses the one given to Create), hands it to
  App.Metrics, so every request is counted, and puts it in the container as IMetrics for
  your own counters:

      Req.Scope.Require(IMetrics, Metrics);
      Metrics.Count('orders_total', ['status', 'paid']);

  Boot: adds GET <metrics.path> (default /metrics) in the Prometheus text format. The
  route is closed unless you choose:
      metrics.token=secret    needs "Authorization: Bearer secret"
      metrics.public=true     no check (the port must not be reachable from outside)
  With neither, Register raises EMetricsError: an open metrics page by accident is worse
  than an app that does not start. The token is compared in constant time. *)

interface

uses
  SysUtils, CastaliaStrings, CastaliaContainer, CastaliaHttp, CastaliaMetrics, CastaliaMuse;

type
  TMetricsMuse = class(TCastaliaMuse)
  private
    FMetrics: IMetrics;
    FToken: TCString;
    FPublic: Boolean;
    procedure Serve(Req: TCastaliaRequest; Res: TCastaliaResponse);
  public
    { AMetrics nil = a TMemoryMetrics. }
    constructor Create(const AMetrics: IMetrics = nil);
    function Name: TCString; override;
    procedure Register(AContext: TMuseContext); override;
    procedure Boot(AContext: TMuseContext); override;
    property Metrics: IMetrics read FMetrics;
  end;

implementation

uses
  CastaliaCrypto;

constructor TMetricsMuse.Create(const AMetrics: IMetrics);
begin
  inherited Create;
  FMetrics := AMetrics;
end;

function TMetricsMuse.Name: TCString;
begin
  Result := 'metrics';
end;

procedure TMetricsMuse.Register(AContext: TMuseContext);
begin
  FToken := AContext.Config.Get('metrics.token', '');
  FPublic := AContext.Config.GetBool('metrics.public', False);
  if (FToken = '') and not FPublic then
    raise EMetricsError.Create('Set metrics.token (or metrics.public=true) to expose the metrics page');
  if FMetrics = nil then FMetrics := TMemoryMetrics.Create;
  AContext.App.Metrics := FMetrics;
  AContext.App.Container.AddInstance(IMetrics, FMetrics);
end;

procedure TMetricsMuse.Boot(AContext: TMuseContext);
var
  Path: TCString;
begin
  Path := AContext.Config.Get('metrics.path', '/metrics');
  if (Path = '') or (Path[1] <> '/') then Path := '/' + Path;
  AContext.App.Router.Get(Path, Serve);
end;

procedure TMetricsMuse.Serve(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Auth: TCString;
begin
  if not FPublic then
  begin
    Auth := Req.Header('Authorization');
    if (Copy(Auth, 1, 7) <> 'Bearer ') or not SecureEquals(Copy(Auth, 8, MaxInt), FToken) then
    begin
      Res.SetHeader('WWW-Authenticate', 'Bearer');
      Res.Error(401, 'Unauthorized');
      Exit;
    end;
  end;
  Res.Text(200, FMetrics.Render);
  Res.ContentType := 'text/plain; version=0.0.4; charset=utf-8';
end;

end.
