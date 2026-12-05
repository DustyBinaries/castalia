unit TestCastaliaRouteFeatures;

{ Route constraints, named routes and URL generation. }

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, TestFramework, CastaliaStrings, CastaliaHttp, CastaliaRouter,
  CastaliaRouteConstraints, CastaliaController, CastaliaApp;

type
  TTestConstraints = class(TTestCase)
  private
    procedure Accepts(const ASpec, AValue: string);
    procedure Rejects(const ASpec, AValue: string);
    procedure InvalidSpec(const ASpec: string);
  published
    procedure IntAcceptsOptionallySignedDigits;
    procedure IntRejectsEverythingElse;
    procedure IntHugeNumbersOnlyWithoutRange;
    procedure IntRanges;
    procedure AlphaAndAlnum;
    procedure SlugRules;
    procedure UuidFormat;
    procedure HexDigits;
    procedure InListIsCaseSensitive;
    procedure LenRanges;
    procedure NonAsciiNeverSatisfiesLetterKinds;
    procedure InvalidSpecsRaiseAtRegistration;
    procedure SpecIsKept;
  end;

  TTestConstrainedRoutes = class(TTestCase)
  private
    FRouter: TCastaliaRouter;
    FLog: string;
    procedure ById(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure ByName(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Any(Req: TCastaliaRequest; Res: TCastaliaResponse);
    function Run(const AMethod, APath: string): TCastaliaResponse;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure InlineConstraintFiltersMatches;
    procedure FailingConstraintFallsThroughToNextRoute;
    procedure FailingConstraintIs404NotAnError;
    procedure WrongMethodOnConstrainedPathIs404Not405;
    procedure WhereAddsConstraintFluently;
    procedure WhereRejectsUnknownParameterAndWildcard;
    procedure BadInlineSyntaxRaises;
    procedure PatternKeepsConstraintText;
    procedure ConstraintReportedPerParameter;
    procedure ParameterNamesDoNotIncludeConstraint;
    procedure GroupPrefixMayContainConstrainedParams;
  end;

  IPing = interface
    ['{D1E2F3A4-0001-4000-8000-0000000000C1}']
  end;

  TLinkController = class(TCastaliaController)
  published
    procedure Index;
    procedure Show;
    procedure Store;
    procedure Update;
    procedure Delete;
    procedure Where;
  end;

  TTestNamedRoutes = class(TTestCase)
  private
    FApp: TCastaliaApp;
    FSeenName: string;
    FSeenUrl: string;
    procedure Handler(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure LinkHandler(Req: TCastaliaRequest; Res: TCastaliaResponse);
    function Call(const AMethod, APath: string): TCastaliaResponse;
    procedure ExpectRouteError(const AName: string; const AParams: array of const);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure NamedRouteBuildsItsUrl;
    procedure GroupPrefixIsPartOfTheUrl;
    procedure ValuesArePercentEncoded;
    procedure Utf8ValuesAreEncodedAsBytes;
    procedure ExtraPairsBecomeQueryString;
    procedure QueryValuesAreEncodedToo;
    procedure WildcardKeepsSlashesAndEncodesPieces;
    procedure WildcardMayBeOmitted;
    procedure RootRouteIsSlash;
    procedure IntegerInt64BooleanAndCharValues;
    procedure MissingParameterRaises;
    procedure ConstraintViolationRaises;
    procedure EmptyValueRaises;
    procedure OddArgumentCountRaises;
    procedure UnsupportedValueTypeRaises;
    procedure UnknownNameRaises;
    procedure DuplicateNameRaises;
    procedure RenamingRaises;
    procedure EmptyNameRaises;
    procedure NamesAreCaseSensitive;
    procedure HasRouteAndRouteNamed;
    procedure GeneratedUrlMatchesTheRoute;
    procedure RequestKnowsMatchedRouteName;
    procedure UnnamedRouteHasEmptyName;
    procedure HandlerCanGenerateLinks;
    procedure ControllerCanGenerateLinks;
    procedure RequestWithoutRouterCannotGenerate;
    procedure ResourceNamesRoutesWithPrefix;
    procedure ResourceWithoutPrefixIsUnnamed;
    procedure ResourceIdConstraintApplies;
    procedure ResourceNamesClashRaise;
  end;

  TTestUrlHelpers = class(TTestCase)
  published
    procedure UrlEncodeLeavesUnreservedAlone;
    procedure UrlEncodeEscapesReservedAndSpace;
    procedure UrlEncodeUsesUtf8Bytes;
    procedure UrlEncodeEmpty;
    procedure VarRecConversions;
    procedure VarRecRejectsFloatsAndObjects;
  end;

implementation

{ ---- constraint kinds ---- }

procedure TTestConstraints.Accepts(const ASpec, AValue: string);
var
  C: TRouteConstraint;
begin
  C := TRouteConstraint.Create(ASpec);
  try
    Check(C.Accepts(AValue), ASpec + ' should accept "' + AValue + '"');
  finally
    C.Free;
  end;
end;

procedure TTestConstraints.Rejects(const ASpec, AValue: string);
var
  C: TRouteConstraint;
begin
  C := TRouteConstraint.Create(ASpec);
  try
    CheckFalse(C.Accepts(AValue), ASpec + ' should reject "' + AValue + '"');
  finally
    C.Free;
  end;
end;

procedure TTestConstraints.InvalidSpec(const ASpec: string);
begin
  try
    TRouteConstraint.Create(ASpec).Free;
    Fail('expected ERouteError for "' + ASpec + '"');
  except
    on ERouteError do ;
  end;
end;

procedure TTestConstraints.IntAcceptsOptionallySignedDigits;
begin
  Accepts('int', '0');
  Accepts('int', '42');
  Accepts('int', '007');
  Accepts('int', '-7');
end;

procedure TTestConstraints.IntRejectsEverythingElse;
var
  I: Integer;
const
  Bad: array[0..9] of string = ('', 'abc', '4x', '1.5', '+1', '-', '--1', ' 1', '1 ', '1e3');
begin
  for I := 0 to High(Bad) do
    Rejects('int', Bad[I]);
end;

procedure TTestConstraints.IntHugeNumbersOnlyWithoutRange;
begin
  Accepts('int', '99999999999999999999');
  Rejects('int:1..', '99999999999999999999');
  Rejects('int:..5', '-99999999999999999999');
end;

procedure TTestConstraints.IntRanges;
begin
  Accepts('int:1..100', '1');
  Accepts('int:1..100', '100');
  Rejects('int:1..100', '0');
  Rejects('int:1..100', '101');
  Accepts('int:1..', '999999');
  Rejects('int:1..', '0');
  Accepts('int:..9', '-5');
  Rejects('int:..9', '10');
  Accepts('int:-5..5', '-5');
  Rejects('int:-5..5', '-6');
  Accepts('INT:1..3', '2');
end;

procedure TTestConstraints.AlphaAndAlnum;
begin
  Accepts('alpha', 'abcXYZ');
  Rejects('alpha', 'abc1');
  Rejects('alpha', 'a-b');
  Rejects('alpha', '');
  Accepts('alnum', 'abc123XYZ');
  Rejects('alnum', 'abc_1');
  Rejects('alnum', 'a b');
end;

procedure TTestConstraints.SlugRules;
begin
  Accepts('slug', 'my-first-post');
  Accepts('slug', 'post2');
  Accepts('slug', 'a');
  Rejects('slug', 'My-Post');
  Rejects('slug', '-lead');
  Rejects('slug', 'trail-');
  Rejects('slug', 'dou--ble');
  Rejects('slug', 'under_score');
  Rejects('slug', '-');
end;

procedure TTestConstraints.UuidFormat;
begin
  Accepts('uuid', '123e4567-e89b-12d3-a456-426614174000');
  Accepts('uuid', '123E4567-E89B-12D3-A456-426614174000');
  Rejects('uuid', '123e4567e89b12d3a456426614174000');
  Rejects('uuid', '123e4567-e89b-12d3-a456-42661417400');
  Rejects('uuid', '123e4567-e89b-12d3-a456-42661417400g');
  Rejects('uuid', '123e4567-e89b-12d3-a456_426614174000');
end;

procedure TTestConstraints.HexDigits;
begin
  Accepts('hex', 'deadBEEF09');
  Rejects('hex', 'xyz');
  Rejects('hex', '');
end;

procedure TTestConstraints.InListIsCaseSensitive;
begin
  Accepts('in:en,pt,es', 'pt');
  Rejects('in:en,pt,es', 'PT');
  Rejects('in:en,pt,es', 'fr');
  Rejects('in:en,pt,es', 'e');
  Accepts('in:only', 'only');
end;

procedure TTestConstraints.LenRanges;
begin
  Accepts('len:3..5', 'abc');
  Accepts('len:3..5', 'abcde');
  Rejects('len:3..5', 'ab');
  Rejects('len:3..5', 'abcdef');
  Accepts('len:2..', 'abcdefghijkl');
  Rejects('len:..2', 'abc');
end;

procedure TTestConstraints.NonAsciiNeverSatisfiesLetterKinds;
begin
  Rejects('alpha', 'caf'#$C3#$A9);
  Rejects('alnum', 'caf'#$C3#$A9);
  Rejects('slug', 'caf'#$C3#$A9);
  Rejects('hex', #$C3#$A9);
end;

procedure TTestConstraints.InvalidSpecsRaiseAtRegistration;
begin
  InvalidSpec('nope');
  InvalidSpec('');
  InvalidSpec('int:abc');
  InvalidSpec('int:5');
  InvalidSpec('int:5..1');
  InvalidSpec('int:..');
  InvalidSpec('len');
  InvalidSpec('len:-1..3');
  InvalidSpec('in');
  InvalidSpec('in:');
  InvalidSpec('in:a,,b');
  InvalidSpec('alpha:x');
  InvalidSpec('uuid:1');
end;

procedure TTestConstraints.SpecIsKept;
var
  C: TRouteConstraint;
begin
  C := TRouteConstraint.Create(' int:1..9 ');
  try
    CheckEquals('int:1..9', C.Spec);
  finally
    C.Free;
  end;
end;

{ ---- constrained routes ---- }

procedure TTestConstrainedRoutes.SetUp;
begin
  FRouter := TCastaliaRouter.Create;
  FLog := '';
end;

procedure TTestConstrainedRoutes.TearDown;
begin
  FRouter.Free;
end;

procedure TTestConstrainedRoutes.ById(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  FLog := FLog + 'id:' + Req.Route('id') + ';';
  Res.Json(200, '{}');
end;

procedure TTestConstrainedRoutes.ByName(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  FLog := FLog + 'name:' + Req.Route('name') + ';';
  Res.Json(200, '{}');
end;

procedure TTestConstrainedRoutes.Any(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  FLog := FLog + 'any;';
  Res.Json(200, '{}');
end;

function TTestConstrainedRoutes.Run(const AMethod, APath: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
begin
  Result := TCastaliaResponse.Create;
  Req := TCastaliaRequest.Create(AMethod, APath);
  try
    FRouter.Dispatch(Req, Result);
  finally
    Req.Free;
  end;
end;

procedure TTestConstrainedRoutes.InlineConstraintFiltersMatches;
var
  R: TRoute;
  P: TStringList;
begin
  R := TRoute.Create('GET', '/users/:id(int)', ById);
  P := TStringList.Create;
  try
    Check(R.Match('/users/42', P));
    CheckEquals('42', P.Values['id']);
    P.Clear;
    CheckFalse(R.Match('/users/abc', P));
    CheckFalse(R.Match('/users/4x', P));
    CheckFalse(R.Match('/users', P));
  finally
    P.Free;
    R.Free;
  end;
end;

procedure TTestConstrainedRoutes.FailingConstraintFallsThroughToNextRoute;
var
  Res: TCastaliaResponse;
begin
  FRouter.Get('/users/:id(int)', ById);
  FRouter.Get('/users/:name(alpha)', ByName);
  Res := Run('GET', '/users/42');
  Res.Free;
  Res := Run('GET', '/users/ada');
  Res.Free;
  CheckEquals('id:42;name:ada;', FLog, 'the same URL shape dispatches by value type');
end;

procedure TTestConstrainedRoutes.FailingConstraintIs404NotAnError;
var
  Res: TCastaliaResponse;
begin
  FRouter.Get('/users/:id(int:1..)', ById);
  Res := Run('GET', '/users/abc');
  try
    CheckEquals(404, Res.Status);
  finally
    Res.Free;
  end;
  Res := Run('GET', '/users/0');
  try
    CheckEquals(404, Res.Status, 'below the range');
    CheckEquals('', FLog, 'the handler never ran');
  finally
    Res.Free;
  end;
end;

procedure TTestConstrainedRoutes.WrongMethodOnConstrainedPathIs404Not405;
var
  Res: TCastaliaResponse;
begin
  FRouter.Get('/users/:id(int)', ById);
  Res := Run('POST', '/users/abc');
  try
    CheckEquals(404, Res.Status, 'path does not match at all');
  finally
    Res.Free;
  end;
  Res := Run('POST', '/users/7');
  try
    CheckEquals(405, Res.Status, 'path matches, method does not');
  finally
    Res.Free;
  end;
end;

procedure TTestConstrainedRoutes.WhereAddsConstraintFluently;
var
  Res: TCastaliaResponse;
begin
  FRouter.Get('/pages/:n', ById).Where('n', 'int:1..10');
  Res := Run('GET', '/pages/5');
  Res.Free;
  Res := Run('GET', '/pages/11');
  try
    CheckEquals(404, Res.Status);
  finally
    Res.Free;
  end;
  CheckEquals('id:;', FLog, 'matched once (handler reads "id", this route has "n")');
end;

procedure TTestConstrainedRoutes.WhereRejectsUnknownParameterAndWildcard;
var
  R: TRoute;
begin
  R := FRouter.Get('/files/:name/*rest', Any);
  try
    R.Where('nope', 'int');
    Fail('expected ERouteError for unknown parameter');
  except
    on ERouteError do ;
  end;
  try
    R.Where('rest', 'int');
    Fail('a wildcard cannot be constrained');
  except
    on ERouteError do ;
  end;
  try
    R.Where('name', 'bogus');
    Fail('invalid constraint');
  except
    on ERouteError do ;
  end;
end;

procedure TTestConstrainedRoutes.BadInlineSyntaxRaises;
var
  I: Integer;
const
  Bad: array[0..4] of string = ('/a/:id(int', '/a/:(int)', '/a/*rest(int)', '/a/:id(nope)', '/a/:id(int:5..1)');
begin
  for I := 0 to High(Bad) do
    try
      FRouter.Get(Bad[I], Any);
      Fail('expected ERouteError for ' + Bad[I]);
    except
      on ERouteError do ;
    end;
end;

procedure TTestConstrainedRoutes.PatternKeepsConstraintText;
var
  R: TRoute;
begin
  R := FRouter.Get('/users/:id(int:1..)', ById);
  CheckEquals('/users/:id(int:1..)', R.Pattern);
end;

procedure TTestConstrainedRoutes.ConstraintReportedPerParameter;
var
  R: TRoute;
begin
  R := FRouter.Get('/a/:x(int)/b/:y', Any);
  CheckEquals('int', R.Constraint('x'));
  CheckEquals('', R.Constraint('y'));
  CheckEquals('', R.Constraint('nope'));
end;

procedure TTestConstrainedRoutes.ParameterNamesDoNotIncludeConstraint;
var
  Res: TCastaliaResponse;
begin
  FRouter.Get('/u/:id(int)', ById);
  Res := Run('GET', '/u/9');
  Res.Free;
  CheckEquals('id:9;', FLog, 'route param is "id", not "id(int)"');
end;

procedure TTestConstrainedRoutes.GroupPrefixMayContainConstrainedParams;
var
  Res: TCastaliaResponse;
begin
  FRouter.Group('/orgs/:id(int)');
  try
    FRouter.Get('/members', ById);
  finally
    FRouter.EndGroup;
  end;
  Res := Run('GET', '/orgs/3/members');
  Res.Free;
  Res := Run('GET', '/orgs/x/members');
  try
    CheckEquals(404, Res.Status);
  finally
    Res.Free;
  end;
  CheckEquals('id:3;', FLog);
end;

{ ---- named routes ---- }

procedure TLinkController.Index;
begin
  Response.Json(200, '{"url":"' + UrlFor('links.index', []) + '"}');
end;

procedure TLinkController.Show;
begin
  Response.Json(200, '{"url":"' + UrlFor('links.show', ['id', 7]) + '"}');
end;

procedure TLinkController.Store;
begin
  Created(UrlFor('links.show', ['id', 99]), '{}');
end;

procedure TLinkController.Update;
begin
  Response.Json(200, '{"name":"' + Request.RouteName + '"}');
end;

procedure TLinkController.Delete;
begin
  Response.NoContent;
end;

procedure TLinkController.Where;
begin
end;

procedure TTestNamedRoutes.SetUp;
begin
  FApp := TCastaliaApp.Create(0);
  FSeenName := '';
  FSeenUrl := '';
end;

procedure TTestNamedRoutes.TearDown;
begin
  FApp.Free;
end;

procedure TTestNamedRoutes.Handler(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  FSeenName := Req.RouteName;
  Res.Json(200, '{}');
end;

procedure TTestNamedRoutes.LinkHandler(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  FSeenUrl := Req.UrlFor('users.show', ['id', 5]);
  Res.Json(200, '{}');
end;

function TTestNamedRoutes.Call(const AMethod, APath: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create(AMethod, APath);
  try
    Result := TCastaliaResponse.Create;
    FApp.Handle(Req, Result);
  finally
    Req.Free;
  end;
end;

procedure TTestNamedRoutes.ExpectRouteError(const AName: string; const AParams: array of const);
begin
  try
    FApp.Router.UrlFor(AName, AParams);
    Fail('expected ERouteError');
  except
    on ERouteError do ;
  end;
end;

procedure TTestNamedRoutes.NamedRouteBuildsItsUrl;
begin
  FApp.Router.Get('/users/:id', Handler).Named('users.show');
  CheckEquals('/users/42', FApp.Router.UrlFor('users.show', ['id', 42]));
  CheckEquals('/users/ada', FApp.Router.UrlFor('users.show', ['id', 'ada']));
end;

procedure TTestNamedRoutes.GroupPrefixIsPartOfTheUrl;
begin
  FApp.Router.Group('/api');
  try
    FApp.Router.Group('/v1');
    try
      FApp.Router.Get('/users/:id', Handler).Named('v1.users.show');
    finally
      FApp.Router.EndGroup;
    end;
  finally
    FApp.Router.EndGroup;
  end;
  CheckEquals('/api/v1/users/3', FApp.Router.UrlFor('v1.users.show', ['id', 3]));
end;

procedure TTestNamedRoutes.ValuesArePercentEncoded;
begin
  FApp.Router.Get('/tags/:t', Handler).Named('t');
  CheckEquals('/tags/a%20b%2Fc', FApp.Router.UrlFor('t', ['t', 'a b/c']));
  CheckEquals('/tags/%3Fx%3D1%26y', FApp.Router.UrlFor('t', ['t', '?x=1&y']));
  CheckEquals('/tags/ok-._~9', FApp.Router.UrlFor('t', ['t', 'ok-._~9']), 'unreserved untouched');
end;

procedure TTestNamedRoutes.Utf8ValuesAreEncodedAsBytes;
begin
  FApp.Router.Get('/tags/:t', Handler).Named('t');
  CheckEquals('/tags/caf%C3%A9', FApp.Router.UrlFor('t', ['t', 'caf'#$C3#$A9]));
end;

procedure TTestNamedRoutes.ExtraPairsBecomeQueryString;
begin
  FApp.Router.Get('/users/:id', Handler).Named('u');
  FApp.Router.Get('/users', Handler).Named('users');
  CheckEquals('/users/5?tab=posts', FApp.Router.UrlFor('u', ['id', 5, 'tab', 'posts']));
  CheckEquals('/users?page=2&sort=name', FApp.Router.UrlFor('users', ['page', 2, 'sort', 'name']));
  CheckEquals('/users', FApp.Router.UrlFor('users', []));
end;

procedure TTestNamedRoutes.QueryValuesAreEncodedToo;
begin
  FApp.Router.Get('/search', Handler).Named('search');
  CheckEquals('/search?q=a%20b%26c&n=caf%C3%A9',
    FApp.Router.UrlFor('search', ['q', 'a b&c', 'n', 'caf'#$C3#$A9]));
  CheckEquals('/search?empty=', FApp.Router.UrlFor('search', ['empty', '']),
    'an empty query value is kept');
end;

procedure TTestNamedRoutes.WildcardKeepsSlashesAndEncodesPieces;
begin
  FApp.Router.Get('/files/*path', Handler).Named('files');
  CheckEquals('/files/a/b%20c.txt', FApp.Router.UrlFor('files', ['path', 'a/b c.txt']));
end;

procedure TTestNamedRoutes.WildcardMayBeOmitted;
begin
  FApp.Router.Get('/files/*path', Handler).Named('files');
  CheckEquals('/files', FApp.Router.UrlFor('files', []));
  CheckEquals('/files', FApp.Router.UrlFor('files', ['path', '']));
end;

procedure TTestNamedRoutes.RootRouteIsSlash;
begin
  FApp.Router.Get('/', Handler).Named('home');
  CheckEquals('/', FApp.Router.UrlFor('home', []));
end;

procedure TTestNamedRoutes.IntegerInt64BooleanAndCharValues;
var
  Big: Int64;
begin
  Big := 9223372036854775807;
  FApp.Router.Get('/x/:a/:b/:c/:d', Handler).Named('x');
  CheckEquals('/x/-5/9223372036854775807/true/Z',
    FApp.Router.UrlFor('x', ['a', -5, 'b', Big, 'c', True, 'd', 'Z']));
end;

procedure TTestNamedRoutes.MissingParameterRaises;
begin
  FApp.Router.Get('/users/:id/posts/:pid', Handler).Named('p');
  ExpectRouteError('p', ['id', 1]);
  ExpectRouteError('p', []);
end;

procedure TTestNamedRoutes.ConstraintViolationRaises;
begin
  FApp.Router.Get('/users/:id(int:1..)', Handler).Named('u');
  CheckEquals('/users/3', FApp.Router.UrlFor('u', ['id', 3]));
  ExpectRouteError('u', ['id', 'abc']);
  ExpectRouteError('u', ['id', 0]);
end;

procedure TTestNamedRoutes.EmptyValueRaises;
begin
  FApp.Router.Get('/users/:id', Handler).Named('u');
  ExpectRouteError('u', ['id', '']);
end;

procedure TTestNamedRoutes.OddArgumentCountRaises;
begin
  FApp.Router.Get('/users/:id', Handler).Named('u');
  ExpectRouteError('u', ['id']);
  ExpectRouteError('u', ['id', 1, 'extra']);
end;

procedure TTestNamedRoutes.UnsupportedValueTypeRaises;
begin
  FApp.Router.Get('/users/:id', Handler).Named('u');
  ExpectRouteError('u', ['id', 1.5]);
  ExpectRouteError('u', ['id', TObject(nil)]);
end;

procedure TTestNamedRoutes.UnknownNameRaises;
begin
  ExpectRouteError('nope', []);
end;

procedure TTestNamedRoutes.DuplicateNameRaises;
begin
  FApp.Router.Get('/a', Handler).Named('same');
  try
    FApp.Router.Get('/b', Handler).Named('same');
    Fail('expected ERouteError');
  except
    on ERouteError do ;
  end;
end;

procedure TTestNamedRoutes.RenamingRaises;
var
  R: TRoute;
begin
  R := FApp.Router.Get('/a', Handler).Named('first');
  try
    R.Named('second');
    Fail('expected ERouteError');
  except
    on ERouteError do ;
  end;
  CheckEquals('first', R.Name);
end;

procedure TTestNamedRoutes.EmptyNameRaises;
begin
  try
    FApp.Router.Get('/a', Handler).Named('');
    Fail('expected ERouteError');
  except
    on ERouteError do ;
  end;
end;

procedure TTestNamedRoutes.NamesAreCaseSensitive;
begin
  FApp.Router.Get('/a', Handler).Named('Users.Show');
  FApp.Router.Get('/b', Handler).Named('users.show');
  CheckEquals('/a', FApp.Router.UrlFor('Users.Show', []));
  CheckEquals('/b', FApp.Router.UrlFor('users.show', []));
end;

procedure TTestNamedRoutes.HasRouteAndRouteNamed;
begin
  FApp.Router.Get('/a', Handler).Named('a');
  Check(FApp.Router.HasRoute('a'));
  CheckFalse(FApp.Router.HasRoute('b'));
  CheckEquals('/a', FApp.Router.RouteNamed('a').Pattern);
  try
    FApp.Router.RouteNamed('b');
    Fail('expected ERouteError');
  except
    on ERouteError do ;
  end;
end;

procedure TTestNamedRoutes.GeneratedUrlMatchesTheRoute;
var
  Url: string;
  R: TCastaliaResponse;
begin
  FApp.Router.Get('/users/:id(int)/files/*path', Handler).Named('uf');
  Url := FApp.Router.UrlFor('uf', ['id', 12, 'path', 'docs/my file.txt']);
  CheckEquals('/users/12/files/docs/my%20file.txt', Url);
  { the server hands the router the DECODED path }
  R := Call('GET', '/users/12/files/docs/my file.txt');
  try
    CheckEquals(200, R.Status);
    CheckEquals('uf', FSeenName);
  finally
    R.Free;
  end;
end;

procedure TTestNamedRoutes.RequestKnowsMatchedRouteName;
var
  R: TCastaliaResponse;
begin
  FApp.Router.Get('/a', Handler).Named('the.a');
  R := Call('GET', '/a');
  R.Free;
  CheckEquals('the.a', FSeenName);
end;

procedure TTestNamedRoutes.UnnamedRouteHasEmptyName;
var
  R: TCastaliaResponse;
begin
  FSeenName := 'unset';
  FApp.Router.Get('/a', Handler);
  R := Call('GET', '/a');
  R.Free;
  CheckEquals('', FSeenName);
end;

procedure TTestNamedRoutes.HandlerCanGenerateLinks;
var
  R: TCastaliaResponse;
begin
  FApp.Router.Get('/users/:id', Handler).Named('users.show');
  FApp.Router.Get('/links', LinkHandler);
  R := Call('GET', '/links');
  R.Free;
  CheckEquals('/users/5', FSeenUrl);
end;

procedure TTestNamedRoutes.ControllerCanGenerateLinks;
var
  R: TCastaliaResponse;
begin
  FApp.Router.Resource('/links', TLinkController, 'links');
  R := Call('GET', '/links');
  try
    CheckEquals('{"url":"/links"}', R.Body);
  finally
    R.Free;
  end;
  R := Call('GET', '/links/1');
  try
    CheckEquals('{"url":"/links/7"}', R.Body);
  finally
    R.Free;
  end;
  R := Call('POST', '/links');
  try
    CheckEquals(201, R.Status);
    CheckEquals('/links/99', R.Header('Location'));
  finally
    R.Free;
  end;
end;

procedure TTestNamedRoutes.RequestWithoutRouterCannotGenerate;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('GET', '/');
  try
    try
      Req.UrlFor('x', []);
      Fail('expected an exception');
    except
      on E: Exception do
        Check(Pos('router', E.Message) > 0, E.Message);
    end;
  finally
    Req.Free;
  end;
end;

procedure TTestNamedRoutes.ResourceNamesRoutesWithPrefix;
var
  R: TCastaliaResponse;
begin
  FApp.Router.Resource('/api/links', TLinkController, 'links');
  CheckEquals('/api/links', FApp.Router.UrlFor('links.index', []));
  CheckEquals('/api/links', FApp.Router.UrlFor('links.store', []));
  CheckEquals('/api/links/3', FApp.Router.UrlFor('links.show', ['id', 3]));
  CheckEquals('/api/links/3', FApp.Router.UrlFor('links.update', ['id', 3]));
  CheckEquals('/api/links/3', FApp.Router.UrlFor('links.delete', ['id', 3]));
  CheckEquals('PUT', FApp.Router.RouteNamed('links.update').Method, 'update is the PUT route');
  R := Call('PATCH', '/api/links/3');
  try
    CheckEquals(200, R.Status);
    CheckEquals('{"name":""}', R.Body, 'the PATCH route shares the URL but has no name');
  finally
    R.Free;
  end;
  R := Call('PUT', '/api/links/3');
  try
    CheckEquals('{"name":"links.update"}', R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestNamedRoutes.ResourceWithoutPrefixIsUnnamed;
begin
  FApp.Router.Resource('/api/links', TLinkController);
  CheckFalse(FApp.Router.HasRoute('links.index'));
  CheckFalse(FApp.Router.HasRoute('.index'));
end;

procedure TTestNamedRoutes.ResourceIdConstraintApplies;
var
  R: TCastaliaResponse;
begin
  FApp.Router.Resource('/api/links', TLinkController, 'links', 'int:1..');
  R := Call('GET', '/api/links/abc');
  try
    CheckEquals(404, R.Status, 'abc is not an id');
  finally
    R.Free;
  end;
  R := Call('GET', '/api/links/0');
  try
    CheckEquals(404, R.Status, 'below the range');
  finally
    R.Free;
  end;
  R := Call('GET', '/api/links/8');
  try
    CheckEquals(200, R.Status);
  finally
    R.Free;
  end;
  CheckEquals('int:1..', FApp.Router.RouteNamed('links.show').Constraint('id'));
  try
    FApp.Router.UrlFor('links.show', ['id', 0]);
    Fail('the constraint also guards URL generation');
  except
    on ERouteError do ;
  end;
end;

procedure TTestNamedRoutes.ResourceNamesClashRaise;
begin
  FApp.Router.Resource('/a', TLinkController, 'dup');
  try
    FApp.Router.Resource('/b', TLinkController, 'dup');
    Fail('expected ERouteError');
  except
    on ERouteError do ;
  end;
end;

{ ---- URL helpers ---- }

function Conv(const A: array of const): string;
begin
  Result := '';
  if not VarRecToCStr(A[0], Result) then Result := '<unsupported>';
end;

procedure TTestUrlHelpers.UrlEncodeLeavesUnreservedAlone;
begin
  CheckEquals('AZaz09-._~', UrlEncode('AZaz09-._~'));
end;

procedure TTestUrlHelpers.UrlEncodeEscapesReservedAndSpace;
begin
  CheckEquals('a%20b', UrlEncode('a b'));
  CheckEquals('%2F%3F%23%5B%5D%40%21%24%26%27%28%29%2A%2B%2C%3B%3D', UrlEncode('/?#[]@!$&''()*+,;='));
  CheckEquals('100%25', UrlEncode('100%'));
  CheckEquals('%22q%22', UrlEncode('"q"'));
  CheckEquals('%0A', UrlEncode(#10));
end;

procedure TTestUrlHelpers.UrlEncodeUsesUtf8Bytes;
begin
  CheckEquals('caf%C3%A9', UrlEncode('caf'#$C3#$A9));
  CheckEquals('%E2%82%AC', UrlEncode(#$E2#$82#$AC));
  CheckEquals('%F0%9F%98%80', UrlEncode(#$F0#$9F#$98#$80));
end;

procedure TTestUrlHelpers.UrlEncodeEmpty;
begin
  CheckEquals('', UrlEncode(''));
end;

procedure TTestUrlHelpers.VarRecConversions;
var
  S: ShortString;
  Big: Int64;
  Step: string;
begin
  S := 'short';
  Big := -9000000000;
  try
    Step := 'int'; CheckEquals('42', Conv([42]));
    Step := 'i64'; CheckEquals('-9000000000', Conv([Big]));
    Step := 'true'; CheckEquals('true', Conv([True]));
    Step := 'false'; CheckEquals('false', Conv([False]));
    Step := 'char'; CheckEquals('Q', Conv(['Q']));
    Step := 'lit'; CheckEquals('hello', Conv(['hello']));
    Step := 'short'; CheckEquals('short', Conv([S]));
    Step := 'pchar'; CheckEquals('xy', Conv([PChar('xy')]));
  except
    on E: Exception do Fail('step ' + Step + ': ' + E.Message);
  end;
end;

procedure TTestUrlHelpers.VarRecRejectsFloatsAndObjects;
begin
  CheckEquals('<unsupported>', Conv([1.5]));
  CheckEquals('<unsupported>', Conv([TObject(nil)]));
  CheckEquals('<unsupported>', Conv([Pointer(nil)]));
end;

initialization
  RegisterTest(TTestConstraints.Suite);
  RegisterTest(TTestConstrainedRoutes.Suite);
  RegisterTest(TTestNamedRoutes.Suite);
  RegisterTest(TTestUrlHelpers.Suite);

end.
