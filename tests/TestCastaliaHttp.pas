unit TestCastaliaHttp;

{$I ..\src\Castalia.inc}

interface

uses
  SysUtils, TestFramework, CastaliaHttp;

type
  TTestCastaliaResponse = class(TTestCase)
  private
    FRes: TCastaliaResponse;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure JsonSetsStatusBodyAndContentType;
    procedure ErrorWrapsMessage;
    procedure ErrorEscapesMessage;
    procedure NoContentClearsBody;
  end;

  TTestCastaliaRequest = class(TTestCase)
  published
    procedure MethodIsUppercasedAndPathKept;
    procedure BodyHeaderAndQuery;
    procedure MissingValuesAndQueryDefault;
  end;

  TTestEHttpError = class(TTestCase)
  published
    procedure CarriesStatusAndMessage;
  end;

implementation

procedure TTestCastaliaResponse.SetUp;
begin
  FRes := TCastaliaResponse.Create;
end;

procedure TTestCastaliaResponse.TearDown;
begin
  FRes.Free;
end;

procedure TTestCastaliaResponse.JsonSetsStatusBodyAndContentType;
begin
  FRes.Json(201, '{"a":1}');
  CheckEquals(201, FRes.Status);
  CheckEquals('{"a":1}', FRes.Body);
  CheckEquals('application/json; charset=utf-8', FRes.ContentType);
end;

procedure TTestCastaliaResponse.ErrorWrapsMessage;
begin
  FRes.Error(404, 'Not here');
  CheckEquals(404, FRes.Status);
  CheckEquals('{"error":"Not here"}', FRes.Body);
end;

procedure TTestCastaliaResponse.ErrorEscapesMessage;
begin
  FRes.Error(400, 'say "hi"');
  CheckEquals('{"error":"say \"hi\""}', FRes.Body);
end;

procedure TTestCastaliaResponse.NoContentClearsBody;
begin
  FRes.Json(200, 'x');
  FRes.NoContent;
  CheckEquals(204, FRes.Status);
  CheckEquals('', FRes.Body);
end;

procedure TTestCastaliaRequest.MethodIsUppercasedAndPathKept;
var
  R: TCastaliaRequest;
begin
  R := TCastaliaRequest.Create('post', '/x/y');
  try
    CheckEquals('POST', R.Method);
    CheckEquals('/x/y', R.Path);
  finally
    R.Free;
  end;
end;

procedure TTestCastaliaRequest.BodyHeaderAndQuery;
var
  R: TCastaliaRequest;
begin
  R := TCastaliaRequest.Create('PUT', '/x', '{"a":1}', 'X-API-Key=k|Accept=*/*', 'page=2|q=hi');
  try
    CheckEquals('{"a":1}', R.Body);
    CheckEquals('k', R.Header('X-API-Key'));
    CheckEquals('2', R.Query('page'));
    CheckEquals('hi', R.Query('q'));
  finally
    R.Free;
  end;
end;

procedure TTestCastaliaRequest.MissingValuesAndQueryDefault;
var
  R: TCastaliaRequest;
begin
  R := TCastaliaRequest.Create('GET', '/x');
  try
    CheckEquals('', R.Body);
    CheckEquals('', R.Header('X-API-Key'));
    CheckEquals('20', R.Query('limit', '20'));
    CheckEquals('', R.Route('id'));
  finally
    R.Free;
  end;
end;

procedure TTestEHttpError.CarriesStatusAndMessage;
var
  E: EHttpError;
begin
  E := EHttpError.Create(418, 'teapot');
  try
    CheckEquals(418, E.Status);
    CheckEquals('teapot', E.Message);
  finally
    E.Free;
  end;
end;

initialization
  RegisterTest(TTestCastaliaResponse.Suite);
  RegisterTest(TTestCastaliaRequest.Suite);
  RegisterTest(TTestEHttpError.Suite);

end.
