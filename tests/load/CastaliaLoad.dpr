program CastaliaLoad;

{ Load and soak test: starts a TCastaliaApp on localhost, hammers it from N client threads
  (Indy keep-alive connections) with a mix of requests, then reports throughput, latency
  percentiles, errors and heap growth between rounds. Exit code 1 on request errors or when
  the heap keeps growing after the warm-up round. Built with -DLEAKCHECK it also runs under
  FastMM in full debug mode, which reports leaks at exit (see docs/loadtest.md).

    CastaliaLoad [-c 8] [-n 2000] [-rounds 3] [-port 0] [-maxgrowth 512] [-accesslog]
                 [-only 0..4]

  -only 0 plain, 1 json item, 2 page (Glass Bead), 3 form post, 4 handler that raises (500)
  instead of the mix. -c threads, -n requests per thread and round, -maxgrowth KB allowed per round after the
  first. The clients run in the same process, so numbers are lower than against a separate
  load generator: use them to compare runs, not as absolute figures. }

{$APPTYPE CONSOLE}

uses
  {$IFDEF LEAKCHECK}FastMM4,{$ENDIF}
  SysUtils, Classes, Windows, IdHTTP, CastaliaStrings, CastaliaHttp, CastaliaApp,
  CastaliaGlassBead, CastaliaLog, CastaliaMetrics, CastaliaJson;

type
  TRoutes = class
  private
    FPage: TGlassTemplate;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Plain(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Item(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Page(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Echo(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Boom(Req: TCastaliaRequest; Res: TCastaliaResponse);
  end;

  TLatencies = array of Int64;

  TClient = class(TThread)
  private
    FPort: Word;
    FCount: Integer;
    FSeed: Integer;
  protected
    procedure Execute; override;
  public
    Micros: TLatencies;
    Errors: Integer;
    constructor Create(APort: Word; ACount, ASeed: Integer);
  end;

var
  Freq: Int64;
  OnlyKind: Integer = -1;

constructor TRoutes.Create;
begin
  inherited Create;
  FPage := TGlassTemplate.Create('<ul>@foreach(rows as r)<li>{{ r.name }} = {{ r.value }}</li>@endforeach</ul>', 'load');
end;

destructor TRoutes.Destroy;
begin
  FPage.Free;
  inherited Destroy;
end;

procedure TRoutes.Plain(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Text(200, 'hello');
end;

procedure TRoutes.Item(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Json(200, '{"id":' + IntToStr(StrToIntDef(Req.Route('id'), 0)) + ',"name":"item"}');
end;

procedure TRoutes.Page(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Data, Rows: TGlassValue;
  I: Integer;
  M: TGlassValue;
begin
  Data := TGlassValue.Create(gkMap);
  try
    Rows := Data.NewList('rows');
    for I := 1 to 20 do
    begin
      M := Rows.AddMap;
      M.SetStr('name', 'row' + IntToStr(I));
      M.SetInt('value', I * I);
    end;
    Res.Html(200, FPage.Render(Data));
  finally
    Data.Free;
  end;
end;

procedure TRoutes.Echo(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Json(200, '{"a":' + JsonStr(Req.Form('a', '')) + '}');
end;

procedure TRoutes.Boom(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  raise Exception.Create('load test failure');   { the 500 path must not leak either }
end;

function Now_: Int64;
begin
  QueryPerformanceCounter(Result);
end;

constructor TClient.Create(APort: Word; ACount, ASeed: Integer);
begin
  FPort := APort;
  FCount := ACount;
  FSeed := ASeed;
  SetLength(Micros, ACount);
  inherited Create(False);
end;

procedure TClient.Execute;
var
  H: TIdHTTP;
  I, Kind: Integer;
  T0: Int64;
  Base: string;
  Form: TStringList;
  Body: string;
begin
  Base := 'http://127.0.0.1:' + IntToStr(FPort);
  H := TIdHTTP.Create(nil);
  Form := TStringList.Create;
  try
    H.ConnectTimeout := 5000;
    H.ReadTimeout := 10000;
    H.HTTPOptions := H.HTTPOptions - [hoKeepOrigProtocol];
    for I := 0 to FCount - 1 do
    begin
      if OnlyKind >= 0 then Kind := OnlyKind else Kind := (I + FSeed) mod 5;
      T0 := Now_;
      try
        case Kind of
          0: Body := H.Get(Base + '/plain');
          1: Body := H.Get(Base + '/items/' + IntToStr(I));
          2: Body := H.Get(Base + '/page');
          3:
            begin
              Form.Clear;
              Form.Add('a=value ' + IntToStr(I));
              Body := H.Post(Base + '/echo', Form);
            end;
        else
          try
            Body := H.Get(Base + '/boom');
            Inc(Errors);                       { should have been a 500 }
          except
            on E: EIdHTTPProtocolException do
              if E.ErrorCode <> 500 then Inc(Errors);
          end;
        end;
      except
        on E: Exception do Inc(Errors);
      end;
      Micros[I] := ((Now_ - T0) * 1000000) div Freq;
    end;
  finally
    Form.Free;
    H.Free;
  end;
end;

procedure SortInts(var A: TLatencies; L, R: Integer);
var
  I, J: Integer;
  P, T: Int64;
begin
  I := L;
  J := R;
  P := A[(L + R) div 2];
  repeat
    while A[I] < P do Inc(I);
    while A[J] > P do Dec(J);
    if I <= J then
    begin
      T := A[I]; A[I] := A[J]; A[J] := T;
      Inc(I);
      Dec(J);
    end;
  until I > J;
  if L < J then SortInts(A, L, J);
  if I < R then SortInts(A, I, R);
end;

function ArgInt(const AName: string; ADefault: Integer): Integer;
var
  I: Integer;
begin
  Result := ADefault;
  for I := 1 to ParamCount - 1 do
    if ParamStr(I) = AName then Result := StrToIntDef(ParamStr(I + 1), ADefault);
end;

function HasArg(const AName: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to ParamCount do
    if ParamStr(I) = AName then Result := True;
end;

type
  TProcessMemoryCounters = record
    cb, PageFaultCount: DWORD;
    PeakWorkingSetSize, WorkingSetSize, QuotaPeakPagedPoolUsage, QuotaPagedPoolUsage,
    QuotaPeakNonPagedPoolUsage, QuotaNonPagedPoolUsage, PagefileUsage,
    PeakPagefileUsage: Cardinal;
  end;

function GetProcessMemoryInfo(AProcess: THandle; var ACounters: TProcessMemoryCounters;
  ASize: DWORD): BOOL; stdcall; external 'psapi.dll';

{ Private bytes of the process (commit charge): works with any memory manager, unlike
  GetHeapStatus, which FastMM's full debug mode does not fill in. }
function Heap: Integer;
var
  C: TProcessMemoryCounters;
begin
  FillChar(C, SizeOf(C), 0);
  C.cb := SizeOf(C);
  if GetProcessMemoryInfo(GetCurrentProcess, C, SizeOf(C)) then
    Result := C.PagefileUsage
  else
    Result := 0;
end;

var
  Threads, PerThread, Rounds, Port, MaxGrowthKb, Round_, I, K, Total, Errors, Tries: Integer;
  App: TCastaliaApp;
  Routes: TRoutes;
  Clients: array of TClient;
  All: TLatencies;
  T0, T1: Int64;
  Secs: Double;
  HeapAfter: array of Integer;
  Started, Failed: Boolean;
  Logger: TLogger;
begin
  QueryPerformanceFrequency(Freq);
  Threads := ArgInt('-c', 8);
  PerThread := ArgInt('-n', 2000);
  Rounds := ArgInt('-rounds', 3);
  Port := ArgInt('-port', 0);
  MaxGrowthKb := ArgInt('-maxgrowth', 512);
  Failed := False;
  OnlyKind := ArgInt('-only', -1);
  Randomize;
  Routes := TRoutes.Create;
  App := nil;
  try
    Started := False;
    for Tries := 1 to 20 do
    begin
      if (Port = 0) or (Tries > 1) then K := 38000 + Random(2000) else K := Port;
      App := TCastaliaApp.Create(K);
      App.Router.Get('/plain', Routes.Plain);
      App.Router.Get('/items/:id', Routes.Item);
      App.Router.Get('/page', Routes.Page);
      App.Router.Post('/echo', Routes.Echo);
      App.Router.Get('/boom', Routes.Boom);
      Logger := TLogger.Create;                     { errors only: /boom would flood the console }
      Logger.MinLevel := llError;
      App.Logger := Logger;
      App.Metrics := TMemoryMetrics.Create;
      App.AccessLog := HasArg('-accesslog');
      try
        App.Start;
        Port := K;
        Started := True;
        Break;
      except
        FreeAndNil(App);
      end;
    end;
    if not Started then
    begin
      WriteLn('could not start a server');
      Halt(2);
    end;
    WriteLn(Format('server on port %d, %d clients x %d requests x %d rounds',
      [Port, Threads, PerThread, Rounds]));
    SetLength(HeapAfter, Rounds);
    for Round_ := 1 to Rounds do
    begin
      SetLength(Clients, Threads);
      T0 := Now_;
      for I := 0 to Threads - 1 do Clients[I] := TClient.Create(Port, PerThread, I);
      Total := 0;
      Errors := 0;
      for I := 0 to Threads - 1 do
      begin
        Clients[I].WaitFor;
        Inc(Errors, Clients[I].Errors);
        Inc(Total, PerThread);
      end;
      T1 := Now_;
      Secs := (T1 - T0) / Freq;
      SetLength(All, Total);
      K := 0;
      for I := 0 to Threads - 1 do
      begin
        Move(Clients[I].Micros[0], All[K], PerThread * SizeOf(Int64));
        Inc(K, PerThread);
        Clients[I].Free;
      end;
      SortInts(All, 0, Total - 1);
      Sleep(300);                                    { let closed connections' threads go }
      HeapAfter[Round_ - 1] := Heap;
      WriteLn(Format('round %d: %d requests in %.2f s = %.0f req/s, errors %d, ' +
        'p50 %.1f ms, p95 %.1f ms, p99 %.1f ms, max %.1f ms, private %d KB',
        [Round_, Total, Secs, Total / Secs, Errors, All[Total div 2] / 1000,
         All[(Total * 95) div 100] / 1000, All[(Total * 99) div 100] / 1000,
         All[Total - 1] / 1000, HeapAfter[Round_ - 1] div 1024]));
      if Errors > 0 then Failed := True;
      if (Round_ > 2) and
         ((HeapAfter[Round_ - 1] - HeapAfter[1]) div 1024 > MaxGrowthKb * (Round_ - 2)) then
      begin
        WriteLn(Format('  private memory grew %d KB since round 2 (allowed %d KB per round)',
          [(HeapAfter[Round_ - 1] - HeapAfter[1]) div 1024, MaxGrowthKb]));
        Failed := True;
      end;
    end;
    WriteLn;
    WriteLn(App.Metrics.Render);
  finally
    App.Free;
    Routes.Free;
    Clients := nil;                  { program-level arrays would show as leaks }
    All := nil;
    HeapAfter := nil;
  end;
  if Failed then
  begin
    WriteLn('FAILED');
    Halt(1);
  end;
  WriteLn('OK');
end.
