unit CastaliaController;

{$I Castalia.inc}

{ Controllers with published actions (ROADMAP phase 3).

      type
        TUserController = class(TCastaliaController)
        private
          FId: Integer;
        published
          property Id: Integer read FId write FId;     // bound from the ":id" route parameter
          procedure Index;                             // actions: published, no parameters
          procedure Show;
        end;

      Router.Get('/api/users', TUserController, 'Index');
      Router.Get('/api/users/:id', TUserController, 'Show');
      Router.Resource('/api/users', TUserController);   // maps standard action names

  How it works
    - A NEW controller object is created for every request and freed afterwards, so
      its fields are request state and need no locking. Share state through the
      service container, not through controller fields.
    - Actions are published methods named at registration. The name is checked then
      (EControllerError if it is not a published method), so a typo fails at startup.
      Only registered routes can reach an action.
    - Route parameters are bound into same-named published properties before the
      action runs, converted and range-checked (see CastaliaBinder). A value that
      does not convert answers 400 and the action is not called.
    - Request fields (JSON body) are bound with Bind(Target, 'allowed,names'), an
      explicit allowlist, so a client can never set properties you did not name.

  Rules Delphi 7 forces on actions
    - The signature must be exactly  procedure Name;  Delphi 7 stores no parameter
      information for published methods, so a different signature cannot be detected
      and would crash. Receive data through Request, Response, route-bound
      properties and the helpers below.
    - A controller descendant needs published members only for actions and
      route-bound properties; everything else should be private/protected. }

interface

uses
  Classes, SysUtils, TypInfo, CastaliaStrings, CastaliaJson, CastaliaHttp,
  CastaliaContainer, CastaliaBinder, CastaliaValidation, CastaliaSession;

type
  EControllerError = class(Exception);

  TControllerAction = procedure of object;

  {$M+}   { descendants get RTTI for their published members }
  TCastaliaController = class
  private
    FRequest: TCastaliaRequest;
    FResponse: TCastaliaResponse;
    FInput: TStringList;
    procedure BindRouteParams;
  protected
    { Runs before the action (after route binding). Set Proceed := False after
      writing a response to skip the action, e.g. an authorisation check. }
    procedure BeforeAction(const AAction: TCString; var Proceed: Boolean); virtual;
    { Runs after an action that completed without raising. }
    procedure AfterAction(const AAction: TCString); virtual;

    { The JSON body as Name=Value pairs (JsonParseFlat), parsed once. Raises
      EHttpError 400 if the body is not a flat JSON object. }
    function Input: TStrings;
    function Query(const AName: TCString; const ADefault: TCString = ''): TCString;
    function Header(const AName: TCString): TCString;
    { A cookie sent by the client, ADefault if absent. }
    function Cookie(const AName: TCString; const ADefault: TCString = ''): TCString;
    { This request's session. Raises if the session middleware is not installed
      (see CastaliaSession); the session is only loaded when first used. }
    function Session: TCastaliaSession;
    { Route parameter text, '' if the route has no such parameter. }
    function Param(const AName: TCString): TCString;

    { Binds the allowed JSON body fields into ATarget (see BindFields). On a bad
      value it writes a 422 response listing the offending fields and returns
      False: the action should then simply Exit. }
    function Bind(ATarget: TObject; const AAllowed: TCString): Boolean;

    { Validates the JSON body with a rule string such as
      'title=required|max:200;email=email' (see CastaliaValidation). On failure it
      writes the 422 response (Invalid) and returns False: the action should Exit.
      Validate before Bind: the rules see the raw text. }
    function Validate(const ARules: TCString): Boolean; overload;
    function Validate(AValidator: TCastaliaValidator): Boolean; overload;

    { URL of a named route: UrlFor('todos.show', ['id', 5]). }
    function UrlFor(const AName: TCString; const AParams: array of const): TCString;
    procedure Respond(AStatus: Integer; const AJson: TCString);
    procedure Created(const ALocation, AJson: TCString);
    procedure NoContent;
    { Stops the action with a JSON error: raises EHttpError. }
    procedure Fail(AStatus: Integer; const AMessage: TCString);
    { Answers 422 with the error text "Validation failed" and a "fields" object
      mapping each field to its message. AErrors holds Name=message lines. }
    procedure Invalid(AErrors: TStrings);

    { Services from the request's scope. Require raises EServiceNotFound. }
    function Resolve(const IID: TGUID; out Intf): Boolean;
    procedure Require(const IID: TGUID; out Intf);

    property Request: TCastaliaRequest read FRequest;
    property Response: TCastaliaResponse read FResponse;
  public
    constructor Create; virtual;
    destructor Destroy; override;
    { Called by the router: bind route parameters, run the hooks and the action. }
    procedure Execute(AReq: TCastaliaRequest; ARes: TCastaliaResponse;
      const AAction: TCString; ACode: Pointer);
  end;
  {$M-}

  TControllerClass = class of TCastaliaController;

  { What the router registers for "Controller.Action": it creates a controller for
    each request, runs the action and frees it. Owned by the router. }
  TControllerRoute = class
  private
    FClass: TControllerClass;
    FAction: TCString;
    FCode: Pointer;
  public
    { Raises EControllerError if AAction is not a published method of AClass. }
    constructor Create(AClass: TControllerClass; const AAction: TCString);
    procedure Handle(Req: TCastaliaRequest; Res: TCastaliaResponse);
    property ControllerClass: TControllerClass read FClass;
    property Action: TCString read FAction;
  end;

implementation

{ TCastaliaController }

constructor TCastaliaController.Create;
begin
  inherited Create;
end;

destructor TCastaliaController.Destroy;
begin
  FInput.Free;
  inherited Destroy;
end;

procedure TCastaliaController.BeforeAction(const AAction: TCString; var Proceed: Boolean);
begin
end;

procedure TCastaliaController.AfterAction(const AAction: TCString);
begin
end;

procedure TCastaliaController.BindRouteParams;
var
  I: Integer;
  Name, Err: TCString;
begin
  for I := 0 to FRequest.RouteParams.Count - 1 do
  begin
    Name := FRequest.RouteParams.Names[I];
    if CanBind(Self, Name) then
      if not SetPropertyFromText(Self, Name, FRequest.RouteParams.Values[Name], Err) then
        raise EHttpError.Create(400, 'Invalid route parameter "' + Name + '": ' + Err);
  end;
end;

procedure TCastaliaController.Execute(AReq: TCastaliaRequest; ARes: TCastaliaResponse;
  const AAction: TCString; ACode: Pointer);
var
  Method: TMethod;
  Action: TControllerAction;
  Proceed: Boolean;
begin
  FRequest := AReq;
  FResponse := ARes;
  BindRouteParams;
  Proceed := True;
  BeforeAction(AAction, Proceed);
  if not Proceed then Exit;
  Method.Code := ACode;
  Method.Data := Self;
  Action := TControllerAction(Method);
  Action();
  AfterAction(AAction);
end;

function TCastaliaController.Input: TStrings;
begin
  if FInput = nil then
  begin
    FInput := TStringList.Create;
    if not JsonParseFlat(FRequest.Body, FInput) then
      raise EHttpError.Create(400, 'Body must be a flat JSON object');
  end;
  Result := FInput;
end;

function TCastaliaController.Query(const AName, ADefault: TCString): TCString;
begin
  Result := FRequest.Query(AName, ADefault);
end;

function TCastaliaController.Header(const AName: TCString): TCString;
begin
  Result := FRequest.Header(AName);
end;

function TCastaliaController.Cookie(const AName, ADefault: TCString): TCString;
begin
  Result := FRequest.Cookie(AName, ADefault);
end;

function TCastaliaController.Session: TCastaliaSession;
begin
  Result := SessionOf(FRequest);
  if Result = nil then
    raise ESessionError.Create('Sessions are not enabled: add Router.Use(Sessions.Middleware) ' +
      'and App.AddFinisher(Sessions.Finish)');
end;

function TCastaliaController.Param(const AName: TCString): TCString;
begin
  Result := FRequest.Route(AName);
end;

function TCastaliaController.Bind(ATarget: TObject; const AAllowed: TCString): Boolean;
var
  Errors: TStringList;
begin
  Errors := TStringList.Create;
  try
    Result := BindFields(ATarget, Input, AAllowed, Errors);
    if not Result then
      Invalid(Errors);
  finally
    Errors.Free;
  end;
end;

function TCastaliaController.Validate(const ARules: TCString): Boolean;
var
  Errors: TStringList;
begin
  Errors := TStringList.Create;
  try
    Result := ValidateFields(Input, ARules, Errors);
    if not Result then
      Invalid(Errors);
  finally
    Errors.Free;
  end;
end;

function TCastaliaController.Validate(AValidator: TCastaliaValidator): Boolean;
begin
  Result := AValidator.Validate(Input);
  if not Result then
    Invalid(AValidator.Errors);
end;

function TCastaliaController.UrlFor(const AName: TCString;
  const AParams: array of const): TCString;
begin
  Result := FRequest.UrlFor(AName, AParams);
end;

procedure TCastaliaController.Respond(AStatus: Integer; const AJson: TCString);
begin
  FResponse.Json(AStatus, AJson);
end;

procedure TCastaliaController.Created(const ALocation, AJson: TCString);
begin
  FResponse.SetHeader('Location', ALocation);
  FResponse.Json(201, AJson);
end;

procedure TCastaliaController.NoContent;
begin
  FResponse.NoContent;
end;

procedure TCastaliaController.Fail(AStatus: Integer; const AMessage: TCString);
begin
  raise EHttpError.Create(AStatus, AMessage);
end;

procedure TCastaliaController.Invalid(AErrors: TStrings);
var
  I: Integer;
  Fields: TCString;
begin
  Fields := '';
  for I := 0 to AErrors.Count - 1 do
  begin
    if I > 0 then Fields := Fields + ',';
    Fields := Fields + JsonStr(AErrors.Names[I]) + ':' +
      JsonStr(AErrors.Values[AErrors.Names[I]]);
  end;
  FResponse.Json(422, '{"error":"Validation failed","fields":{' + Fields + '}}');
end;

function TCastaliaController.Resolve(const IID: TGUID; out Intf): Boolean;
begin
  if FRequest.Scope = nil then
    raise EServiceError.Create('No service scope on this request (is it dispatched by TCastaliaApp?)');
  Result := FRequest.Scope.Resolve(IID, Intf);
end;

procedure TCastaliaController.Require(const IID: TGUID; out Intf);
begin
  if FRequest.Scope = nil then
    raise EServiceError.Create('No service scope on this request (is it dispatched by TCastaliaApp?)');
  FRequest.Scope.Require(IID, Intf);
end;

{ TControllerRoute }

constructor TControllerRoute.Create(AClass: TControllerClass; const AAction: TCString);
begin
  inherited Create;
  FClass := AClass;
  FAction := AAction;
  FCode := AClass.MethodAddress(AAction);       { published methods only }
  if FCode = nil then
    raise EControllerError.Create(AClass.ClassName + ' has no published action "' +
      AAction + '" (declare it in a published section as: procedure ' +
      AAction + ';)');
end;

procedure TControllerRoute.Handle(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Controller: TCastaliaController;
begin
  Controller := FClass.Create;
  try
    Controller.Execute(Req, Res, FAction, FCode);
  finally
    Controller.Free;
  end;
end;

end.
