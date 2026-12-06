unit CastaliaApp;

{$I Castalia.inc}

interface

uses
  Classes, SysUtils, SyncObjs,
  IdCustomHTTPServer, IdHTTPServer, IdContext, IdHeaderList,
  CastaliaStrings, CastaliaContainer, CastaliaHttp, CastaliaRouter,
  CastaliaGlassBead, CastaliaScheduler, CastaliaQueue;

type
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
    FLogLock: TCriticalSection;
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
    procedure Log(const ALine: TCString);
    procedure RenderErrorPage(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure DefaultErrorPage(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure ApplyCompression(Req: TCastaliaRequest; Res: TCastaliaResponse);
  public
    constructor Create(APort: Word);
    destructor Destroy; override;
    { Freezes the router (no routes or middleware can be added afterwards) and starts
      listening. }
    procedure Start;
    procedure Stop;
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

implementation

uses
  CastaliaJson, CastaliaGzip;

constructor TCastaliaApp.Create(APort: Word);
begin
  inherited Create;
  FRouter := TCastaliaRouter.Create;
  FContainer := TCastaliaContainer.Create;
  FLogLock := TCriticalSection.Create;
  FMaxBodyBytes := 8 * 1024 * 1024;
  FReadTimeoutMs := 30000;
  FCompressMinBytes := 1024;
  FServer := TIdHTTPServer.Create(nil);
  FServer.DefaultPort := APort;
  FServer.KeepAlive := True;
  FServer.OnCommandGet := HandleCommand;
  FServer.OnCommandOther := HandleCommand;   { PUT / DELETE / PATCH / OPTIONS }
  FServer.OnConnect := ServerConnect;
  FServer.OnHeadersAvailable := ServerHeadersAvailable;
  FServer.OnHeadersBlocked := ServerHeadersBlocked;
  FServer.OnCreatePostStream := ServerCreatePostStream;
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
  FLogLock.Free;
  FRouter.Free;
  FContainer.Free;
  inherited Destroy;
end;

procedure TCastaliaApp.Start;
begin
  FRouter.Freeze;
  FServer.Active := True;
  if FScheduler <> nil then FScheduler.Start;
  if FWorker <> nil then FWorker.Start;
end;

procedure TCastaliaApp.Stop;
begin
  if FWorker <> nil then FWorker.Stop;
  if FScheduler <> nil then FScheduler.Stop;
  if FServer.Active then
    FServer.Active := False;
end;

procedure TCastaliaApp.AddFinisher(AFinisher: TCastaliaFinishProc);
begin
  SetLength(FFinishers, Length(FFinishers) + 1);
  FFinishers[High(FFinishers)] := AFinisher;
end;

procedure TCastaliaApp.Log(const ALine: TCString);
begin
  FLogLock.Enter;
  try
    WriteLn(FormatDateTime('hh:nn:ss', Now), '  ', ALine);
  finally
    FLogLock.Leave;
  end;
end;

procedure TCastaliaApp.HandleCommand(AContext: TIdContext;
  ARequestInfo: TIdHTTPRequestInfo; AResponseInfo: TIdHTTPResponseInfo);
var
  Req: TCastaliaRequest;
  Res: TCastaliaResponse;
begin
  Req := TCastaliaRequest.Create(ARequestInfo);
  Res := TCastaliaResponse.Create;
  try
    Handle(Req, Res);
    Res.WriteTo(AResponseInfo);
  finally
    Res.Free;
    Req.Free;
  end;
end;

procedure TCastaliaApp.Handle(Req: TCastaliaRequest; Res: TCastaliaResponse);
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
        Log('ERROR ' + E.ClassName + ': ' + E.Message);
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
          Log('ERROR in finisher ' + E.ClassName + ': ' + E.Message);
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
      Log('ERROR rendering the error page ' + E.ClassName + ': ' + E.Message);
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
  Log(Req.Method + ' ' + Req.Path);
end;

procedure TCastaliaApp.Health(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Json(200, '{"status":"ok","time":' +
    JsonStr(FormatDateTime('yyyy"-"mm"-"dd"T"hh":"nn":"ss', Now)) + '}');
end;

end.
