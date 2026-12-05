unit CastaliaRouter;

{$I Castalia.inc}

interface

uses
  Classes, SysUtils, Contnrs, CastaliaStrings, CastaliaHttp, CastaliaController;

type
  TRouteHandler = procedure(Req: TCastaliaRequest; Res: TCastaliaResponse) of object;
  { Set Proceed := False to stop the pipeline (after writing a response). }
  TMiddlewareProc = procedure(Req: TCastaliaRequest; Res: TCastaliaResponse;
    var Proceed: Boolean) of object;

  TRoute = class
  private
    FMethod: TCString;
    FPattern: TCString;
    FSegments: TStringList;
    FHandler: TRouteHandler;
  public
    constructor Create(const AMethod, APattern: TCString; AHandler: TRouteHandler);
    destructor Destroy; override;
    function Match(const APath: TCString; AParams: TStrings): Boolean;
    property Method: TCString read FMethod;
    property Pattern: TCString read FPattern;
    property Handler: TRouteHandler read FHandler;
  end;

  TCastaliaRouter = class
  private
    FRoutes: TObjectList;
    FControllerRoutes: TObjectList;   { TControllerRoute adapters, owned }
    FMiddleware: array of TMiddlewareProc;
    FPrefix: TCString;
    FPrefixStack: TStringList;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Use(AMiddleware: TMiddlewareProc);
    procedure Group(const APrefix: TCString);
    procedure EndGroup;
    procedure Add(const AMethod, APattern: TCString; AHandler: TRouteHandler); overload;
    procedure Get(const APattern: TCString; AHandler: TRouteHandler); overload;
    procedure Post(const APattern: TCString; AHandler: TRouteHandler); overload;
    procedure Put(const APattern: TCString; AHandler: TRouteHandler); overload;
    procedure Patch(const APattern: TCString; AHandler: TRouteHandler); overload;
    procedure Delete(const APattern: TCString; AHandler: TRouteHandler); overload;

    { Controller actions: a new AController is created per request and its published
      method AAction is called. Raises EControllerError at registration time if the
      action is not a published method, so mistakes fail at startup. }
    procedure Add(const AMethod, APattern: TCString; AController: TControllerClass;
      const AAction: TCString); overload;
    procedure Get(const APattern: TCString; AController: TControllerClass;
      const AAction: TCString); overload;
    procedure Post(const APattern: TCString; AController: TControllerClass;
      const AAction: TCString); overload;
    procedure Put(const APattern: TCString; AController: TControllerClass;
      const AAction: TCString); overload;
    procedure Patch(const APattern: TCString; AController: TControllerClass;
      const AAction: TCString); overload;
    procedure Delete(const APattern: TCString; AController: TControllerClass;
      const AAction: TCString); overload;
    { Registers the standard REST actions the controller actually publishes:
        Index   GET    APattern
        Show    GET    APattern/:id
        Store   POST   APattern
        Update  PUT    APattern/:id   and   PATCH APattern/:id
        Delete  DELETE APattern/:id
      Missing actions are skipped; raises EControllerError if it publishes none. }
    procedure Resource(const APattern: TCString; AController: TControllerClass);
    procedure Dispatch(Req: TCastaliaRequest; Res: TCastaliaResponse);
  end;

implementation

procedure SplitPath(const S: TCString; Parts: TStrings);
var
  I, Start: Integer;
begin
  Parts.Clear;
  Start := 1;
  for I := 1 to Length(S) + 1 do
    if (I > Length(S)) or (S[I] = '/') then
    begin
      if I > Start then
        Parts.Add(Copy(S, Start, I - Start));
      Start := I + 1;
    end;
end;

{ TRoute }

constructor TRoute.Create(const AMethod, APattern: TCString; AHandler: TRouteHandler);
var
  I: Integer;
begin
  inherited Create;
  FMethod := UpperCase(AMethod);
  FPattern := APattern;
  FHandler := AHandler;
  FSegments := TStringList.Create;
  SplitPath(APattern, FSegments);
  for I := 0 to FSegments.Count - 2 do
    if (FSegments[I] <> '') and (FSegments[I][1] = '*') then
      raise Exception.Create('Route "' + APattern +
        '": a *wildcard segment must be the last one');
end;

destructor TRoute.Destroy;
begin
  FSegments.Free;
  inherited Destroy;
end;

function TRoute.Match(const APath: TCString; AParams: TStrings): Boolean;
var
  Parts: TStringList;
  I, Fixed: Integer;
  Wild: Boolean;
  Rest: TCString;
begin
  Result := False;
  Parts := TStringList.Create;
  try
    SplitPath(APath, Parts);
    Wild := (FSegments.Count > 0) and (FSegments[FSegments.Count - 1] <> '') and
            (FSegments[FSegments.Count - 1][1] = '*');
    if Wild then
    begin
      { "*name" as the last segment takes the rest of the path (zero or more segments) }
      if Parts.Count < FSegments.Count - 1 then Exit;
      Fixed := FSegments.Count - 1;
    end
    else
    begin
      if Parts.Count <> FSegments.Count then Exit;
      Fixed := FSegments.Count;
    end;
    for I := 0 to Fixed - 1 do
      if (FSegments[I] <> '') and (FSegments[I][1] = ':') then
        AParams.Values[Copy(FSegments[I], 2, MaxInt)] := Parts[I]
      else if FSegments[I] <> Parts[I] then
        Exit;
    if Wild then
    begin
      Rest := '';
      for I := Fixed to Parts.Count - 1 do
      begin
        if I > Fixed then Rest := Rest + '/';
        Rest := Rest + Parts[I];
      end;
      AParams.Values[Copy(FSegments[Fixed], 2, MaxInt)] := Rest;
    end;
    Result := True;
  finally
    Parts.Free;
  end;
end;

{ TCastaliaRouter }

constructor TCastaliaRouter.Create;
begin
  inherited Create;
  FRoutes := TObjectList.Create(True);
  FControllerRoutes := TObjectList.Create(True);
  FPrefixStack := TStringList.Create;
end;

destructor TCastaliaRouter.Destroy;
begin
  FPrefixStack.Free;
  FRoutes.Free;
  FControllerRoutes.Free;
  inherited Destroy;
end;

procedure TCastaliaRouter.Use(AMiddleware: TMiddlewareProc);
begin
  SetLength(FMiddleware, Length(FMiddleware) + 1);
  FMiddleware[High(FMiddleware)] := AMiddleware;
end;

procedure TCastaliaRouter.Group(const APrefix: TCString);
begin
  FPrefixStack.Add(FPrefix);
  FPrefix := FPrefix + APrefix;
end;

procedure TCastaliaRouter.EndGroup;
begin
  if FPrefixStack.Count > 0 then
  begin
    FPrefix := FPrefixStack[FPrefixStack.Count - 1];
    FPrefixStack.Delete(FPrefixStack.Count - 1);
  end;
end;

procedure TCastaliaRouter.Add(const AMethod, APattern: TCString; AHandler: TRouteHandler);
begin
  FRoutes.Add(TRoute.Create(AMethod, FPrefix + APattern, AHandler));
end;

procedure TCastaliaRouter.Get(const APattern: TCString; AHandler: TRouteHandler);
begin
  Add('GET', APattern, AHandler);
end;

procedure TCastaliaRouter.Post(const APattern: TCString; AHandler: TRouteHandler);
begin
  Add('POST', APattern, AHandler);
end;

procedure TCastaliaRouter.Put(const APattern: TCString; AHandler: TRouteHandler);
begin
  Add('PUT', APattern, AHandler);
end;

procedure TCastaliaRouter.Patch(const APattern: TCString; AHandler: TRouteHandler);
begin
  Add('PATCH', APattern, AHandler);
end;

procedure TCastaliaRouter.Delete(const APattern: TCString; AHandler: TRouteHandler);
begin
  Add('DELETE', APattern, AHandler);
end;

procedure TCastaliaRouter.Add(const AMethod, APattern: TCString;
  AController: TControllerClass; const AAction: TCString);
var
  R: TControllerRoute;
begin
  R := TControllerRoute.Create(AController, AAction);   { validates the action }
  FControllerRoutes.Add(R);
  Add(AMethod, APattern, R.Handle);
end;

procedure TCastaliaRouter.Get(const APattern: TCString; AController: TControllerClass;
  const AAction: TCString);
begin
  Add('GET', APattern, AController, AAction);
end;

procedure TCastaliaRouter.Post(const APattern: TCString; AController: TControllerClass;
  const AAction: TCString);
begin
  Add('POST', APattern, AController, AAction);
end;

procedure TCastaliaRouter.Put(const APattern: TCString; AController: TControllerClass;
  const AAction: TCString);
begin
  Add('PUT', APattern, AController, AAction);
end;

procedure TCastaliaRouter.Patch(const APattern: TCString; AController: TControllerClass;
  const AAction: TCString);
begin
  Add('PATCH', APattern, AController, AAction);
end;

procedure TCastaliaRouter.Delete(const APattern: TCString; AController: TControllerClass;
  const AAction: TCString);
begin
  Add('DELETE', APattern, AController, AAction);
end;

procedure TCastaliaRouter.Resource(const APattern: TCString;
  AController: TControllerClass);
var
  Count: Integer;

  procedure Map(const AMethod, ASuffix, AAction: TCString);
  begin
    if AController.MethodAddress(AAction) <> nil then
    begin
      Add(AMethod, APattern + ASuffix, AController, AAction);
      Inc(Count);
    end;
  end;

begin
  Count := 0;
  Map('GET', '', 'Index');
  Map('POST', '', 'Store');
  Map('GET', '/:id', 'Show');
  Map('PUT', '/:id', 'Update');
  Map('PATCH', '/:id', 'Update');
  Map('DELETE', '/:id', 'Delete');
  if Count = 0 then
    raise EControllerError.Create(AController.ClassName +
      ' publishes none of Index, Show, Store, Update, Delete');
end;

procedure TCastaliaRouter.Dispatch(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  I: Integer;
  Route: TRoute;
  Proceed, PathMatched: Boolean;
  Allow: TCString;
begin
  Proceed := True;
  for I := 0 to High(FMiddleware) do
  begin
    FMiddleware[I](Req, Res, Proceed);
    if not Proceed then Exit;
  end;

  PathMatched := False;
  Allow := '';
  for I := 0 to FRoutes.Count - 1 do
  begin
    Route := TRoute(FRoutes[I]);
    Req.RouteParams.Clear;
    if Route.Match(Req.Path, Req.RouteParams) then
    begin
      if (Route.Method = Req.Method) or
         ((Req.Method = 'HEAD') and (Route.Method = 'GET')) then
      begin
        Route.Handler(Req, Res);
        Exit;
      end;
      PathMatched := True;
      if Pos(Route.Method, Allow) = 0 then
      begin
        if Allow <> '' then Allow := Allow + ', ';
        Allow := Allow + Route.Method;
      end;
    end;
  end;

  if PathMatched then
  begin
    Res.SetHeader('Allow', Allow);
    Res.Error(405, 'Method not allowed');
  end
  else
    Res.Error(404, 'Route not found');
end;

end.
