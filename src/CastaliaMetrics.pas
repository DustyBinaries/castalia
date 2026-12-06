unit CastaliaMetrics;

{$I Castalia.inc}

(* Metrics (ROADMAP phase 8, see docs/metrics.md): counters, gauges and histograms with
  labels, rendered in the Prometheus text format.

      Metrics := TMemoryMetrics.Create;                       // hold it in an IMetrics
      Metrics.Count('orders_total', ['status', 'paid']);      // +1
      Metrics.Count('bytes_total', [], 512);
      Metrics.SetGauge('queue_depth', [], 12);
      Metrics.Observe('checkout_seconds', [], 0.35);
      Text := Metrics.Render;

  Labels are name, value pairs like the log fields (an odd last name gets an empty value).
  Metric names are letters, digits, "_" and ":" (not starting with a digit), label names
  letters, digits and "_"; anything else raises EMetricsError, as does using one name for
  two kinds of metric. Label values are escaped in the output, so a client-controlled value
  cannot break the format.

  Cardinality: every distinct label set is a series kept in memory. Past MaxSeries (default
  1000) new series are dropped and counted in castalia_metrics_dropped_series_total, so a
  label fed from user input cannot exhaust memory. Do not label with paths, ids or
  anything unbounded.

  TMemoryMetrics is thread safe. IMetrics is also the hook for another backend: implement
  it and give it to TCastaliaApp.Metrics. *)

interface

uses
  SysUtils, Classes, SyncObjs, CastaliaStrings;

const
  DefaultMaxSeries = 1000;

type
  EMetricsError = class(Exception);

  IMetrics = interface
    ['{C2A41F68-9D07-4E53-B8A1-5F3D6E90B274}']
    procedure Count(const AName: TCString; const ALabels: array of const; ADelta: Double = 1);
    procedure SetGauge(const AName: TCString; const ALabels: array of const; AValue: Double);
    { A histogram of seconds (or any value): buckets 0.005 ... 10 and +Inf. }
    procedure Observe(const AName: TCString; const ALabels: array of const; AValue: Double);
    { Prometheus text exposition format, one metric family after another, sorted. }
    function Render: TCString;
  end;

  TMemoryMetrics = class(TInterfacedObject, IMetrics)
  private
    FLock: TCriticalSection;
    FSeries: TStringList;      { "name|labels" -> TSeries, sorted, owned }
    FKinds: TStringList;       { name -> kind letter }
    FMaxSeries: Integer;
    FDropped: Int64;
    function Find(const AName: TCString; const ALabels: array of const; AKind: Char;
      out ALabelText: string): TObject;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Count(const AName: TCString; const ALabels: array of const; ADelta: Double = 1);
    procedure SetGauge(const AName: TCString; const ALabels: array of const; AValue: Double);
    procedure Observe(const AName: TCString; const ALabels: array of const; AValue: Double);
    function Render: TCString;
    { Series dropped because of MaxSeries. }
    function DroppedSeries: Int64;
    property MaxSeries: Integer read FMaxSeries write FMaxSeries;
  end;

function ValidMetricName(const AName: string): Boolean;
function ValidLabelName(const AName: string): Boolean;

implementation

uses
  Windows;

const
  BucketCount = 11;
  Bounds: array[0..BucketCount - 1] of Double =
    (0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10);
  BoundText: array[0..BucketCount - 1] of string =
    ('0.005', '0.01', '0.025', '0.05', '0.1', '0.25', '0.5', '1', '2.5', '5', '10');

type
  TSeries = class
  public
    Name: string;
    Labels: string;              { rendered: a="b",c="d" }
    Kind: Char;                  { c, g, h }
    Value: Double;               { counter, gauge }
    Buckets: array[0..BucketCount - 1] of Int64;   { cumulative at render time }
    Total: Int64;
    Sum: Double;
  end;

function ValidMetricName(const AName: string): Boolean;
var
  I: Integer;
begin
  Result := AName <> '';
  if not Result then Exit;
  if AName[1] in ['0'..'9'] then Result := False;
  for I := 1 to Length(AName) do
    if not (AName[I] in ['a'..'z', 'A'..'Z', '0'..'9', '_', ':']) then Result := False;
end;

function ValidLabelName(const AName: string): Boolean;
var
  I: Integer;
begin
  Result := (AName <> '') and not (AName[1] in ['0'..'9']);
  for I := 1 to Length(AName) do
    if not (AName[I] in ['a'..'z', 'A'..'Z', '0'..'9', '_']) then Result := False;
  if Copy(AName, 1, 2) = '__' then Result := False;      { reserved }
end;

function Num(AValue: Double): string;
var
  FS: TFormatSettings;
begin
  GetLocaleFormatSettings(LOCALE_USER_DEFAULT, FS);
  FS.DecimalSeparator := '.';
  if (Frac(AValue) = 0) and (Abs(AValue) < 1E15) then
    Result := FloatToStr(AValue, FS)
  else
    Result := FloatToStrF(AValue, ffGeneral, 15, 0, FS);
end;

function EscapeLabel(const S: string): string;
var
  I: Integer;
  BS: string;
begin
  BS := Chr(92);
  Result := '';
  for I := 1 to Length(S) do
    case S[I] of
      '"': Result := Result + BS + '"';
      #10: Result := Result + BS + 'n';
      #13: Result := Result + BS + 'n';
    else
      if S[I] = BS then Result := Result + BS + BS
      else if S[I] < ' ' then Result := Result + ' '
      else Result := Result + S[I];
    end;
end;

function RenderLabels(const AValues: array of const): string;
var
  I: Integer;
  Name, Value: TCString;
begin
  Result := '';
  I := 0;
  while I <= High(AValues) do
  begin
    if not VarRecToCStr(AValues[I], Name) then Name := '?';
    Value := '';
    if I + 1 <= High(AValues) then
      if not VarRecToCStr(AValues[I + 1], Value) then Value := '?';
    if not ValidLabelName(Name) then
      raise EMetricsError.Create('Bad label name "' + Copy(Name, 1, 40) + '"');
    if Result <> '' then Result := Result + ',';
    Result := Result + Name + '="' + EscapeLabel(Value) + '"';
    Inc(I, 2);
  end;
end;

{ TMemoryMetrics }

constructor TMemoryMetrics.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FSeries := TStringList.Create;
  FSeries.Sorted := True;
  FSeries.Duplicates := dupError;
  FKinds := TStringList.Create;
  FKinds.Sorted := True;
  FMaxSeries := DefaultMaxSeries;
end;

destructor TMemoryMetrics.Destroy;
var
  I: Integer;
begin
  for I := 0 to FSeries.Count - 1 do FSeries.Objects[I].Free;
  FSeries.Free;
  FKinds.Free;
  FLock.Free;
  inherited Destroy;
end;

{ The series for name+labels, created when new; nil when dropped by MaxSeries. Lock held. }
function TMemoryMetrics.Find(const AName: TCString; const ALabels: array of const;
  AKind: Char; out ALabelText: string): TObject;
var
  Key: string;
  I: Integer;
  S: TSeries;
begin
  if not ValidMetricName(AName) then
    raise EMetricsError.Create('Bad metric name "' + Copy(AName, 1, 60) + '"');
  ALabelText := RenderLabels(ALabels);
  I := FKinds.IndexOf(AName);
  if I >= 0 then
  begin
    if FKinds.Objects[I] <> TObject(Ord(AKind)) then
      raise EMetricsError.Create('Metric "' + AName + '" is already used as another kind');
  end
  else
    FKinds.AddObject(AName, TObject(Ord(AKind)));
  Key := AName + '|' + ALabelText;
  I := FSeries.IndexOf(Key);
  if I >= 0 then
  begin
    Result := FSeries.Objects[I];
    Exit;
  end;
  if (FMaxSeries > 0) and (FSeries.Count >= FMaxSeries) then
  begin
    Inc(FDropped);
    Result := nil;
    Exit;
  end;
  S := TSeries.Create;
  S.Name := AName;
  S.Labels := ALabelText;
  S.Kind := AKind;
  FSeries.AddObject(Key, S);
  Result := S;
end;

procedure TMemoryMetrics.Count(const AName: TCString; const ALabels: array of const;
  ADelta: Double);
var
  S: TObject;
  L: string;
begin
  if ADelta < 0 then raise EMetricsError.Create('A counter cannot go down');
  FLock.Enter;
  try
    S := Find(AName, ALabels, 'c', L);
    if S <> nil then TSeries(S).Value := TSeries(S).Value + ADelta;
  finally
    FLock.Leave;
  end;
end;

procedure TMemoryMetrics.SetGauge(const AName: TCString; const ALabels: array of const;
  AValue: Double);
var
  S: TObject;
  L: string;
begin
  FLock.Enter;
  try
    S := Find(AName, ALabels, 'g', L);
    if S <> nil then TSeries(S).Value := AValue;
  finally
    FLock.Leave;
  end;
end;

procedure TMemoryMetrics.Observe(const AName: TCString; const ALabels: array of const;
  AValue: Double);
var
  S: TObject;
  L: string;
  I: Integer;
begin
  FLock.Enter;
  try
    S := Find(AName, ALabels, 'h', L);
    if S = nil then Exit;
    for I := 0 to BucketCount - 1 do
      if AValue <= Bounds[I] then
      begin
        Inc(TSeries(S).Buckets[I]);
        Break;
      end;
    Inc(TSeries(S).Total);
    TSeries(S).Sum := TSeries(S).Sum + AValue;
  finally
    FLock.Leave;
  end;
end;

function TMemoryMetrics.DroppedSeries: Int64;
begin
  FLock.Enter;
  try
    Result := FDropped;
  finally
    FLock.Leave;
  end;
end;

function TMemoryMetrics.Render: TCString;
var
  I, B: Integer;
  S: TSeries;
  Last, Braces, Prefix: string;
  Cum: Int64;
begin
  Result := '';
  FLock.Enter;
  try
    Last := '';
    for I := 0 to FSeries.Count - 1 do
    begin
      S := TSeries(FSeries.Objects[I]);
      if S.Name <> Last then
      begin
        Last := S.Name;
        case S.Kind of
          'c': Result := Result + '# TYPE ' + S.Name + ' counter'#10;
          'g': Result := Result + '# TYPE ' + S.Name + ' gauge'#10;
        else
          Result := Result + '# TYPE ' + S.Name + ' histogram'#10;
        end;
      end;
      if S.Labels <> '' then Braces := '{' + S.Labels + '}' else Braces := '';
      if S.Kind <> 'h' then
        Result := Result + S.Name + Braces + ' ' + Num(S.Value) + #10
      else
      begin
        if S.Labels <> '' then Prefix := S.Labels + ',' else Prefix := '';
        Cum := 0;
        for B := 0 to BucketCount - 1 do
        begin
          Cum := Cum + S.Buckets[B];
          Result := Result + S.Name + '_bucket{' + Prefix + 'le="' + BoundText[B] + '"} ' +
            IntToStr(Cum) + #10;
        end;
        Result := Result + S.Name + '_bucket{' + Prefix + 'le="+Inf"} ' + IntToStr(S.Total) + #10;
        Result := Result + S.Name + '_sum' + Braces + ' ' + Num(S.Sum) + #10;
        Result := Result + S.Name + '_count' + Braces + ' ' + IntToStr(S.Total) + #10;
      end;
    end;
    if FDropped > 0 then
      Result := Result + '# TYPE castalia_metrics_dropped_series_total counter'#10 +
        'castalia_metrics_dropped_series_total ' + IntToStr(FDropped) + #10;
  finally
    FLock.Leave;
  end;
end;

end.
