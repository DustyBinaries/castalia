unit CastaliaRouter;

{$I Castalia.inc}

interface

uses
  Classes, SysUtils, Contnrs, CastaliaStrings, CastaliaHttp, CastaliaController,
  CastaliaRouteConstraints;

type
  TRouteHandler = procedure(Req: TCastaliaRequest; Res: TCastaliaResponse) of object;
  { Set Proceed := False to stop the pipeline (after writing a response). }
  TMiddlewareProc = procedure(Req: TCastaliaRequest; Res: TCastaliaResponse;
    var Proceed: Boolean) of object;

  { The rest of the pipeline, handed to an IMiddleware. }
  IMiddlewareNext = interface
    ['{6F1D5C2A-3B7E-4A90-9C41-2E8D7A5B0C11}']
    { Runs the next middleware, or the matched route's handler after the last one.
      Calling it more than once does nothing the second time. Call it only while
      Handle is running: the request and response are gone afterwards. }
    procedure Run;
  end;

  { Middleware as an object. Unlike a TMiddlewareProc it wraps the rest of the
    pipeline, so it can act before AND after it:

      procedure TTimer.Handle(Req; Res; Next: IMiddlewareNext);
      begin
        T := GetTickCount;
        Next.Run;                       // route handler and inner middleware
        Res.SetHeader('X-Time', IntToStr(GetTickCount - T));
      end;

    Not calling Next.Run stops the pipeline (write a response first). An exception
    leaves Handle exactly as it leaves any handler: the app turns it into a 500.
    Hold the object through the interface (TInterfacedObject); the router keeps a
    reference. Handle runs on many threads at once: keep no request state in fields. }
  IMiddleware = interface
    ['{6F1D5C2A-3B7E-4A90-9C41-2E8D7A5B0C12}']
    procedure Handle(Req: TCastaliaRequest; Res: TCastaliaResponse;
      Next: IMiddlewareNext);
  end;

  TCastaliaRouter = class;

  TRoute = class
  private
    FMethod: TCString;
    FPattern: TCString;
    FName: TCString;
    FSegments: TStringList;      { literal | :param | *wildcard  (constraints removed) }
    FConstraints: TStringList;   { param name -> TRouteConstraint (owned) }
    FHandler: TRouteHandler;
    FRouter: TCastaliaRouter;
    function ConstraintFor(const AParam: TCString): TRouteConstraint;
    procedure SetConstraint(const AParam, ASpec: TCString);
  public
    constructor Create(const AMethod, APattern: TCString; AHandler: TRouteHandler);
    destructor Destroy; override;
    function Match(const APath: TCString; AParams: TStrings): Boolean;

    { Constrains a :param, same syntax as inline (see CastaliaRouteConstraints):
        Router.Get('/users/:id', Show).Where('id', 'int:1..');
      Raises ERouteError if the route has no such :param (a *wildcard cannot be
      constrained) or the constraint is invalid. Returns the route for chaining. }
    function Where(const AParam, AConstraint: TCString): TRoute;
    { Gives the route a unique name for Router.UrlFor. Raises ERouteError if the
      name is taken or the route is already named. Returns the route. }
    function Named(const AName: TCString): TRoute;
    { Constraint spec of a :param, '' if none. }
    function Constraint(const AParam: TCString): TCString;
    { The URL for this route: ':param' and '*wildcard' segments filled from AValues
      (Name=Value lines), each value checked against its constraint and
      percent-encoded. Names used are added to AUsed (may be nil). Raises ERouteError. }
    function BuildUrl(AValues, AUsed: TStrings): TCString;

    property Method: TCString read FMethod;
    { The pattern as written, constraints included. }
    property Pattern: TCString read FPattern;
    property Name: TCString read FName;
    property Handler: TRouteHandler read FHandler;
  end;

  TCastaliaRouter = class(TCastaliaUrlGenerator)
  private
    FRoutes: TObjectList;
    FControllerRoutes: TObjectList;   { TControllerRoute adapters, owned }
    FNamed: TStringList;              { route name -> TRoute (not owned) }
    FMiddleware: TObjectList;         { TMiddlewareEntry, owned }
    FPrefix: TCString;
    FPrefixStack: TStringList;
    FFrozen: Boolean;
    FIndexKeys: TStringList;          { lower-cased first literal segment -> TList }
    FIndexDefault: TList;             { routes whose first segment is a :param or *wild }
    function FindNamed(const AName: TCString): TRoute;
    procedure RunFrom(AIndex: Integer; Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure RouteRequest(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure CheckNotFrozen(const AWhat: TCString);
    function CandidatesFor(const APath: TCString): TList;
  public
    constructor Create;
    destructor Destroy; override;
    { Middleware runs for every request, in registration order, before the route is
      matched. Use takes a procedure that stops the pipeline with Proceed := False;
      UseMiddleware takes an IMiddleware object that wraps the rest of it (see
      IMiddleware): Router.UseMiddleware(TTimer.Create). Both raise ERouteError once
      the router is frozen (and for nil). }
    procedure Use(AMiddleware: TMiddlewareProc);
    procedure UseMiddleware(AMiddleware: IMiddleware);
    { Locks the route table and builds a lookup index so Dispatch only tries the
      routes that can match the first path segment (the routes with a literal first
      segment equal to the request's, plus the ones that start with a :param or
      *wildcard), still in registration order, so the matching rules do not change.
      After Freeze, Add/Use/Group raise ERouteError. TCastaliaApp.Start freezes the
      router. Safe to call twice. }
    procedure Freeze;
    property Frozen: Boolean read FFrozen;
    procedure Group(const APrefix: TCString);
    procedure EndGroup;

    { Each registration returns its TRoute (owned by the router) so it can be
      refined: Router.Get('/users/:id(int)', Show).Named('users.show'). The result
      may be ignored. }
    function Add(const AMethod, APattern: TCString; AHandler: TRouteHandler): TRoute; overload;
    function Get(const APattern: TCString; AHandler: TRouteHandler): TRoute; overload;
    function Post(const APattern: TCString; AHandler: TRouteHandler): TRoute; overload;
    function Put(const APattern: TCString; AHandler: TRouteHandler): TRoute; overload;
    function Patch(const APattern: TCString; AHandler: TRouteHandler): TRoute; overload;
    function Delete(const APattern: TCString; AHandler: TRouteHandler): TRoute; overload;

    { Controller actions: a new AController is created per request and its published
      method AAction is called. Raises EControllerError at registration time if the
      action is not a published method, so mistakes fail at startup. }
    function Add(const AMethod, APattern: TCString; AController: TControllerClass;
      const AAction: TCString): TRoute; overload;
    function Get(const APattern: TCString; AController: TControllerClass;
      const AAction: TCString): TRoute; overload;
    function Post(const APattern: TCString; AController: TControllerClass;
      const AAction: TCString): TRoute; overload;
    function Put(const APattern: TCString; AController: TControllerClass;
      const AAction: TCString): TRoute; overload;
    function Patch(const APattern: TCString; AController: TControllerClass;
      const AAction: TCString): TRoute; overload;
    function Delete(const APattern: TCString; AController: TControllerClass;
      const AAction: TCString): TRoute; overload;

    { Registers the standard REST actions the controller actually publishes:
        Index   GET    APattern
        Show    GET    APattern/:id
        Store   POST   APattern
        Update  PUT    APattern/:id   and   PATCH APattern/:id
        Delete  DELETE APattern/:id
      Missing actions are skipped; raises EControllerError if it publishes none.
      ANamePrefix, if given, names the routes ANamePrefix + '.index', '.store',
      '.show', '.update' (the PUT route; PATCH has the same URL) and '.delete'.
      AIdConstraint, if given, constrains :id, e.g. 'int:1..'. }
    procedure Resource(const APattern: TCString; AController: TControllerClass;
      const ANamePrefix: TCString = ''; const AIdConstraint: TCString = '');

    { Records the name for a route (called by TRoute.Named). }
    procedure RegisterName(ARoute: TRoute; const AName: TCString);
    function HasRoute(const AName: TCString): Boolean;
    { The named route, or raises ERouteError. }
    function RouteNamed(const AName: TCString): TRoute;
    { URL of a named route. Name/value pairs alternate in AParams:
        Router.UrlFor('users.show', ['id', 42]);                // /users/42
        Router.UrlFor('users.index', ['page', 2, 'q', 'a b']);  // /users?page=2&q=a%20b
      Values fill the route's :params (each checked against its constraint and
      percent-encoded); pairs the route does not use become the query string.
      Raises ERouteError for an unknown name, a missing parameter, a value that
      breaks its constraint, an odd number of arguments, or an unsupported value type. }
    function UrlFor(const AName: TCString; const AParams: array of const): TCString; override;

    { Registered routes in registration order (owned by the router), for tooling
      such as route:list (see CastaliaRouteList). }
    function RouteCount: Integer;
    function RouteAt(AIndex: Integer): TRoute;

    procedure Dispatch(Req: TCastaliaRequest; Res: TCastaliaResponse);
  end;

implementation

type
  TMiddlewareEntry = class
  public
    Proc: TMiddlewareProc;
    Intf: IMiddleware;
  end;

  { One per request and middleware: the "Next" the middleware is handed. }
  TPipelineStep = class(TInterfacedObject, IMiddlewareNext)
  private
    FRouter: TCastaliaRouter;
    FReq: TCastaliaRequest;
    FRes: TCastaliaResponse;
    FIndex: Integer;
    FRan: Boolean;
  public
    constructor Create(ARouter: TCastaliaRouter; AIndex: Integer;
      AReq: TCastaliaRequest; ARes: TCastaliaResponse);
    procedure Run;
  end;

constructor TPipelineStep.Create(ARouter: TCastaliaRouter; AIndex: Integer;
  AReq: TCastaliaRequest; ARes: TCastaliaResponse);
begin
  inherited Create;
  FRouter := ARouter;
  FIndex := AIndex;
  FReq := AReq;
  FRes := ARes;
end;

procedure TPipelineStep.Run;
begin
  if FRan then Exit;
  FRan := True;
  FRouter.RunFrom(FIndex, FReq, FRes);
end;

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
  I, P: Integer;
  Seg, Spec: TCString;
begin
  inherited Create;
  FMethod := UpperCase(AMethod);
  FPattern := APattern;
  FHandler := AHandler;
  { if anything below raises, Delphi calls Destroy for us, which frees these }
  FSegments := TStringList.Create;
  FConstraints := TStringList.Create;
  SplitPath(APattern, FSegments);
  for I := 0 to FSegments.Count - 1 do
  begin
    Seg := FSegments[I];
    if (Seg <> '') and (Seg[1] = '*') and (I < FSegments.Count - 1) then
      raise ERouteError.Create('Route "' + APattern +
        '": a *wildcard segment must be the last one');
    if (Seg <> '') and (Seg[1] in [':', '*']) then
    begin
      P := Pos('(', Seg);
      if P > 0 then
      begin
        if (Seg[1] = '*') then
          raise ERouteError.Create('Route "' + APattern +
            '": a *wildcard cannot have a constraint');
        if Seg[Length(Seg)] <> ')' then
          raise ERouteError.Create('Route "' + APattern + '": segment "' + Seg +
            '" is missing its closing parenthesis');
        Spec := Copy(Seg, P + 1, Length(Seg) - P - 1);
        Seg := Copy(Seg, 1, P - 1);
        FSegments[I] := Seg;
        if Length(Seg) < 2 then
          raise ERouteError.Create('Route "' + APattern + '": a parameter needs a name');
        SetConstraint(Copy(Seg, 2, MaxInt), Spec);
      end
      else if Length(Seg) < 2 then
        raise ERouteError.Create('Route "' + APattern + '": a parameter needs a name');
    end;
  end;
end;

destructor TRoute.Destroy;
var
  I: Integer;
begin
  for I := 0 to FConstraints.Count - 1 do
    FConstraints.Objects[I].Free;
  FConstraints.Free;
  FSegments.Free;
  inherited Destroy;
end;

function TRoute.ConstraintFor(const AParam: TCString): TRouteConstraint;
var
  I: Integer;
begin
  I := FConstraints.IndexOf(AParam);
  if I >= 0 then
    Result := TRouteConstraint(FConstraints.Objects[I])
  else
    Result := nil;
end;

procedure TRoute.SetConstraint(const AParam, ASpec: TCString);
var
  C: TRouteConstraint;
  I: Integer;
begin
  C := TRouteConstraint.Create(ASpec);       { raises ERouteError if invalid }
  I := FConstraints.IndexOf(AParam);
  if I >= 0 then
  begin
    FConstraints.Objects[I].Free;
    FConstraints.Objects[I] := C;
  end
  else
    FConstraints.AddObject(AParam, C);
end;

function TRoute.Where(const AParam, AConstraint: TCString): TRoute;
var
  I: Integer;
  Found: Boolean;
begin
  Found := False;
  for I := 0 to FSegments.Count - 1 do
    if FSegments[I] = ':' + AParam then Found := True;
  if not Found then
    raise ERouteError.Create('Route "' + FPattern + '" has no :' + AParam +
      ' parameter to constrain');
  SetConstraint(AParam, AConstraint);
  Result := Self;
end;

function TRoute.Constraint(const AParam: TCString): TCString;
var
  C: TRouteConstraint;
begin
  C := ConstraintFor(AParam);
  if C = nil then Result := '' else Result := C.Spec;
end;

function TRoute.Named(const AName: TCString): TRoute;
begin
  if FRouter = nil then
    raise ERouteError.Create('Route "' + FPattern + '" is not registered with a router');
  FRouter.RegisterName(Self, AName);
  Result := Self;
end;

function TRoute.Match(const APath: TCString; AParams: TStrings): Boolean;
var
  Parts: TStringList;
  I, Fixed: Integer;
  Wild: Boolean;
  Rest, ParamName: TCString;
  C: TRouteConstraint;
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
      begin
        ParamName := Copy(FSegments[I], 2, MaxInt);
        C := ConstraintFor(ParamName);
        if (C <> nil) and not C.Accepts(Parts[I]) then Exit;    { no match }
        AParams.Values[ParamName] := Parts[I];
      end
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

function TRoute.BuildUrl(AValues, AUsed: TStrings): TCString;
var
  I, J, P: Integer;
  Seg, ParamName, Value, Piece: TCString;
  C: TRouteConstraint;
  Pieces: TStringList;
begin
  Result := '';
  for I := 0 to FSegments.Count - 1 do
  begin
    Seg := FSegments[I];
    if (Seg = '') or not (Seg[1] in [':', '*']) then
    begin
      Result := Result + '/' + Seg;
      Continue;
    end;
    ParamName := Copy(Seg, 2, MaxInt);
    P := AValues.IndexOfName(ParamName);
    if Seg[1] = '*' then
    begin
      { wildcard: optional; each path piece is encoded, slashes kept }
      if P < 0 then Continue;
      if AUsed <> nil then AUsed.Add(ParamName);
      Value := AValues.Values[ParamName];
      Pieces := TStringList.Create;
      try
        SplitPath(Value, Pieces);
        for J := 0 to Pieces.Count - 1 do
        begin
          Piece := Pieces[J];
          Result := Result + '/' + UrlEncode(Piece);
        end;
      finally
        Pieces.Free;
      end;
      Continue;
    end;
    if P < 0 then
      raise ERouteError.Create('Missing parameter "' + ParamName + '" for route "' +
        FName + FPattern + '"');
    Value := AValues.Values[ParamName];
    if Value = '' then
      raise ERouteError.Create('Parameter "' + ParamName + '" must not be empty');
    C := ConstraintFor(ParamName);
    if (C <> nil) and not C.Accepts(Value) then
      raise ERouteError.Create('Parameter "' + ParamName + '" = "' + Value +
        '" does not satisfy the constraint "' + C.Spec + '"');
    if AUsed <> nil then AUsed.Add(ParamName);
    Result := Result + '/' + UrlEncode(Value);
  end;
  if Result = '' then Result := '/';
end;

{ TCastaliaRouter }

constructor TCastaliaRouter.Create;
begin
  inherited Create;
  FRoutes := TObjectList.Create(True);
  FControllerRoutes := TObjectList.Create(True);
  FNamed := TStringList.Create;
  FPrefixStack := TStringList.Create;
  FMiddleware := TObjectList.Create(True);
end;

destructor TCastaliaRouter.Destroy;
var
  I: Integer;
begin
  if FIndexKeys <> nil then
    for I := 0 to FIndexKeys.Count - 1 do
      FIndexKeys.Objects[I].Free;
  FIndexKeys.Free;
  FIndexDefault.Free;
  FMiddleware.Free;
  FPrefixStack.Free;
  FNamed.Free;
  FRoutes.Free;
  FControllerRoutes.Free;
  inherited Destroy;
end;

procedure TCastaliaRouter.CheckNotFrozen(const AWhat: TCString);
begin
  if FFrozen then
    raise ERouteError.Create(AWhat + ': the router is frozen (register routes and ' +
      'middleware before TCastaliaApp.Start)');
end;

procedure TCastaliaRouter.Use(AMiddleware: TMiddlewareProc);
var
  E: TMiddlewareEntry;
begin
  CheckNotFrozen('Use');
  if not Assigned(AMiddleware) then
    raise ERouteError.Create('Use: middleware is nil');
  E := TMiddlewareEntry.Create;
  E.Proc := AMiddleware;
  FMiddleware.Add(E);
end;

procedure TCastaliaRouter.UseMiddleware(AMiddleware: IMiddleware);
var
  E: TMiddlewareEntry;
begin
  CheckNotFrozen('UseMiddleware');
  if AMiddleware = nil then
    raise ERouteError.Create('UseMiddleware: middleware is nil');
  E := TMiddlewareEntry.Create;
  E.Intf := AMiddleware;
  FMiddleware.Add(E);
end;

{ The first non-empty segment of a path ('' for the root), as SplitPath sees it. }
function FirstSegment(const APath: TCString): TCString;
var
  I, Start: Integer;
begin
  Start := 1;
  while (Start <= Length(APath)) and (APath[Start] = '/') do
    Inc(Start);
  I := Start;
  while (I <= Length(APath)) and (APath[I] <> '/') do
    Inc(I);
  Result := Copy(APath, Start, I - Start);
end;

{ True when ARoute starts with a :param or *wildcard (it can match any first segment).
  Otherwise ALiteral is its first segment ('' for the root route). }
function StartsDynamic(ARoute: TRoute; out ALiteral: TCString): Boolean;
begin
  ALiteral := '';
  Result := False;
  if ARoute.FSegments.Count = 0 then Exit;
  ALiteral := ARoute.FSegments[0];
  Result := (ALiteral <> '') and (ALiteral[1] in [':', '*']);
end;

procedure TCastaliaRouter.Freeze;
var
  I, K: Integer;
  Seg: TCString;
  L: TList;
begin
  if FFrozen then Exit;
  FIndexKeys := TStringList.Create;
  FIndexKeys.Sorted := True;
  FIndexKeys.Duplicates := dupIgnore;
  FIndexDefault := TList.Create;
  { distinct literal first segments ('' = the root route); the index is keyed
    case-insensitively, a superset of what the case-sensitive Match then accepts }
  for I := 0 to FRoutes.Count - 1 do
    if not StartsDynamic(TRoute(FRoutes[I]), Seg) then
      FIndexKeys.Add(LowerCase(Seg))
    else
      FIndexDefault.Add(Pointer(I));
  { a key's list: every route that could match it, in registration order }
  for K := 0 to FIndexKeys.Count - 1 do
  begin
    L := TList.Create;
    FIndexKeys.Objects[K] := L;
    for I := 0 to FRoutes.Count - 1 do
      if StartsDynamic(TRoute(FRoutes[I]), Seg) or (LowerCase(Seg) = FIndexKeys[K]) then
        L.Add(Pointer(I));
  end;
  FFrozen := True;
end;

function TCastaliaRouter.CandidatesFor(const APath: TCString): TList;
var
  K: Integer;
begin
  K := FIndexKeys.IndexOf(LowerCase(FirstSegment(APath)));
  if K >= 0 then
    Result := TList(FIndexKeys.Objects[K])
  else
    Result := FIndexDefault;
end;

procedure TCastaliaRouter.Group(const APrefix: TCString);
begin
  CheckNotFrozen('Group');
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

function TCastaliaRouter.RouteCount: Integer;
begin
  Result := FRoutes.Count;
end;

function TCastaliaRouter.RouteAt(AIndex: Integer): TRoute;
begin
  Result := TRoute(FRoutes[AIndex]);
end;

function TCastaliaRouter.Add(const AMethod, APattern: TCString;
  AHandler: TRouteHandler): TRoute;
begin
  CheckNotFrozen('Add ' + APattern);
  Result := TRoute.Create(AMethod, FPrefix + APattern, AHandler);
  Result.FRouter := Self;
  FRoutes.Add(Result);
end;

function TCastaliaRouter.Get(const APattern: TCString; AHandler: TRouteHandler): TRoute;
begin
  Result := Add('GET', APattern, AHandler);
end;

function TCastaliaRouter.Post(const APattern: TCString; AHandler: TRouteHandler): TRoute;
begin
  Result := Add('POST', APattern, AHandler);
end;

function TCastaliaRouter.Put(const APattern: TCString; AHandler: TRouteHandler): TRoute;
begin
  Result := Add('PUT', APattern, AHandler);
end;

function TCastaliaRouter.Patch(const APattern: TCString; AHandler: TRouteHandler): TRoute;
begin
  Result := Add('PATCH', APattern, AHandler);
end;

function TCastaliaRouter.Delete(const APattern: TCString; AHandler: TRouteHandler): TRoute;
begin
  Result := Add('DELETE', APattern, AHandler);
end;

function TCastaliaRouter.Add(const AMethod, APattern: TCString;
  AController: TControllerClass; const AAction: TCString): TRoute;
var
  R: TControllerRoute;
begin
  R := TControllerRoute.Create(AController, AAction);   { validates the action }
  FControllerRoutes.Add(R);
  Result := Add(AMethod, APattern, R.Handle);
end;

function TCastaliaRouter.Get(const APattern: TCString; AController: TControllerClass;
  const AAction: TCString): TRoute;
begin
  Result := Add('GET', APattern, AController, AAction);
end;

function TCastaliaRouter.Post(const APattern: TCString; AController: TControllerClass;
  const AAction: TCString): TRoute;
begin
  Result := Add('POST', APattern, AController, AAction);
end;

function TCastaliaRouter.Put(const APattern: TCString; AController: TControllerClass;
  const AAction: TCString): TRoute;
begin
  Result := Add('PUT', APattern, AController, AAction);
end;

function TCastaliaRouter.Patch(const APattern: TCString; AController: TControllerClass;
  const AAction: TCString): TRoute;
begin
  Result := Add('PATCH', APattern, AController, AAction);
end;

function TCastaliaRouter.Delete(const APattern: TCString; AController: TControllerClass;
  const AAction: TCString): TRoute;
begin
  Result := Add('DELETE', APattern, AController, AAction);
end;

procedure TCastaliaRouter.Resource(const APattern: TCString;
  AController: TControllerClass; const ANamePrefix, AIdConstraint: TCString);
var
  Count: Integer;
  IdSegment: TCString;

  procedure Map(const AMethod, ASuffix, AAction, AName: TCString);
  var
    R: TRoute;
  begin
    if AController.MethodAddress(AAction) <> nil then
    begin
      R := Add(AMethod, APattern + ASuffix, AController, AAction);
      if (ANamePrefix <> '') and (AName <> '') then
        R.Named(ANamePrefix + '.' + AName);
      Inc(Count);
    end;
  end;

begin
  Count := 0;
  IdSegment := '/:id';
  if AIdConstraint <> '' then
    IdSegment := IdSegment + '(' + AIdConstraint + ')';
  Map('GET', '', 'Index', 'index');
  Map('POST', '', 'Store', 'store');
  Map('GET', IdSegment, 'Show', 'show');
  Map('PUT', IdSegment, 'Update', 'update');
  Map('PATCH', IdSegment, 'Update', '');       { same URL as the PUT route }
  Map('DELETE', IdSegment, 'Delete', 'delete');
  if Count = 0 then
    raise EControllerError.Create(AController.ClassName +
      ' publishes none of Index, Show, Store, Update, Delete');
end;

procedure TCastaliaRouter.RegisterName(ARoute: TRoute; const AName: TCString);
begin
  if AName = '' then
    raise ERouteError.Create('A route name must not be empty');
  if ARoute.FName <> '' then
    raise ERouteError.Create('Route "' + ARoute.FPattern + '" is already named "' +
      ARoute.FName + '"');
  { exact comparison: TStringList.IndexOf would ignore case }
  if FindNamed(AName) <> nil then
    raise ERouteError.Create('Route name "' + AName + '" is already in use');
  ARoute.FName := AName;
  FNamed.AddObject(AName, ARoute);
end;

function TCastaliaRouter.FindNamed(const AName: TCString): TRoute;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to FNamed.Count - 1 do
    if FNamed[I] = AName then
    begin
      Result := TRoute(FNamed.Objects[I]);
      Exit;
    end;
end;

function TCastaliaRouter.HasRoute(const AName: TCString): Boolean;
begin
  Result := FindNamed(AName) <> nil;
end;

function TCastaliaRouter.RouteNamed(const AName: TCString): TRoute;
begin
  Result := FindNamed(AName);
  if Result = nil then
    raise ERouteError.Create('No route named "' + AName + '"');
end;

function TCastaliaRouter.UrlFor(const AName: TCString;
  const AParams: array of const): TCString;
var
  Route: TRoute;
  Values, Used: TStringList;
  I: Integer;
  PName, PValue: TCString;
  Query: TCString;
begin
  Route := RouteNamed(AName);
  if Odd(Length(AParams)) then
    raise ERouteError.Create('UrlFor("' + AName +
      '"): parameters come in name/value pairs');
  Values := TStringList.Create;
  Used := TStringList.Create;
  try
    I := 0;
    while I < Length(AParams) do
    begin
      if not VarRecToCStr(AParams[I], PName) or (PName = '') then
        raise ERouteError.Create('UrlFor("' + AName + '"): argument ' + IntToStr(I + 1) +
          ' must be a parameter name');
      if not VarRecToCStr(AParams[I + 1], PValue) then
        raise ERouteError.Create('UrlFor("' + AName + '"): the value of "' + PName +
          '" has an unsupported type (use strings, integers or Booleans)');
      Values.Add(PName + '=' + PValue);       { Add, not Values[]: keeps empty values }
      Inc(I, 2);
    end;
    Result := Route.BuildUrl(Values, Used);
    Query := '';
    for I := 0 to Values.Count - 1 do
    begin
      PName := Values.Names[I];
      if Used.IndexOf(PName) >= 0 then Continue;
      if Query <> '' then Query := Query + '&';
      Query := Query + UrlEncode(PName) + '=' + UrlEncode(Values.Values[PName]);
    end;
    if Query <> '' then Result := Result + '?' + Query;
  finally
    Used.Free;
    Values.Free;
  end;
end;

procedure TCastaliaRouter.Dispatch(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Req.Urls := Self;
  RunFrom(0, Req, Res);
end;

procedure TCastaliaRouter.RunFrom(AIndex: Integer; Req: TCastaliaRequest;
  Res: TCastaliaResponse);
var
  E: TMiddlewareEntry;
  Proceed: Boolean;
begin
  if AIndex >= FMiddleware.Count then
  begin
    RouteRequest(Req, Res);
    Exit;
  end;
  E := TMiddlewareEntry(FMiddleware[AIndex]);
  if Assigned(E.Proc) then
  begin
    Proceed := True;
    E.Proc(Req, Res, Proceed);
    if Proceed then
      RunFrom(AIndex + 1, Req, Res);
  end
  else
    E.Intf.Handle(Req, Res, TPipelineStep.Create(Self, AIndex + 1, Req, Res));
end;

procedure TCastaliaRouter.RouteRequest(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  I, N: Integer;
  Route: TRoute;
  Candidates: TList;
  PathMatched: Boolean;
  Allow: TCString;
begin
  PathMatched := False;
  Allow := '';
  if FFrozen then
  begin
    Candidates := CandidatesFor(Req.Path);
    N := Candidates.Count;
  end
  else
  begin
    Candidates := nil;
    N := FRoutes.Count;
  end;
  for I := 0 to N - 1 do
  begin
    if Candidates <> nil then
      Route := TRoute(FRoutes[Integer(Candidates[I])])
    else
      Route := TRoute(FRoutes[I]);
    Req.RouteParams.Clear;
    if Route.Match(Req.Path, Req.RouteParams) then
    begin
      if (Route.Method = Req.Method) or
         ((Req.Method = 'HEAD') and (Route.Method = 'GET')) then
      begin
        Req.RouteName := Route.Name;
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
