unit CastaliaApp;

{$I Castalia.inc}

interface

uses
  Classes, SysUtils, SyncObjs,
  IdCustomHTTPServer, IdHTTPServer, IdContext, IdHeaderList,
  CastaliaStrings, CastaliaContainer, CastaliaHttp, CastaliaRouter,
  CastaliaGlassBead, CastaliaScheduler, CastaliaQueue, CastaliaLog, CastaliaMetrics,
  CastaliaConfig;

type
  ETlsError = class(Exception);

  { Runs after the handler, with the final response, before it is sent. }
  TCastaliaFinishProc = procedure(Req: TCastaliaRequest; Res: TCastaliaResponse) of object;

  { Renders an error response: Res already holds the JSON error (Res.Status,
    Res.ErrorMessage); replace it to change what the client sees (Res.Html, ...). }
  TCastaliaErrorProc = procedure(Req: TCastaliaRequest; Res: TCastaliaResponse) of object;

  TCastaliaApp = class
  private
    FFinishers: array of TCastaliaFinishProc;
    FServer: TIdHTTPServer;
    FRouter: TCastaliaRouter;
    FContainer: TCastaliaContainer;
    FLogger: ILogger;
    FMetrics: IMetrics;
    FAccessLog: Boolean;
    FInFlight: Integer;
    FDraining: Boolean;
    FSecure: Boolean;
    FTlsPassword: string;
    FHstsMaxAge: Integer;
    FSecurityHeaders: Boolean;
    FContentSecurityPolicy: string;
    FShutdownTimeoutMs: Integer;
    FScheduler: IScheduler;
    FWorker: IJobWorker;
    FDebug: Boolean;
    FMaxBodyBytes: Integer;
    FReadTimeoutMs: Integer;
    FCompression: Boolean;
    FCompressMinBytes: Integer;
    FErrorViews: TGlassEngine;
    FOnRenderError: TCastaliaErrorProc;
    function GetKeepAlive: Boolean;
    procedure SetKeepAlive(AValue: Boolean);
    function GetMaxConnections: Integer;
    procedure SetMaxConnections(AValue: Integer);
    procedure HandleCommand(AContext: TIdContext;
      ARequestInfo: TIdHTTPRequestInfo; AResponseInfo: TIdHTTPResponseInfo);
    procedure ServerConnect(AContext: TIdContext);
    procedure ServerHeadersAvailable(AContext: TIdContext; const AUri: string;
      AHeaders: TIdHeaderList; var VContinueProcessing: Boolean);
    procedure ServerHeadersBlocked(AContext: TIdContext; AHeaders: TIdHeaderList;
      var VResponseNo: Integer; var VResponseText, VContentText: string);
    procedure ServerCreatePostStream(AContext: TIdContext; AHeaders: TIdHeaderList;
      var VPostStream: TStream);
    procedure LogError(const ALine: TCString);
    procedure TlsPassword(var APassword: string);
    procedure ServerException(AContext: TIdContext; AException: Exception);
    procedure ServerQuerySslPort(APort: Word; var VUseSSL: Boolean);
    procedure ApplySecurityHeaders(Res: TCastaliaResponse);
    procedure Dispatch(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Observe(Req: TCastaliaRequest; Res: TCastaliaResponse; ASeconds: Double);
    procedure RenderErrorPage(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure DefaultErrorPage(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure ApplyCompression(Req: TCastaliaRequest; Res: TCastaliaResponse);
  public
    constructor Create(APort: Word);
    destructor Destroy; override;
    { Freezes the router (no routes or middleware can be added afterwards) and starts
      listening. }
    procedure Start;
    { Stops serving: marks the app Draining (Health answers 503 so a load balancer
      moves away), waits up to ShutdownTimeoutMs for requests that are running, then
      stops the worker, the scheduler and the server. Safe to call twice. }
    procedure Stop;
    { Serves HTTPS (TLS 1.1 and 1.2) instead of HTTP on this port, through Indy's OpenSSL
      handler. Call before Start. ACertFile is a PEM certificate (with its chain after
      it), AKeyFile the PEM private key (the same file is fine); AKeyPassword opens an
      encrypted key; ALibPath is the folder of the 32-bit OpenSSL 1.0.x DLLs
      (libeay32.dll, ssleay32.dll) when they are not next to the program. Raises
      ETlsError when a file or the DLLs are missing, so a typo does not start a plain
      server by accident. See docs/tls.md. }
    procedure EnableTls(const ACertFile, AKeyFile: string;
      const AKeyPassword: string = ''; const ALibPath: string = '');
    { Registers a procedure to run after every request (the counterpart of
      Router.Use, which runs before): saving a session and writing its cookie, for
      example. Finishers run in REVERSE registration order, so the middleware added
      first is finished last. They also run after an error response. If one raises,
      the response becomes a 500. Register at startup, before Start. }
    procedure AddFinisher(AFinisher: TCastaliaFinishProc);
    { Routes one request with its own service scope. Called by the Indy handler;
      public so it can be exercised without a live server. Never raises. }
    procedure Handle(Req: TCastaliaRequest; Res: TCastaliaResponse);

    { built-in middleware / handlers }
    procedure CorsMiddleware(Req: TCastaliaRequest; Res: TCastaliaResponse;
      var Proceed: Boolean);
    procedure LogMiddleware(Req: TCastaliaRequest; Res: TCastaliaResponse;
      var Proceed: Boolean);
    procedure Health(Req: TCastaliaRequest; Res: TCastaliaResponse);

    { Server tuning. Set before Start.

      MaxBodyBytes     largest request body accepted (default 8 MB, 0 = unlimited).
                       A bigger Content-Length gets a 413 before the body is read; a
                       chunked body is cut off once it passes the limit. Uploads sit
                       in memory, so size this to what your app really needs.
      ReadTimeoutMs    how long a connection may stay silent, while a request arrives
                       or while it waits for the next one on a keep-alive connection
                       (default 30000, 0 = forever). Frees slow or abandoned clients'
                       threads.
      KeepAlive        reuse connections (default True; Indy's own default is False).
      MaxConnections   simultaneous connections, 0 = unlimited (the default). Indy
                       closes the extra ones at once.
      Compression      gzip responses (default False). Only when the client accepts
                       it, the body is at least CompressMinBytes (default 1024) and
                       the type is text, JSON, JavaScript, XML or SVG; adds
                       Vary: Accept-Encoding. File responses (SendFile, static files)
                       are not compressed: let nginx/Caddy do that. Caveat: compressed
                       pages that echo a secret next to attacker-controlled input can
                       leak it (BREACH); the CSRF token in the todo example's pages is
                       the kind of secret to think about. Off by default for that
                       reason. }
    property MaxBodyBytes: Integer read FMaxBodyBytes write FMaxBodyBytes;
    property ReadTimeoutMs: Integer read FReadTimeoutMs write FReadTimeoutMs;
    property KeepAlive: Boolean read GetKeepAlive write SetKeepAlive;
    property MaxConnections: Integer read GetMaxConnections write SetMaxConnections;
    property Compression: Boolean read FCompression write FCompression;
    property CompressMinBytes: Integer read FCompressMinBytes write FCompressMinBytes;

    { Error responses. When a request ends in an error made with Res.Error (404, 405,
      a raised EHttpError, a 500...), a client that WantsHtml (a browser navigation)
      gets a page instead of JSON:
        1. OnRenderError, if set, is called for every such error (HTML client or
           not) and may rewrite the response;
        2. otherwise ErrorViews, if set, renders the view "errors.<status>" (e.g.
           errors.404), else "errors.error", with status, reason and message in
           the data map;
        3. otherwise a small built-in page.
      JSON clients keep the JSON error body unless OnRenderError changes it. }
    property ErrorViews: TGlassEngine read FErrorViews write FErrorViews;
    property OnRenderError: TCastaliaErrorProc read FOnRenderError write FOnRenderError;
    { When True a 500 reports the exception class and message (never leave it on in
      production: messages can reveal paths, SQL and so on). Default False: the
      client gets "Internal server error" and the details go to the log either way. }
    property Debug: Boolean read FDebug write FDebug;

    { Logging and metrics (docs/logging.md, docs/metrics.md).
      Logger        where the app writes: errors, LogMiddleware lines, the access log.
                    Default: the console in the classic "hh:nn:ss  message" format.
                    Replace it (or add sinks to a TLogger) for files or JSON. Never nil.
      AccessLog     one Info line per request: method, path, status, ms, id (default
                    False; the query string is never logged, it may hold secrets).
      Metrics       nil by default. When set, every request counts in
                    http_requests_total (method, status) and
                    http_request_duration_seconds (method), and the number of
                    running requests is the gauge http_requests_in_flight. Method is
                    "OTHER" when not a standard verb and there is no path label, so
                    clients cannot inflate the number of series.
      InFlight      requests being handled now.
      Draining      True once Stop began; Health answers 503.
      ShutdownTimeoutMs  how long Stop waits for running requests (default 5000). }
    property Logger: ILogger read FLogger write FLogger;
    property AccessLog: Boolean read FAccessLog write FAccessLog;
    property Metrics: IMetrics read FMetrics write FMetrics;
    property InFlight: Integer read FInFlight;
    property Draining: Boolean read FDraining;
    { True after EnableTls. }
    property Secure: Boolean read FSecure;
    { Seconds for a Strict-Transport-Security header on responses to TLS requests
      (0 = none, the default). Browsers then refuse plain http for the host for that
      long: turn it on once https works for good. }
    property HstsMaxAge: Integer read FHstsMaxAge write FHstsMaxAge;
    { Default response headers (default True): X-Content-Type-Options: nosniff,
      X-Frame-Options: SAMEORIGIN and Referrer-Policy: same-origin, each only when the
      handler did not set that header itself. Set False if the app is meant to be
      framed by other sites. ContentSecurityPolicy, when not empty, is sent the same way
      (no default: a good policy depends on the pages, see docs/security.md). }
    property SecurityHeaders: Boolean read FSecurityHeaders write FSecurityHeaders;
    property ContentSecurityPolicy: string read FContentSecurityPolicy write FContentSecurityPolicy;
    property ShutdownTimeoutMs: Integer read FShutdownTimeoutMs write FShutdownTimeoutMs;

    { Optional. Start starts it once the server is listening; Stop stops it first and
      waits for a task that is running. }
    property Scheduler: IScheduler read FScheduler write FScheduler;
    { Optional, like Scheduler: a background job worker (CastaliaQueue), started after the
      server and stopped before it. }
    property Worker: IJobWorker read FWorker write FWorker;
    property Router: TCastaliaRouter read FRouter;
    { Register services at startup, before Start. }
    property Container: TCastaliaContainer read FContainer;
  end;

{ Reads tls.cert (PEM; empty = no TLS, returns False), tls.key (default: the cert file),
  tls.key_password, tls.ssl_lib_path and tls.hsts_max_age, and calls EnableTls. }
function EnableTlsFromConfig(AApp: TCastaliaApp; AConfig: TCastaliaConfig): Boolean;

implementation

uses
  Windows, IdSSLOpenSSL, IdSSLOpenSSLHeaders, CastaliaJson, CastaliaGzip, CastaliaCrypto;

function CleanRequestId(const AValue: string): Boolean;
var
  I: Integer;
begin
  Result := (AValue <> '') and (Length(AValue) <= 64);
  if not Result then Exit;
  for I := 1 to Length(AValue) do
    if not (AValue[I] in ['a'..'z', 'A'..'Z', '0'..'9', '.', '_', '-']) then
    begin
      Result := False;
      Exit;
    end;
end;

function MetricMethod(const AMethod: string): string;
begin
  Result := UpperCase(AMethod);
  if (Result <> 'GET') and (Result <> 'HEAD') and (Result <> 'POST') and
     (Result <> 'PUT') and (Result <> 'PATCH') and (Result <> 'DELETE') and
     (Result <> 'OPTIONS') then
    Result := 'OTHER';
end;

constructor TCastaliaApp.Create(APort: Word);
var
  Lg: TLogger;
begin
  inherited Create;
  FRouter := TCastaliaRouter.Create;
  FContainer := TCastaliaContainer.Create;
  Lg := TLogger.Create;
  Lg.AddSink(TConsoleSink.Create(lfText));
  FLogger := Lg;
  FShutdownTimeoutMs := 5000;
  FSecurityHeaders := True;
  FMaxBodyBytes := 8 * 1024 * 1024;
  FReadTimeoutMs := 30000;
  FCompressMinBytes := 1024;
  FServer := TIdHTTPServer.Create(nil);
  FServer.DefaultPort := APort;
  FServer.ServerSoftware := 'Castalia';   { not the Indy version }
  FServer.KeepAlive := True;
  FServer.OnCommandGet := HandleCommand;
  FServer.OnCommandOther := HandleCommand;   { PUT / DELETE / PATCH / OPTIONS }
  FServer.OnConnect := ServerConnect;
  FServer.OnHeadersAvailable := ServerHeadersAvailable;
  FServer.OnHeadersBlocked := ServerHeadersBlocked;
  FServer.OnCreatePostStream := ServerCreatePostStream;
  FServer.OnException := ServerException;
  FServer.OnQuerySSLPort := ServerQuerySslPort;
end;

function TCastaliaApp.GetKeepAlive: Boolean;
begin
  Result := FServer.KeepAlive;
end;

procedure TCastaliaApp.SetKeepAlive(AValue: Boolean);
begin
  FServer.KeepAlive := AValue;
end;

function TCastaliaApp.GetMaxConnections: Integer;
begin
  Result := FServer.MaxConnections;
end;

procedure TCastaliaApp.SetMaxConnections(AValue: Integer);
begin
  FServer.MaxConnections := AValue;
end;

procedure TCastaliaApp.ServerConnect(AContext: TIdContext);
begin
  if FReadTimeoutMs > 0 then
    AContext.Connection.IOHandler.ReadTimeout := FReadTimeoutMs;
end;

procedure TCastaliaApp.ServerHeadersAvailable(AContext: TIdContext;
  const AUri: string; AHeaders: TIdHeaderList; var VContinueProcessing: Boolean);
var
  Len: Int64;
begin
  if FMaxBodyBytes <= 0 then Exit;
  Len := StrToInt64Def(Trim(AHeaders.Values['Content-Length']), 0);
  if Len > FMaxBodyBytes then
    VContinueProcessing := False;         { ServerHeadersBlocked answers 413 }
end;

procedure TCastaliaApp.ServerHeadersBlocked(AContext: TIdContext;
  AHeaders: TIdHeaderList; var VResponseNo: Integer;
  var VResponseText, VContentText: string);
begin
  { the only reason we block headers is a body over MaxBodyBytes }
  VResponseNo := 413;
  VResponseText := 'Payload Too Large';
  VContentText := 'Request body too large';       { Indy sends it as text/html }
end;

type
  { A post-body buffer that refuses to grow past a limit: stops a chunked body
    (which has no Content-Length to check up front) from filling memory. }
  TLimitedBodyStream = class(TMemoryStream)
  private
    FLimit: Integer;
  public
    constructor Create(ALimit: Integer);
    function Write(const Buffer; Count: Longint): Longint; override;
  end;

constructor TLimitedBodyStream.Create(ALimit: Integer);
begin
  inherited Create;
  FLimit := ALimit;
end;

function TLimitedBodyStream.Write(const Buffer; Count: Longint): Longint;
begin
  if Int64(Position) + Count > FLimit then
    raise EHttpError.Create(413, 'Request body too large');
  Result := inherited Write(Buffer, Count);
end;

procedure TCastaliaApp.ServerCreatePostStream(AContext: TIdContext;
  AHeaders: TIdHeaderList; var VPostStream: TStream);
begin
  if FMaxBodyBytes > 0 then
    VPostStream := TLimitedBodyStream.Create(FMaxBodyBytes);
end;

destructor TCastaliaApp.Destroy;
begin
  Stop;
  FServer.Free;
  FRouter.Free;
  FContainer.Free;
  inherited Destroy;
end;

procedure TCastaliaApp.Start;
begin
  FRouter.Freeze;
  FDraining := False;
  FServer.Active := True;
  if FScheduler <> nil then FScheduler.Start;
  if FWorker <> nil then FWorker.Start;
end;

procedure TCastaliaApp.Stop;
var
  Waited: Integer;
begin
  if FServer.Active then
  begin
    FDraining := True;
    Waited := 0;
    while (FInFlight > 0) and (Waited < FShutdownTimeoutMs) do
    begin
      Sleep(10);
      Inc(Waited, 10);
    end;
  end;
  if FWorker <> nil then FWorker.Stop;
  if FScheduler <> nil then FScheduler.Stop;
  if FServer.Active then
    FServer.Active := False;
end;

procedure TCastaliaApp.TlsPassword(var APassword: string);
begin
  APassword := FTlsPassword;
end;

{ A client that gives up during the handshake, or speaks plain http to the TLS port, is
  routine on the internet: debug level only. }
procedure TCastaliaApp.ServerException(AContext: TIdContext; AException: Exception);
begin
  if FLogger <> nil then
    FLogger.Debug('connection: ' + AException.ClassName + ': ' + AException.Message);
end;

{ Indy would only switch TLS on for port 443 by itself. }
procedure TCastaliaApp.ServerQuerySslPort(APort: Word; var VUseSSL: Boolean);
begin
  VUseSSL := FSecure;
end;

procedure TCastaliaApp.EnableTls(const ACertFile, AKeyFile, AKeyPassword, ALibPath: string);
var
  IO: TIdServerIOHandlerSSLOpenSSL;
begin
  if FServer.Active then
    raise ETlsError.Create('EnableTls must be called before Start');
  if not FileExists(ACertFile) then
    raise ETlsError.Create('TLS certificate not found: ' + ACertFile);
  if not FileExists(AKeyFile) then
    raise ETlsError.Create('TLS private key not found: ' + AKeyFile);
  if ALibPath <> '' then IdOpenSSLSetLibPath(ALibPath);
  if not LoadOpenSSLLibrary then
    raise ETlsError.Create('TLS needs the OpenSSL 1.0.x DLLs (libeay32.dll, ssleay32.dll)' +
      ' next to the program or in the library path');
  FTlsPassword := AKeyPassword;
  if FServer.IOHandler <> nil then
  begin
    FServer.IOHandler.Free;
    FServer.IOHandler := nil;
  end;
  IO := TIdServerIOHandlerSSLOpenSSL.Create(FServer);
  IO.SSLOptions.Method := sslvTLSv1_2;
  IO.SSLOptions.SSLVersions := [sslvTLSv1_1, sslvTLSv1_2];
  IO.SSLOptions.Mode := sslmServer;
  IO.SSLOptions.CertFile := ACertFile;
  IO.SSLOptions.KeyFile := AKeyFile;
  IO.SSLOptions.VerifyMode := [];
  IO.OnGetPassword := TlsPassword;
  FServer.IOHandler := IO;
  FSecure := True;
end;

procedure TCastaliaApp.AddFinisher(AFinisher: TCastaliaFinishProc);
begin
  SetLength(FFinishers, Length(FFinishers) + 1);
  FFinishers[High(FFinishers)] := AFinisher;
end;

procedure TCastaliaApp.LogError(const ALine: TCString);
begin
  if FLogger <> nil then FLogger.Error(ALine);
end;

procedure TCastaliaApp.ApplySecurityHeaders(Res: TCastaliaResponse);
  procedure Default(const AName, AValue: string);
  begin
    if Res.Header(AName) = '' then Res.SetHeader(AName, AValue);
  end;
begin
  if FSecurityHeaders then
  begin
    Default('X-Content-Type-Options', 'nosniff');
    Default('X-Frame-Options', 'SAMEORIGIN');
    Default('Referrer-Policy', 'same-origin');
  end;
  if FContentSecurityPolicy <> '' then Default('Content-Security-Policy', FContentSecurityPolicy);
end;

procedure TCastaliaApp.Observe(Req: TCastaliaRequest; Res: TCastaliaResponse;
  ASeconds: Double);
begin
  try
    FMetrics.Count('http_requests_total',
      ['method', MetricMethod(Req.Method), 'status', Res.Status]);
    FMetrics.Observe('http_request_duration_seconds',
      ['method', MetricMethod(Req.Method)], ASeconds);
  except
    on E: Exception do LogError('metrics: ' + E.ClassName + ': ' + E.Message);
  end;
end;

procedure TCastaliaApp.Handle(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Freq, T0, T1: Int64;
  Seconds: Double;
  Id: string;
begin
  InterlockedIncrement(FInFlight);
  QueryPerformanceFrequency(Freq);
  QueryPerformanceCounter(T0);
  try
    if FMetrics <> nil then
      try
        FMetrics.SetGauge('http_requests_in_flight', [], FInFlight);
      except
      end;
    Id := Req.Header('X-Request-Id');
    if not CleanRequestId(Id) then
      try
        Id := ToHex(RandomBytes(8));
      except
        Id := IntToHex(GetTickCount, 8);
      end;
    Req.RequestId := Id;
    Dispatch(Req, Res);
    Res.SetHeader('X-Request-Id', Id);
    ApplySecurityHeaders(Res);
    if Req.IsSecure and (FHstsMaxAge > 0) then
      Res.SetHeader('Strict-Transport-Security', 'max-age=' + IntToStr(FHstsMaxAge));
    QueryPerformanceCounter(T1);
    if Freq > 0 then Seconds := (T1 - T0) / Freq else Seconds := 0;
    if FMetrics <> nil then Observe(Req, Res, Seconds);
    if FAccessLog and (FLogger <> nil) then
      FLogger.Info('request', ['method', Req.Method, 'path', Req.Path,
        'status', Res.Status, 'ms', Integer(Round(Seconds * 1000)), 'id', Id]);
  finally
    InterlockedDecrement(FInFlight);
    if FMetrics <> nil then
      try
        FMetrics.SetGauge('http_requests_in_flight', [], FInFlight);
      except
      end;
  end;
end;

procedure TCastaliaApp.HandleCommand(AContext: TIdContext;
  ARequestInfo: TIdHTTPRequestInfo; AResponseInfo: TIdHTTPResponseInfo);
var
  Req: TCastaliaRequest;
  Res: TCastaliaResponse;
begin
  Req := TCastaliaRequest.Create(ARequestInfo);
  Req.IsSecure := FSecure;
  Res := TCastaliaResponse.Create;
  try
    Handle(Req, Res);
    Res.WriteTo(AResponseInfo);
  finally
    Res.Free;
    Req.Free;
  end;
end;

procedure TCastaliaApp.Dispatch(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Scope: TCastaliaScope;
  I: Integer;
begin
  { one service scope per request; released (with its scoped services) on exit }
  Scope := TCastaliaScope.Create(FContainer);
  Req.Scope := Scope;
  try
    try
      FRouter.Dispatch(Req, Res);
    except
      on E: EHttpError do
        Res.Error(E.Status, E.Message);
      on E: Exception do
      begin
        LogError(E.ClassName + ': ' + E.Message);
        if FDebug then
          Res.Error(500, E.ClassName + ': ' + E.Message)
        else
          Res.Error(500, 'Internal server error');
      end;
    end;
    for I := High(FFinishers) downto 0 do
      try
        FFinishers[I](Req, Res);
      except
        on E: Exception do
        begin
          LogError('in finisher ' + E.ClassName + ': ' + E.Message);
          if FDebug then
            Res.Error(500, E.ClassName + ': ' + E.Message)
          else
            Res.Error(500, 'Internal server error');
        end;
      end;
    RenderErrorPage(Req, Res);
    ApplyCompression(Req, Res);
  finally
    Req.Scope := nil;
    Scope.Free;
  end;
end;

procedure TCastaliaApp.RenderErrorPage(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  if (Res.Status < 400) or (Res.ErrorMessage = '') then Exit;
  try
    if Assigned(FOnRenderError) then
      FOnRenderError(Req, Res)
    else if Req.WantsHtml then
      DefaultErrorPage(Req, Res);
  except
    on E: Exception do
    begin
      { a broken error page must not hide the error: send it plain }
      LogError('rendering the error page ' + E.ClassName + ': ' + E.Message);
      Res.Error(Res.Status, Res.ErrorMessage);
    end;
  end;
end;

procedure TCastaliaApp.DefaultErrorPage(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Status: Integer;
  Reason, Message, Page: TCString;
  Data: TGlassValue;
  T: TGlassTemplate;
begin
  Status := Res.Status;
  Reason := HttpStatusText(Status);
  Message := Res.ErrorMessage;
  if FErrorViews <> nil then
  begin
    T := FErrorViews.Find('errors.' + IntToStr(Status));
    if T = nil then
      T := FErrorViews.Find('errors.error');
    if T <> nil then
    begin
      Data := TGlassValue.Create(gkMap);
      try
        Data.SetInt('status', Status);
        Data.SetStr('reason', Reason);
        Data.SetStr('message', Message);
        Page := T.Render(Data, FErrorViews);
      finally
        Data.Free;
      end;
      Res.Html(Status, Page);
      Exit;
    end;
  end;
  Page := '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">' +
    '<meta name="viewport" content="width=device-width, initial-scale=1">' +
    '<title>' + IntToStr(Status) + ' ' + GlassEscape(Reason) + '</title>' +
    '<style>body{font-family:system-ui,sans-serif;margin:0;display:grid;' +
    'min-height:100vh;place-items:center;background:#f6f6f4;color:#222}' +
    'main{text-align:center;padding:2rem}h1{font-size:4rem;margin:0}' +
    'p{font-size:1.1rem;color:#555}</style></head><body><main>' +
    '<h1>' + IntToStr(Status) + '</h1><h2>' + GlassEscape(Reason) + '</h2>' +
    '<p>' + GlassEscape(Message) + '</p></main></body></html>';
  Res.Html(Status, Page);
end;

procedure TCastaliaApp.ApplyCompression(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Body: TUtf8Bytes;
  Vary: TCString;
begin
  if not FCompression then Exit;
  if (Res.FilePath <> '') or (Res.Status < 200) or (Res.Status = 204) or
     (Res.Status = 304) or (Res.Header('Content-Encoding') <> '') then Exit;
  if not IsCompressibleType(Res.ContentType) then Exit;
  Body := Res.BodyBytes;
  if (Length(Body) = 0) or (Length(Body) < FCompressMinBytes) then Exit;
  { caches must key on Accept-Encoding for every response we might compress }
  Vary := Res.Header('Vary');
  if Vary = '' then
    Res.SetHeader('Vary', 'Accept-Encoding')
  else if Pos('accept-encoding', LowerCase(Vary)) = 0 then
    Res.SetHeader('Vary', Vary + ', Accept-Encoding');
  if not AcceptsGzip(Req.Header('Accept-Encoding')) then Exit;
  Res.SetBodyBytes(GzipBytes(Body));
  Res.SetHeader('Content-Encoding', 'gzip');
end;

procedure TCastaliaApp.CorsMiddleware(Req: TCastaliaRequest;
  Res: TCastaliaResponse; var Proceed: Boolean);
begin
  Res.SetHeader('Access-Control-Allow-Origin', '*');
  Res.SetHeader('Access-Control-Allow-Methods', 'GET, POST, PUT, PATCH, DELETE, OPTIONS');
  Res.SetHeader('Access-Control-Allow-Headers', 'Content-Type, X-API-Key');
  if Req.Method = 'OPTIONS' then
  begin
    Res.NoContent;
    Proceed := False;
  end;
end;

procedure TCastaliaApp.LogMiddleware(Req: TCastaliaRequest;
  Res: TCastaliaResponse; var Proceed: Boolean);
begin
  FLogger.Info(Req.Method + ' ' + Req.Path);
end;

procedure TCastaliaApp.Health(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  if FDraining then
  begin
    Res.Json(503, '{"status":"draining"}');
    Exit;
  end;
  Res.Json(200, '{"status":"ok","time":' +
    JsonStr(FormatDateTime('yyyy"-"mm"-"dd"T"hh":"nn":"ss', Now)) + '}');
end;

function EnableTlsFromConfig(AApp: TCastaliaApp; AConfig: TCastaliaConfig): Boolean;
var
  Cert, Key: string;
begin
  Cert := AConfig.Get('tls.cert', '');
  Result := Cert <> '';
  if not Result then Exit;
  Key := AConfig.Get('tls.key', Cert);
  AApp.EnableTls(Cert, Key, AConfig.Get('tls.key_password', ''),
    AConfig.Get('tls.ssl_lib_path', ''));
  AApp.HstsMaxAge := AConfig.GetInt('tls.hsts_max_age', 0);
end;

end.
