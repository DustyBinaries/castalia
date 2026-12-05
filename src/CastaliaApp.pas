unit CastaliaApp;

{$I Castalia.inc}

interface

uses
  Classes, SysUtils, SyncObjs,
  IdCustomHTTPServer, IdHTTPServer, IdContext,
  CastaliaStrings, CastaliaContainer, CastaliaHttp, CastaliaRouter;

type
  TCastaliaApp = class
  private
    FServer: TIdHTTPServer;
    FRouter: TCastaliaRouter;
    FContainer: TCastaliaContainer;
    FLogLock: TCriticalSection;
    procedure HandleCommand(AContext: TIdContext;
      ARequestInfo: TIdHTTPRequestInfo; AResponseInfo: TIdHTTPResponseInfo);
    procedure Log(const ALine: TCString);
  public
    constructor Create(APort: Word);
    destructor Destroy; override;
    procedure Start;
    procedure Stop;
    { Routes one request with its own service scope. Called by the Indy handler;
      public so it can be exercised without a live server. Never raises. }
    procedure Handle(Req: TCastaliaRequest; Res: TCastaliaResponse);

    { built-in middleware / handlers }
    procedure CorsMiddleware(Req: TCastaliaRequest; Res: TCastaliaResponse;
      var Proceed: Boolean);
    procedure LogMiddleware(Req: TCastaliaRequest; Res: TCastaliaResponse;
      var Proceed: Boolean);
    procedure Health(Req: TCastaliaRequest; Res: TCastaliaResponse);

    property Router: TCastaliaRouter read FRouter;
    { Register services at startup, before Start. }
    property Container: TCastaliaContainer read FContainer;
  end;

implementation

uses
  CastaliaJson;

constructor TCastaliaApp.Create(APort: Word);
begin
  inherited Create;
  FRouter := TCastaliaRouter.Create;
  FContainer := TCastaliaContainer.Create;
  FLogLock := TCriticalSection.Create;
  FServer := TIdHTTPServer.Create(nil);
  FServer.DefaultPort := APort;
  FServer.OnCommandGet := HandleCommand;
  FServer.OnCommandOther := HandleCommand;   { PUT / DELETE / PATCH / OPTIONS }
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
  FServer.Active := True;
end;

procedure TCastaliaApp.Stop;
begin
  if FServer.Active then
    FServer.Active := False;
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
        Res.Error(500, 'Internal server error');
      end;
    end;
  finally
    Req.Scope := nil;
    Scope.Free;
  end;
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
