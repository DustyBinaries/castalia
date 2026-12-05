unit TestCastaliaController;

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, TestFramework, CastaliaStrings, CastaliaJson, CastaliaHttp,
  CastaliaRouter, CastaliaContainer, CastaliaBinder, CastaliaController,
  CastaliaApp;

type
  TLevel = (lvLow, lvHigh);

  {$M+}
  TPerson = class(TPersistent)
  private
    FName: string;
    FAge: Integer;
    FLevel: Byte;
    FActive: Boolean;
    FKind: TLevel;
    FScore: Double;
    FBig: Int64;
    FSecret: string;
    FFixed: Integer;
    FCount: Cardinal;
  published
    property Name: string read FName write FName;
    property Age: Integer read FAge write FAge;
    property Level: Byte read FLevel write FLevel;
    property Active: Boolean read FActive write FActive;
    property Kind: TLevel read FKind write FKind;
    property Score: Double read FScore write FScore;
    property Big: Int64 read FBig write FBig;
    property Secret: string read FSecret write FSecret;
    property Fixed: Integer read FFixed;          { read-only }
    property Count: Cardinal read FCount write FCount;
  end;
  {$M-}

  TTestBinder = class(TTestCase)
  private
    FP: TPerson;
    function Set1(const AProp, AValue: string; out AError: string): Boolean;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure IntegerValid;
    procedure IntegerInvalidText;
    procedure SubrangeIsRangeChecked;
    procedure Int64HandlesLargeValues;
    procedure CardinalUsesFullUnsignedRange;
    procedure BooleanWords;
    procedure BooleanInvalid;
    procedure EnumByNameAnyCase;
    procedure EnumInvalidListsChoices;
    procedure FloatUsesDotSeparator;
    procedure FloatInvalid;
    procedure StringStoredAsIs;
    procedure UnknownPropertyIsAProgrammingError;
    procedure ReadOnlyPropertyIsAProgrammingError;
    procedure CanBindReportsBindable;
    procedure BindFieldsHonoursAllowlist;
    procedure BindFieldsLeavesAbsentFieldsAlone;
    procedure BindFieldsCollectsErrors;
    procedure BindFieldsRejectsUnbindableAllowedName;
  end;

  IGreeter = interface
    ['{C1D2E3F4-0001-4000-8000-0000000000B1}']
    function Hello: string;
  end;

  TTestController = class(TCastaliaController)
  private
    FId: Integer;
    FSlug: string;
    FFlag: Boolean;
    FCalls: Integer;
  protected
    procedure BeforeAction(const AAction: TCString; var Proceed: Boolean); override;
    procedure AfterAction(const AAction: TCString); override;
  public
    constructor Create; override;
    destructor Destroy; override;
    procedure Hidden;                      { public, NOT published: not an action }
  published
    property Id: Integer read FId write FId;
    property Slug: string read FSlug write FSlug;
    property Flag: Boolean read FFlag write FFlag;
    procedure Index;
    procedure Show;
    procedure Boom;
    procedure Missing;
    procedure Greet;
    procedure Make;
    procedure Echo;
    procedure Redirected;
  end;

  TPartialResource = class(TCastaliaController)
  published
    procedure Index;
    procedure Show;
    procedure Remove;
  end;

  TFullResource = class(TCastaliaController)
  published
    procedure Index;
    procedure Show;
    procedure Store;
    procedure Update;
    procedure Delete;
  end;

  TEmptyResource = class(TCastaliaController)
  public
    procedure Index;
  end;

  TTestControllers = class(TTestCase)
  private
    FApp: TCastaliaApp;
    function Call(const AMethod, APath: string; const ABody: string = '';
      const AHeaders: string = ''): TCastaliaResponse;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure GetDispatchesToPublishedAction;
    procedure ActionNameIsCaseInsensitive;
    procedure RouteParamsBoundIntoPublishedProperties;
    procedure BadRouteParamIs400AndActionNotCalled;
    procedure FreshInstancePerRequest;
    procedure InstanceFreedAfterRequestAndAfterException;
    procedure UnknownActionFailsAtRegistration;
    procedure UnpublishedMethodIsNotAnAction;
    procedure BeforeActionCanStopTheRequest;
    procedure AfterActionRunsOnlyOnSuccess;
    procedure ServicesResolvedFromRequestScope;
    procedure MissingScopeGivesClearError;
    procedure FailHelperGivesJsonError;
    procedure BindAppliesAllowlistAndValidates;
    procedure BindRejectsNonObjectBody;
    procedure CreatedHelperSetsLocation;
    procedure GroupPrefixAppliesToControllerRoutes;
    procedure ResourceMapsOnlyPublishedActions;
    procedure ResourceMapsAllStandardActions;
    procedure ResourceWithoutActionsRaises;
  end;

implementation

var
  Alive: Integer = 0;
  Log: string = '';

{ ---- binder ---- }

procedure TTestBinder.SetUp;
begin
  FP := TPerson.Create;
end;

procedure TTestBinder.TearDown;
begin
  FP.Free;
end;

function TTestBinder.Set1(const AProp, AValue: string; out AError: string): Boolean;
begin
  Result := SetPropertyFromText(FP, AProp, AValue, AError);
end;

procedure TTestBinder.IntegerValid;
var
  E: string;
begin
  Check(Set1('Age', '42', E));
  CheckEquals(42, FP.Age);
  Check(Set1('age', '-7', E), 'case-insensitive name');
  CheckEquals(-7, FP.Age);
  Check(Set1('Age', '2147483647', E));
  CheckEquals(High(Integer), FP.Age);
end;

procedure TTestBinder.IntegerInvalidText;
var
  E: string;
  I: Integer;
const
  Bad: array[0..6] of string = ('', 'abc', '12x', '1.5', ' 5', '+5', '--5');
begin
  FP.Age := 99;
  for I := 0 to High(Bad) do
  begin
    CheckFalse(Set1('Age', Bad[I], E), 'rejects "' + Bad[I] + '"');
    CheckEquals('must be an integer', E);
  end;
  CheckEquals(99, FP.Age, 'unchanged after failures');
  CheckFalse(Set1('Age', '2147483648', E), 'overflow');
end;

procedure TTestBinder.SubrangeIsRangeChecked;
var
  E: string;
begin
  Check(Set1('Level', '255', E));
  CheckEquals(255, FP.Level);
  CheckFalse(Set1('Level', '256', E));
  CheckEquals('must be between 0 and 255', E);
  CheckFalse(Set1('Level', '-1', E));
  CheckEquals(255, FP.Level, 'unchanged');
end;

procedure TTestBinder.Int64HandlesLargeValues;
var
  E: string;
begin
  Check(Set1('Big', '9223372036854775807', E));
  Check(FP.Big = High(Int64));
  Check(Set1('Big', '-9223372036854775808', E));
  CheckFalse(Set1('Big', '9223372036854775808', E), 'one past max');
  CheckFalse(Set1('Big', '99999999999999999999', E), 'too many digits');
end;

procedure TTestBinder.CardinalUsesFullUnsignedRange;
var
  E: string;
begin
  Check(Set1('Count', '4294967295', E));
  Check(FP.Count = High(Cardinal), 'max Cardinal round-trips');
  Check(Set1('Count', '0', E));
  CheckFalse(Set1('Count', '4294967296', E), 'one past max');
  CheckFalse(Set1('Count', '-1', E), 'negative');
  Check(FP.Count = 0, 'unchanged after failures');
end;

procedure TTestBinder.BooleanWords;
var
  E: string;
  I: Integer;
const
  T: array[0..4] of string = ('true', 'TRUE', '1', 'yes', 'On');
  F: array[0..4] of string = ('false', 'False', '0', 'no', 'OFF');
begin
  for I := 0 to High(T) do
  begin
    FP.Active := False;
    Check(Set1('Active', T[I], E), T[I]);
    Check(FP.Active, T[I]);
  end;
  for I := 0 to High(F) do
  begin
    FP.Active := True;
    Check(Set1('Active', F[I], E), F[I]);
    CheckFalse(FP.Active, F[I]);
  end;
end;

procedure TTestBinder.BooleanInvalid;
var
  E: string;
begin
  CheckFalse(Set1('Active', 'maybe', E));
  CheckEquals('must be true or false', E);
  CheckFalse(Set1('Active', '', E));
end;

procedure TTestBinder.EnumByNameAnyCase;
var
  E: string;
begin
  Check(Set1('Kind', 'lvHigh', E));
  Check(FP.Kind = lvHigh);
  Check(Set1('Kind', 'LVLOW', E));
  Check(FP.Kind = lvLow);
end;

procedure TTestBinder.EnumInvalidListsChoices;
var
  E: string;
begin
  CheckFalse(Set1('Kind', 'huge', E));
  CheckEquals('must be one of: lvLow, lvHigh', E);
end;

procedure TTestBinder.FloatUsesDotSeparator;
var
  E: string;
begin
  Check(Set1('Score', '3.25', E));
  CheckEquals(3.25, FP.Score, 0.0001);
  Check(Set1('Score', '-2', E));
  CheckEquals(-2, FP.Score, 0.0001);
  Check(Set1('Score', ' 1.5 ', E), 'surrounding spaces tolerated');
  CheckEquals(1.5, FP.Score, 0.0001);
end;

procedure TTestBinder.FloatInvalid;
var
  E: string;
begin
  CheckFalse(Set1('Score', 'abc', E));
  CheckEquals('must be a number', E);
  CheckFalse(Set1('Score', '', E));
  CheckFalse(Set1('Score', '1,5', E), 'comma is not a decimal separator');
end;

procedure TTestBinder.StringStoredAsIs;
var
  E: string;
begin
  Check(Set1('Name', 'caf'#$C3#$A9' ' + #$E2#$82#$AC, E));
  CheckEquals('caf'#$C3#$A9' ' + #$E2#$82#$AC, FP.Name);
  Check(Set1('Name', '', E), 'empty string is a valid string');
  CheckEquals('', FP.Name);
end;

procedure TTestBinder.UnknownPropertyIsAProgrammingError;
var
  E: string;
begin
  try
    Set1('Nope', '1', E);
    Fail('expected EBindError');
  except
    on EBindError do ;
  end;
end;

procedure TTestBinder.ReadOnlyPropertyIsAProgrammingError;
var
  E: string;
begin
  try
    Set1('Fixed', '1', E);
    Fail('expected EBindError');
  except
    on EBindError do ;
  end;
end;

procedure TTestBinder.CanBindReportsBindable;
begin
  Check(CanBind(FP, 'name'));
  Check(CanBind(FP, 'Kind'));
  CheckFalse(CanBind(FP, 'Fixed'), 'read-only');
  CheckFalse(CanBind(FP, 'Nope'));
  CheckFalse(CanBind(FP, 'ClassName'), 'not a published property');
end;

procedure TTestBinder.BindFieldsHonoursAllowlist;
var
  Src, Errs: TStringList;
begin
  Src := TStringList.Create;
  Errs := TStringList.Create;
  try
    Src.Text := 'name=Ada'#13#10'secret=hacked'#13#10'age=36';
    Check(BindFields(FP, Src, 'name,age', Errs));
    CheckEquals('Ada', FP.Name);
    CheckEquals(36, FP.Age);
    CheckEquals('', FP.Secret, 'not in the allowlist: never touched');
    CheckEquals(0, Errs.Count);
  finally
    Errs.Free;
    Src.Free;
  end;
end;

procedure TTestBinder.BindFieldsLeavesAbsentFieldsAlone;
var
  Src: TStringList;
begin
  Src := TStringList.Create;
  try
    FP.Name := 'keep';
    FP.Age := 5;
    Src.Text := 'age=6';
    Check(BindFields(FP, Src, 'name, age', nil));
    CheckEquals('keep', FP.Name, 'absent field untouched');
    CheckEquals(6, FP.Age);
  finally
    Src.Free;
  end;
end;

procedure TTestBinder.BindFieldsCollectsErrors;
var
  Src, Errs: TStringList;
begin
  Src := TStringList.Create;
  Errs := TStringList.Create;
  try
    Src.Text := 'name=Ada'#13#10'age=old'#13#10'active=maybe';
    CheckFalse(BindFields(FP, Src, 'name,age,active', Errs));
    CheckEquals('Ada', FP.Name, 'valid fields are still bound');
    CheckEquals(2, Errs.Count);
    CheckEquals('must be an integer', Errs.Values['age']);
    CheckEquals('must be true or false', Errs.Values['active']);
  finally
    Errs.Free;
    Src.Free;
  end;
end;

procedure TTestBinder.BindFieldsRejectsUnbindableAllowedName;
var
  Src: TStringList;
begin
  Src := TStringList.Create;
  try
    try
      BindFields(FP, Src, 'name,typo', nil);
      Fail('expected EBindError');
    except
      on EBindError do ;
    end;
  finally
    Src.Free;
  end;
end;

{ ---- controllers ---- }

type
  TGreeter = class(TInterfacedObject, IGreeter)
  public
    function Hello: string;
  end;

function TGreeter.Hello: string;
begin
  Result := 'hi from the container';
end;

constructor TTestController.Create;
begin
  inherited Create;
  Inc(Alive);
end;

destructor TTestController.Destroy;
begin
  Dec(Alive);
  inherited Destroy;
end;

procedure TTestController.BeforeAction(const AAction: TCString; var Proceed: Boolean);
begin
  Inc(FCalls);
  Log := Log + 'before:' + AAction + ';';
  if Request.Header('X-Deny') <> '' then
  begin
    Response.Error(403, 'denied');
    Proceed := False;
  end;
end;

procedure TTestController.AfterAction(const AAction: TCString);
begin
  Log := Log + 'after:' + AAction + ';';
end;

procedure TTestController.Hidden;
begin
end;

procedure TTestController.Index;
begin
  Respond(200, '{"calls":' + IntToStr(FCalls) + '}');
end;

procedure TTestController.Show;
var
  F: string;
begin
  if FFlag then F := 'true' else F := 'false';
  Respond(200, '{"id":' + IntToStr(FId) + ',"slug":' + JsonStr(FSlug) +
    ',"flag":' + F + '}');
end;

procedure TTestController.Boom;
begin
  raise Exception.Create('boom');
end;

procedure TTestController.Missing;
begin
  Fail(404, 'no such thing');
end;

procedure TTestController.Greet;
var
  G: IGreeter;
begin
  Require(IGreeter, G);
  Respond(200, '{"msg":' + JsonStr(G.Hello) + '}');
end;

procedure TTestController.Make;
var
  P: TPerson;
begin
  P := TPerson.Create;
  try
    if not Bind(P, 'name,age,active') then Exit;
    Respond(201, '{"name":' + JsonStr(P.Name) + ',"age":' + IntToStr(P.Age) +
      ',"secret":' + JsonStr(P.Secret) + '}');
  finally
    P.Free;
  end;
end;

procedure TTestController.Echo;
begin
  Respond(200, '{"keys":' + IntToStr(Input.Count) + '}');
end;

procedure TTestController.Redirected;
begin
  Created('/things/9', '{"id":9}');
end;

procedure TPartialResource.Index;
begin
  Response.Json(200, '{"action":"index"}');
end;

procedure TPartialResource.Show;
begin
  Response.Json(200, '{"action":"show:' + Request.Route('id') + '"}');
end;

procedure TPartialResource.Remove;
begin
end;

procedure TFullResource.Index;
begin
  Response.Json(200, '{"action":"index"}');
end;

procedure TFullResource.Show;
begin
  Response.Json(200, '{"action":"show"}');
end;

procedure TFullResource.Store;
begin
  Response.Json(201, '{"action":"store"}');
end;

procedure TFullResource.Update;
begin
  Response.Json(200, '{"action":"update:' + Request.Method + '"}');
end;

procedure TFullResource.Delete;
begin
  Response.NoContent;
end;

procedure TEmptyResource.Index;
begin
end;

procedure TTestControllers.SetUp;
begin
  Alive := 0;
  Log := '';
  FApp := TCastaliaApp.Create(0);
  FApp.Container.AddInstance(IGreeter, TGreeter.Create);
  FApp.Router.Get('/index', TTestController, 'Index');
  FApp.Router.Get('/things/:id/:slug', TTestController, 'Show');
  FApp.Router.Get('/boom', TTestController, 'Boom');
  FApp.Router.Get('/missing', TTestController, 'Missing');
  FApp.Router.Get('/greet', TTestController, 'Greet');
  FApp.Router.Post('/make', TTestController, 'Make');
  FApp.Router.Post('/echo', TTestController, 'Echo');
  FApp.Router.Post('/created', TTestController, 'Redirected');
end;

procedure TTestControllers.TearDown;
begin
  FApp.Free;
end;

function TTestControllers.Call(const AMethod, APath, ABody, AHeaders: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create(AMethod, APath, ABody, AHeaders);
  try
    Result := TCastaliaResponse.Create;
    FApp.Handle(Req, Result);
  finally
    Req.Free;
  end;
end;

procedure TTestControllers.GetDispatchesToPublishedAction;
var
  R: TCastaliaResponse;
begin
  R := Call('GET', '/index');
  try
    CheckEquals(200, R.Status);
    CheckEquals('{"calls":1}', R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestControllers.ActionNameIsCaseInsensitive;
var
  Router: TCastaliaRouter;
begin
  Router := TCastaliaRouter.Create;
  try
    Router.Get('/x', TTestController, 'iNdEx');     { must not raise }
  finally
    Router.Free;
  end;
end;

procedure TTestControllers.RouteParamsBoundIntoPublishedProperties;
var
  R: TCastaliaResponse;
begin
  R := Call('GET', '/things/42/caf'#$C3#$A9);
  try
    CheckEquals(200, R.Status);
    CheckEquals('{"id":42,"slug":"caf' + #92 + 'u00e9","flag":false}', R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestControllers.BadRouteParamIs400AndActionNotCalled;
var
  R: TCastaliaResponse;
begin
  R := Call('GET', '/things/abc/x');
  try
    CheckEquals(400, R.Status);
    Check(Pos('route parameter', R.Body) > 0, 'says what failed: ' + R.Body);
    Check(Pos('id', R.Body) > 0, 'names the parameter: ' + R.Body);
    Check(Pos('must be an integer', R.Body) > 0, R.Body);
    CheckEquals('', Log, 'neither hook nor action ran');
  finally
    R.Free;
  end;
end;

procedure TTestControllers.FreshInstancePerRequest;
var
  R: TCastaliaResponse;
begin
  Call('GET', '/index').Free;
  Call('GET', '/index').Free;
  R := Call('GET', '/index');
  try
    CheckEquals('{"calls":1}', R.Body, 'fields do not leak between requests');
  finally
    R.Free;
  end;
end;

procedure TTestControllers.InstanceFreedAfterRequestAndAfterException;
var
  R: TCastaliaResponse;
begin
  Call('GET', '/index').Free;
  CheckEquals(0, Alive, 'freed after a normal request');
  R := Call('GET', '/boom');
  try
    CheckEquals(500, R.Status);
    CheckEquals(0, Alive, 'freed after an exception');
  finally
    R.Free;
  end;
end;

procedure TTestControllers.UnknownActionFailsAtRegistration;
var
  Router: TCastaliaRouter;
begin
  Router := TCastaliaRouter.Create;
  try
    try
      Router.Get('/x', TTestController, 'Nope');
      Fail('expected EControllerError');
    except
      on E: EControllerError do
        Check(Pos('Nope', E.Message) > 0, E.Message);
    end;
  finally
    Router.Free;
  end;
end;

procedure TTestControllers.UnpublishedMethodIsNotAnAction;
var
  Router: TCastaliaRouter;
begin
  Router := TCastaliaRouter.Create;
  try
    try
      Router.Get('/x', TTestController, 'Hidden');     { public, not published }
      Fail('expected EControllerError');
    except
      on EControllerError do ;
    end;
    try
      Router.Get('/x', TTestController, 'Free');       { inherited public methods too }
      Fail('expected EControllerError for Free');
    except
      on EControllerError do ;
    end;
  finally
    Router.Free;
  end;
end;

procedure TTestControllers.BeforeActionCanStopTheRequest;
var
  R: TCastaliaResponse;
begin
  R := Call('GET', '/index', '', 'X-Deny=1');
  try
    CheckEquals(403, R.Status);
    CheckEquals('before:Index;', Log, 'action and AfterAction skipped');
  finally
    R.Free;
  end;
end;

procedure TTestControllers.AfterActionRunsOnlyOnSuccess;
begin
  Call('GET', '/index').Free;
  CheckEquals('before:Index;after:Index;', Log);
  Log := '';
  Call('GET', '/boom').Free;
  CheckEquals('before:Boom;', Log, 'no after: after an exception');
end;

procedure TTestControllers.ServicesResolvedFromRequestScope;
var
  R: TCastaliaResponse;
begin
  R := Call('GET', '/greet');
  try
    CheckEquals(200, R.Status);
    CheckEquals('{"msg":"hi from the container"}', R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestControllers.MissingScopeGivesClearError;
var
  Router: TCastaliaRouter;
  Req: TCastaliaRequest;
  Res: TCastaliaResponse;
begin
  Router := TCastaliaRouter.Create;
  Req := TCastaliaRequest.Create('GET', '/greet');       { no scope assigned }
  Res := TCastaliaResponse.Create;
  try
    Router.Get('/greet', TTestController, 'Greet');
    try
      Router.Dispatch(Req, Res);
      Fail('expected EServiceError');
    except
      on E: EServiceError do
        Check(Pos('scope', E.Message) > 0, E.Message);
    end;
  finally
    Res.Free;
    Req.Free;
    Router.Free;
  end;
end;

procedure TTestControllers.FailHelperGivesJsonError;
var
  R: TCastaliaResponse;
begin
  FApp.Router.Get('/missing', TTestController, 'Missing');
  R := Call('GET', '/missing');
  try
    CheckEquals(404, R.Status);
    CheckEquals('{"error":"no such thing"}', R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestControllers.BindAppliesAllowlistAndValidates;
var
  R: TCastaliaResponse;
begin
  R := Call('POST', '/make', '{"name":"Ada","age":36,"secret":"hacked"}');
  try
    CheckEquals(201, R.Status);
    CheckEquals('{"name":"Ada","age":36,"secret":""}', R.Body,
      'secret is not allowlisted so the client cannot set it');
  finally
    R.Free;
  end;
  R := Call('POST', '/make', '{"name":"Ada","age":"old"}');
  try
    CheckEquals(422, R.Status);
    CheckEquals('{"error":"Validation failed","fields":{"age":"must be an integer"}}', R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestControllers.BindRejectsNonObjectBody;
var
  R: TCastaliaResponse;
begin
  R := Call('POST', '/echo', '[1]');
  try
    CheckEquals(400, R.Status);
  finally
    R.Free;
  end;
  R := Call('POST', '/echo', '{"a":1,"b":2}');
  try
    CheckEquals('{"keys":2}', R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestControllers.CreatedHelperSetsLocation;
var
  R: TCastaliaResponse;
begin
  R := Call('POST', '/created');
  try
    CheckEquals(201, R.Status);
    CheckEquals('/things/9', R.Header('Location'));
    CheckEquals('{"id":9}', R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestControllers.GroupPrefixAppliesToControllerRoutes;
var
  R: TCastaliaResponse;
begin
  FApp.Router.Group('/api');
  try
    FApp.Router.Get('/grouped', TTestController, 'Index');
  finally
    FApp.Router.EndGroup;
  end;
  R := Call('GET', '/api/grouped');
  try
    CheckEquals(200, R.Status);
  finally
    R.Free;
  end;
end;

procedure TTestControllers.ResourceMapsOnlyPublishedActions;
var
  R: TCastaliaResponse;
begin
  FApp.Router.Resource('/p', TPartialResource);
  R := Call('GET', '/p');
  try
    CheckEquals('{"action":"index"}', R.Body);
  finally
    R.Free;
  end;
  R := Call('GET', '/p/7');
  try
    CheckEquals('{"action":"show:7"}', R.Body);
  finally
    R.Free;
  end;
  R := Call('POST', '/p');
  try
    CheckEquals(405, R.Status, 'Store is not published, so no POST route');
    CheckEquals('GET', R.Header('Allow'));
  finally
    R.Free;
  end;
  R := Call('DELETE', '/p/7');
  try
    CheckEquals(405, R.Status, 'Delete is not published (Remove is not a standard name)');
  finally
    R.Free;
  end;
end;

procedure TTestControllers.ResourceMapsAllStandardActions;
var
  R: TCastaliaResponse;
begin
  FApp.Router.Resource('/f', TFullResource);
  R := Call('POST', '/f');
  try
    CheckEquals('{"action":"store"}', R.Body);
  finally
    R.Free;
  end;
  R := Call('PUT', '/f/1');
  try
    CheckEquals('{"action":"update:PUT"}', R.Body);
  finally
    R.Free;
  end;
  R := Call('PATCH', '/f/1');
  try
    CheckEquals('{"action":"update:PATCH"}', R.Body);
  finally
    R.Free;
  end;
  R := Call('DELETE', '/f/1');
  try
    CheckEquals(204, R.Status);
  finally
    R.Free;
  end;
end;

procedure TTestControllers.ResourceWithoutActionsRaises;
begin
  try
    FApp.Router.Resource('/e', TEmptyResource);     { Index exists but is public, not published }
    Fail('expected EControllerError');
  except
    on EControllerError do ;
  end;
end;

initialization
  RegisterTest(TTestBinder.Suite);
  RegisterTest(TTestControllers.Suite);

end.
