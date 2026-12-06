unit TestCastaliaMetrics;

{$I ..\src\Castalia.inc}

interface

uses
  SysUtils, Classes, Windows, TestFramework, CastaliaStrings, CastaliaMetrics;

type
  TTestMetrics = class(TTestCase)
  private
    FM: TMemoryMetrics;
    FIM: IMetrics;
    function Lines: TStringList;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure CountersAddUpPerLabelSet;
    procedure GaugesTakeTheLastValue;
    procedure HistogramsFillBucketsSumAndCount;
    procedure OutputIsSortedAndTyped;
    procedure LabelValuesAreEscaped;
    procedure BadNamesAndKindClashesRaise;
    procedure CountersCannotGoDown;
    procedure NewSeriesStopAtMaxSeries;
    procedure DecimalsUseADotWhateverTheLocale;
    procedure ManyThreadsLoseNothing;
  end;

implementation

type
  TCountThread = class(TThread)
  private
    FM: IMetrics;
  protected
    procedure Execute; override;
  public
    constructor Create(const AM: IMetrics);
  end;

constructor TCountThread.Create(const AM: IMetrics);
begin
  FM := AM;
  inherited Create(False);
end;

procedure TCountThread.Execute;
var
  I: Integer;
begin
  for I := 1 to 500 do FM.Count('hits_total', ['k', 'v']);
end;

procedure TTestMetrics.SetUp;
begin
  FM := TMemoryMetrics.Create;
  FIM := FM;
end;

procedure TTestMetrics.TearDown;
begin
  FIM := nil;
  FM := nil;
end;

function TTestMetrics.Lines: TStringList;
begin
  Result := TStringList.Create;
  Result.Text := FIM.Render;
end;

procedure TTestMetrics.CountersAddUpPerLabelSet;
var
  L: TStringList;
begin
  FIM.Count('requests_total', ['method', 'GET', 'status', 200]);
  FIM.Count('requests_total', ['method', 'GET', 'status', 200]);
  FIM.Count('requests_total', ['method', 'POST', 'status', 201], 3);
  FIM.Count('plain_total', []);
  L := Lines;
  try
    CheckEquals('# TYPE plain_total counter', L[0]);
    CheckEquals('plain_total 1', L[1]);
    CheckEquals('# TYPE requests_total counter', L[2]);
    CheckEquals('requests_total{method="GET",status="200"} 2', L[3]);
    CheckEquals('requests_total{method="POST",status="201"} 3', L[4]);
  finally
    L.Free;
  end;
end;

procedure TTestMetrics.GaugesTakeTheLastValue;
var
  L: TStringList;
begin
  FIM.SetGauge('in_flight', [], 5);
  FIM.SetGauge('in_flight', [], 2);
  FIM.SetGauge('temp', ['room', 'a'], -1.5);
  L := Lines;
  try
    CheckEquals('# TYPE in_flight gauge', L[0]);
    CheckEquals('in_flight 2', L[1]);
    CheckEquals('temp{room="a"} -1.5', L[3]);
  finally
    L.Free;
  end;
end;

procedure TTestMetrics.HistogramsFillBucketsSumAndCount;
var
  S: string;
begin
  FIM.Observe('req_seconds', ['m', 'GET'], 0.004);
  FIM.Observe('req_seconds', ['m', 'GET'], 0.3);
  FIM.Observe('req_seconds', ['m', 'GET'], 99);
  S := FIM.Render;
  Check(Pos('# TYPE req_seconds histogram', S) > 0, S);
  Check(Pos('req_seconds_bucket{m="GET",le="0.005"} 1'#10, S) > 0, S);
  Check(Pos('req_seconds_bucket{m="GET",le="0.25"} 1'#10, S) > 0, S);
  Check(Pos('req_seconds_bucket{m="GET",le="0.5"} 2'#10, S) > 0, S);
  Check(Pos('req_seconds_bucket{m="GET",le="10"} 2'#10, S) > 0, S);
  Check(Pos('req_seconds_bucket{m="GET",le="+Inf"} 3'#10, S) > 0, S);
  Check(Pos('req_seconds_sum{m="GET"} 99.304'#10, S) > 0, S);
  Check(Pos('req_seconds_count{m="GET"} 3'#10, S) > 0, S);
  FIM.Observe('bare_seconds', [], 1);
  Check(Pos('bare_seconds_bucket{le="1"} 1'#10, FIM.Render) > 0);
  Check(Pos('bare_seconds_count 1'#10, FIM.Render) > 0);
end;

procedure TTestMetrics.OutputIsSortedAndTyped;
var
  A: string;
begin
  FIM.Count('b_total', []);
  FIM.Count('a_total', []);
  A := FIM.Render;
  Check(Pos('a_total', A) < Pos('b_total', A), A);
end;

procedure TTestMetrics.LabelValuesAreEscaped;
var
  S: string;
begin
  FIM.Count('x_total', ['v', 'a"b' + Chr(92) + 'c'#10'd']);
  S := FIM.Render;
  CheckEquals(1, Length(Trim(S)) - Length(StringReplace(Trim(S), #10, '', [rfReplaceAll])) , 'one newline between TYPE and the series: ' + S);
  Check(Pos('x_total{v="a' + Chr(92) + '"b' + Chr(92) + Chr(92) + 'c' + Chr(92) + 'nd"} 1', S) > 0, S);
end;

procedure TTestMetrics.BadNamesAndKindClashesRaise;
  procedure Bad(const AName: string; const ALabels: array of const);
  begin
    try
      FIM.Count(AName, ALabels);
      Fail('accepted ' + AName);
    except
      on EMetricsError do ;
    end;
  end;
begin
  Bad('', []);
  Bad('1abc', []);
  Bad('has space', []);
  Bad('a-b', []);
  Bad('ok', ['bad label', 1]);
  Bad('ok', ['1x', 1]);
  Bad('ok', ['__reserved', 1]);
  Check(ValidMetricName('http:requests_total'));
  FIM.Count('mix', []);
  try
    FIM.SetGauge('mix', [], 1);
    Fail('counter reused as gauge');
  except
    on EMetricsError do ;
  end;
  try
    FIM.Observe('mix', [], 1);
    Fail('counter reused as histogram');
  except
    on EMetricsError do ;
  end;
end;

procedure TTestMetrics.CountersCannotGoDown;
begin
  try
    FIM.Count('up_total', [], -1);
    Fail('negative delta');
  except
    on EMetricsError do ;
  end;
end;

procedure TTestMetrics.NewSeriesStopAtMaxSeries;
var
  I: Integer;
  S: string;
begin
  FM.MaxSeries := 3;
  for I := 1 to 10 do FIM.Count('c_total', ['id', I]);
  FIM.Count('c_total', ['id', 1]);              { an existing series still counts }
  S := FIM.Render;
  Check(Pos('c_total{id="1"} 2'#10, S) > 0, S);
  Check(Pos('c_total{id="4"}', S) = 0, 'dropped: ' + S);
  CheckEquals(7, FM.DroppedSeries);
  Check(Pos('castalia_metrics_dropped_series_total 7', S) > 0, S);
end;

procedure TTestMetrics.DecimalsUseADotWhateverTheLocale;
begin
  FIM.SetGauge('ratio', [], 0.25);
  Check(Pos('ratio 0.25'#10, FIM.Render) > 0, FIM.Render);
end;

procedure TTestMetrics.ManyThreadsLoseNothing;
var
  T: array[0..3] of TCountThread;
  I: Integer;
begin
  for I := 0 to 3 do T[I] := TCountThread.Create(FIM);
  for I := 0 to 3 do
  begin
    T[I].WaitFor;
    T[I].Free;
  end;
  Check(Pos('hits_total{k="v"} 2000'#10, FIM.Render) > 0, FIM.Render);
end;

initialization
  RegisterTest(TTestMetrics.Suite);

end.
