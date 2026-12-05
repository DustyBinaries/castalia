unit TestUsersApi;

{ Tests the example app's controller and API-key guard through the real router,
  with the same exception mapping TCastaliaApp.HandleCommand applies. }

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, TestFramework, CastaliaHttp, CastaliaRouter,
  UserController, ApiKeyGuard;

type
  TUsersApiCase = class(TTestCase)
  protected
    FRouter: TCastaliaRouter;
    FUsers: TUserController;
    FGuard: TApiKeyGuard;
    procedure SetUp; override;
    procedure TearDown; override;
    { Runs one request; caller frees the result. }
    function Call(const AMethod, APath: string; const ABody: string = '';
      const AHeaders: string = 'X-API-Key=secret';
      const AQuery: string = ''): TCastaliaResponse;
    { Same, but returns only the status and leaves the body in ABody. }
    function Status(const AMethod, APath: string; const ABody: string = '';
      const AHeaders: string = 'X-API-Key=secret'): Integer;
    function BodyOf(const AMethod, APath: string; const ABody: string = ''): string;
    procedure CheckContains(const ASub, AText: string);
  end;

  TTestUserController = class(TUsersApiCase)
  published
    procedure ListHasSeedUser;
    procedure ListFiltersByName;
    procedure ListPaginates;
    procedure ListClampsLimit;
    procedure ShowReturnsUser;
    procedure ShowUnknownIs404;
    procedure ShowInvalidIdIs400;
    procedure StoreCreates;
    procedure StoreDuplicateEmailIs409;
    procedure StoreDuplicateEmailIsCaseInsensitive;
    procedure StoreValidationReturns422WithFields;
    procedure StoreBadJsonIs400;
    procedure StoreNestedJsonIs400;
    procedure StoreKeepsUtf8Roundtrip;
    procedure StoreAssignsIncreasingIds;
    procedure UpdateChangesUser;
    procedure UpdateKeepingOwnEmailIsAllowed;
    procedure UpdateToOthersEmailIs409;
    procedure UpdateUnknownIs404;
    procedure DeleteRemoves;
    procedure DeleteUnknownIs404;
  end;

  TTestApiKeyGuard = class(TUsersApiCase)
  published
    procedure ReadsArePublic;
    procedure OptionsIsPublic;
    procedure WriteWithoutKeyIs401;
    procedure WriteWithWrongKeyIs401;
    procedure WriteWithKeyPasses;
    procedure RejectedWriteDoesNotRunHandler;
  end;

implementation

const
  JSON_ANA = '{"name":"Ana","email":"ana@example.com"}';
  BS = '\';  { backslash, spelled out to keep \u escapes out of the source }

{ TUsersApiCase }

procedure TUsersApiCase.SetUp;
begin
  FRouter := TCastaliaRouter.Create;
  FUsers := TUserController.Create;
  FGuard := TApiKeyGuard.Create('secret');
  FRouter.Use(FGuard.Handle);
  FUsers.RegisterRoutes(FRouter);
end;

procedure TUsersApiCase.TearDown;
begin
  FGuard.Free;
  FUsers.Free;
  FRouter.Free;
end;

function TUsersApiCase.Call(const AMethod, APath, ABody, AHeaders,
  AQuery: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
begin
  Result := TCastaliaResponse.Create;
  Req := TCastaliaRequest.Create(AMethod, APath, ABody, AHeaders, AQuery);
  try
    try
      FRouter.Dispatch(Req, Result);
    except
      on E: EHttpError do
        Result.Error(E.Status, E.Message);
    end;
  finally
    Req.Free;
  end;
end;

function TUsersApiCase.Status(const AMethod, APath, ABody,
  AHeaders: string): Integer;
var
  R: TCastaliaResponse;
begin
  R := Call(AMethod, APath, ABody, AHeaders);
  try
    Result := R.Status;
  finally
    R.Free;
  end;
end;

function TUsersApiCase.BodyOf(const AMethod, APath, ABody: string): string;
var
  R: TCastaliaResponse;
begin
  R := Call(AMethod, APath, ABody);
  try
    Result := R.Body;
  finally
    R.Free;
  end;
end;

procedure TUsersApiCase.CheckContains(const ASub, AText: string);
begin
  Check(Pos(ASub, AText) > 0, 'expected <' + ASub + '> in <' + AText + '>');
end;

{ TTestUserController }

procedure TTestUserController.ListHasSeedUser;
begin
  CheckEquals(
    '{"data":[{"id":1,"name":"Ada Lovelace","email":"ada@example.com"}],' +
    '"meta":{"total":1,"limit":20,"offset":0}}',
    BodyOf('GET', '/api/users'));
end;

procedure TTestUserController.ListFiltersByName;
var
  R: TCastaliaResponse;
begin
  Status('POST', '/api/users', JSON_ANA);
  R := Call('GET', '/api/users', '', '', 'q=ANA');
  try
    CheckContains('"name":"Ana"', R.Body);
    CheckEquals(0, Pos('Ada', R.Body), 'seed user must be filtered out');
    CheckContains('"total":1', R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestUserController.ListPaginates;
var
  R: TCastaliaResponse;
begin
  Status('POST', '/api/users', JSON_ANA);
  R := Call('GET', '/api/users', '', '', 'limit=1|offset=1');
  try
    CheckContains('"name":"Ana"', R.Body);
    CheckEquals(0, Pos('Ada', R.Body));
    CheckContains('"total":2,"limit":1,"offset":1', R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestUserController.ListClampsLimit;
var
  R: TCastaliaResponse;
begin
  R := Call('GET', '/api/users', '', '', 'limit=100000');
  try
    CheckContains('"limit":100', R.Body);
  finally
    R.Free;
  end;
  R := Call('GET', '/api/users', '', '', 'limit=0|offset=-5');
  try
    CheckContains('"limit":1,"offset":0', R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestUserController.ShowReturnsUser;
begin
  CheckEquals('{"data":{"id":1,"name":"Ada Lovelace","email":"ada@example.com"}}',
    BodyOf('GET', '/api/users/1'));
end;

procedure TTestUserController.ShowUnknownIs404;
begin
  CheckEquals(404, Status('GET', '/api/users/999'));
end;

procedure TTestUserController.ShowInvalidIdIs400;
begin
  CheckEquals(400, Status('GET', '/api/users/abc'));
  CheckEquals(400, Status('GET', '/api/users/0'));
  CheckEquals(400, Status('GET', '/api/users/-3'));
end;

procedure TTestUserController.StoreCreates;
var
  R: TCastaliaResponse;
begin
  R := Call('POST', '/api/users', JSON_ANA);
  try
    CheckEquals(201, R.Status);
    CheckEquals('{"data":{"id":2,"name":"Ana","email":"ana@example.com"}}', R.Body);
  finally
    R.Free;
  end;
  CheckEquals(200, Status('GET', '/api/users/2'));
end;

procedure TTestUserController.StoreDuplicateEmailIs409;
begin
  CheckEquals(409, Status('POST', '/api/users',
    '{"name":"Dup","email":"ada@example.com"}'));
end;

procedure TTestUserController.StoreDuplicateEmailIsCaseInsensitive;
begin
  CheckEquals(409, Status('POST', '/api/users',
    '{"name":"Dup","email":"ADA@Example.com"}'));
end;

procedure TTestUserController.StoreValidationReturns422WithFields;
var
  R: TCastaliaResponse;
begin
  R := Call('POST', '/api/users', '{"name":"  ","email":"nope"}');
  try
    CheckEquals(422, R.Status);
    CheckContains('"name":"is required"', R.Body);
    CheckContains('"email":"must be a valid address"', R.Body);
  finally
    R.Free;
  end;
  { only the bad field is reported }
  R := Call('POST', '/api/users', '{"name":"Q","email":"nope"}');
  try
    CheckEquals(0, Pos('"name"', R.Body));
    CheckContains('"email"', R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestUserController.StoreBadJsonIs400;
begin
  CheckEquals(400, Status('POST', '/api/users', '{bad'));
  CheckEquals(400, Status('POST', '/api/users', ''));
end;

procedure TTestUserController.StoreNestedJsonIs400;
begin
  CheckEquals(400, Status('POST', '/api/users',
    '{"name":{"a":1},"email":"x@y.z"}'));
end;

procedure TTestUserController.StoreKeepsUtf8Roundtrip;
var
  R: TCastaliaResponse;
begin
  { request body is UTF-8 bytes for "Jose" with e-acute }
  R := Call('POST', '/api/users',
    '{"name":"Jos' + #$C3#$A9 + '","email":"jose@example.com"}');
  try
    CheckEquals(201, R.Status);
    CheckContains('"name":"Jos' + BS + 'u00e9"', R.Body);
  finally
    R.Free;
  end;
  { and the same via a unicode escape in the request }
  R := Call('POST', '/api/users',
    '{"name":"Jos' + BS + 'u00e9 2","email":"jose2@example.com"}');
  try
    CheckEquals(201, R.Status);
    CheckContains('"name":"Jos' + BS + 'u00e9 2"', R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestUserController.StoreAssignsIncreasingIds;
begin
  CheckContains('"id":2', BodyOf('POST', '/api/users', JSON_ANA));
  CheckContains('"id":3', BodyOf('POST', '/api/users',
    '{"name":"B","email":"b@example.com"}'));
  { ids are not reused after delete }
  Status('DELETE', '/api/users/3');
  CheckContains('"id":4', BodyOf('POST', '/api/users',
    '{"name":"C","email":"c@example.com"}'));
end;

procedure TTestUserController.UpdateChangesUser;
begin
  CheckEquals(
    '{"data":{"id":1,"name":"Ada L","email":"ada2@example.com"}}',
    BodyOf('PUT', '/api/users/1', '{"name":"Ada L","email":"ada2@example.com"}'));
  CheckContains('"name":"Ada L"', BodyOf('GET', '/api/users/1'));
end;

procedure TTestUserController.UpdateKeepingOwnEmailIsAllowed;
begin
  CheckEquals(200, Status('PUT', '/api/users/1',
    '{"name":"Renamed","email":"ada@example.com"}'));
end;

procedure TTestUserController.UpdateToOthersEmailIs409;
begin
  Status('POST', '/api/users', JSON_ANA);
  CheckEquals(409, Status('PUT', '/api/users/2',
    '{"name":"Ana","email":"ada@example.com"}'));
end;

procedure TTestUserController.UpdateUnknownIs404;
begin
  CheckEquals(404, Status('PUT', '/api/users/999', JSON_ANA));
end;

procedure TTestUserController.DeleteRemoves;
begin
  CheckEquals(204, Status('DELETE', '/api/users/1'));
  CheckEquals(404, Status('GET', '/api/users/1'));
  CheckContains('"total":0', BodyOf('GET', '/api/users'));
end;

procedure TTestUserController.DeleteUnknownIs404;
begin
  CheckEquals(404, Status('DELETE', '/api/users/999'));
end;

{ TTestApiKeyGuard }

procedure TTestApiKeyGuard.ReadsArePublic;
begin
  CheckEquals(200, Status('GET', '/api/users', '', ''));
  CheckEquals(200, Status('GET', '/api/users/1', '', 'X-API-Key=wrong'));
end;

procedure TTestApiKeyGuard.OptionsIsPublic;
begin
  { guard lets it through; no OPTIONS route exists here, so the router says 405 }
  Check(Status('OPTIONS', '/api/users', '', '') <> 401);
end;

procedure TTestApiKeyGuard.WriteWithoutKeyIs401;
begin
  CheckEquals(401, Status('POST', '/api/users', JSON_ANA, ''));
  CheckEquals(401, Status('PUT', '/api/users/1', JSON_ANA, ''));
  CheckEquals(401, Status('DELETE', '/api/users/1', '', ''));
end;

procedure TTestApiKeyGuard.WriteWithWrongKeyIs401;
begin
  CheckEquals(401, Status('POST', '/api/users', JSON_ANA, 'X-API-Key=nope'));
end;

procedure TTestApiKeyGuard.WriteWithKeyPasses;
begin
  CheckEquals(201, Status('POST', '/api/users', JSON_ANA, 'X-API-Key=secret'));
end;

procedure TTestApiKeyGuard.RejectedWriteDoesNotRunHandler;
begin
  Status('DELETE', '/api/users/1', '', '');
  CheckEquals(200, Status('GET', '/api/users/1'), 'user must still exist');
end;

initialization
  RegisterTest(TTestUserController.Suite);
  RegisterTest(TTestApiKeyGuard.Suite);

end.
