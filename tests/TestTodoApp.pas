unit TestTodoApp;

{$I ..\src\Castalia.inc}

interface

uses
  Windows, Classes, SysUtils, Contnrs, TestFramework,
  CastaliaStrings, CastaliaContainer, CastaliaHttp, CastaliaApp, CastaliaStatic,
  CastaliaSession, CastaliaPassword, CastaliaAuth, CastaliaGlassBead, TodoStore,
  TodoController, TodoAuth, TodoPages;

type
  TTestTodoStore = class(TTestCase)
  private
    FFile: string;
    procedure WriteRaw(const AData: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure AddPersistsAndReloads;
    procedure IdsKeepIncreasingAfterRemove;
    procedure UpdateChangesOnlyFlaggedFields;
    procedure UpdateMissingReturnsFalse;
    procedure UnicodeTitleSurvivesReload;
    procedure EmptyFileIsEmptyList;
    procedure Utf8BomIsTolerated;
    procedure CorruptFileRaisesAndIsNotOverwritten;
    procedure NoTempFileLeftBehind;
  end;

  TTestTodoApi = class(TTestCase)
  private
    FApp: TCastaliaApp;
    FFile: string;
    FStore: ITodoStore;
    function Call(const AMethod, APath: string; const ABody: string = ''): TCastaliaResponse;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure ListStartsEmpty;
    procedure CreateReturns201WithLocation;
    procedure CreateRejectsEmptyTitle;
    procedure CreateRejectsTooLongTitle;
    procedure CreateRejectsNonObjectBody;
    procedure ShowAndNotFound;
    procedure InvalidIdIs404;
    procedure PatchTogglesDone;
    procedure PatchRejectsBadDone;
    procedure PatchNeedsAField;
    procedure PatchMissingIs404;
    procedure DeleteThenGone;
    procedure FilterByDone;
    procedure BadFilterIs400;
    procedure ShippedPageIsServedFromPublicFolder;
    procedure DataSurvivesAppRestart;
  end;

  { The todo app as the .dpr wires it (sessions, csrf, login, static page), driven by a
    simulated browser that keeps the session cookie. }
  TTestTodoLogin = class(TTestCase)
  private
    FApp: TCastaliaApp;
    FFile: string;
    FStore: ITodoStore;
    FSessions: TSessionManager;
    FLogin: TTodoAuth;
    FViews: TGlassEngine;
    FPages: TTodoPages;
    FStatic: TCastaliaStaticFiles;
    FResponses: TObjectList;
    FJar: string;
    FSavedIterations: Integer;
    function Send(const AMethod, APath, ABody, AHeaders: string): TCastaliaResponse;
    function Page(const APath: string): TCastaliaResponse;
    function Api(const AMethod, APath, ABody, AToken: string): TCastaliaResponse;
    function FormToken: string;
    function ApiToken: string;
    function SignIn(const AUser, APassword: string): TCastaliaResponse;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure AnonymousApiCallIs401;
    procedure AnonymousBrowserIsSentToTheLoginPage;
    procedure LoginFormCarriesAToken;
    procedure WrongPasswordAndUnknownUserLookAlike;
    procedure LoginWithoutTokenIsForbidden;
    procedure SignedInUserGetsThePageAndTheApi;
    procedure WritesNeedTheCsrfHeader;
    procedure IntendedPageIsRememberedThroughLogin;
    procedure LogoutEndsTheSession;
    procedure LoginIsThrottled;
    procedure LoginPageUsesTheLayoutAndEscapesTheMessage;
    procedure HomePageIsRenderedOnTheServerAndEscaped;
    procedure HomePageCarriesTheTokenTheApiAccepts;
  end;

implementation

function TempFile(const AName: string): string;
var
  Buf: array[0..MAX_PATH] of Char;
begin
  GetTempPath(MAX_PATH, Buf);
  Result := string(Buf) + AName;
end;

const
  Euro = #$E2#$82#$AC;
  Smile = #$F0#$9F#$98#$80;

{ TTestTodoStore }

procedure TTestTodoStore.SetUp;
begin
  FFile := TempFile('castalia_todo_store_test.json');
  DeleteFile(FFile);
end;

procedure TTestTodoStore.TearDown;
begin
  DeleteFile(FFile);
  DeleteFile(FFile + '.tmp');
end;

procedure TTestTodoStore.WriteRaw(const AData: string);
var
  FS: TFileStream;
begin
  FS := TFileStream.Create(FFile, fmCreate);
  try
    if AData <> '' then FS.WriteBuffer(AData[1], Length(AData));
  finally
    FS.Free;
  end;
end;

procedure TTestTodoStore.AddPersistsAndReloads;
var
  S: ITodoStore;
  Items: TTodoArray;
begin
  S := TJsonFileTodoStore.Create(FFile);
  S.Add('one');
  S.Add('two');
  S := nil;
  S := TJsonFileTodoStore.Create(FFile);
  Items := S.All;
  CheckEquals(2, Length(Items));
  CheckEquals('one', Items[0].Title);
  CheckEquals(1, Items[0].Id);
  CheckEquals('two', Items[1].Title);
  CheckFalse(Items[1].Done);
  CheckTrue(Items[1].CreatedAt <> '');
end;

procedure TTestTodoStore.IdsKeepIncreasingAfterRemove;
var
  S: ITodoStore;
begin
  S := TJsonFileTodoStore.Create(FFile);
  S.Add('a');
  S.Add('b');
  Check(S.Remove(1));
  CheckEquals(3, S.Add('c').Id, 'ids are not reused within a run');
end;

procedure TTestTodoStore.UpdateChangesOnlyFlaggedFields;
var
  S: ITodoStore;
  Item: TTodoItem;
begin
  S := TJsonFileTodoStore.Create(FFile);
  S.Add('keep');
  Check(S.Update(1, False, '', True, True, Item));
  CheckEquals('keep', Item.Title);
  Check(Item.Done);
  Check(S.Update(1, True, 'renamed', False, False, Item));
  CheckEquals('renamed', Item.Title);
  Check(Item.Done, 'done untouched by a title-only update');
end;

procedure TTestTodoStore.UpdateMissingReturnsFalse;
var
  S: ITodoStore;
  Item: TTodoItem;
begin
  S := TJsonFileTodoStore.Create(FFile);
  CheckFalse(S.Update(42, True, 'x', False, False, Item));
  CheckFalse(S.Remove(42));
  CheckFalse(S.Find(42, Item));
end;

procedure TTestTodoStore.UnicodeTitleSurvivesReload;
var
  S: ITodoStore;
  Item: TTodoItem;
begin
  S := TJsonFileTodoStore.Create(FFile);
  S.Add('price ' + Euro + ' ' + Smile);
  S := nil;
  S := TJsonFileTodoStore.Create(FFile);
  Check(S.Find(1, Item));
  CheckEquals('price ' + Euro + ' ' + Smile, Item.Title);
end;

procedure TTestTodoStore.EmptyFileIsEmptyList;
var
  S: ITodoStore;
begin
  WriteRaw('');
  S := TJsonFileTodoStore.Create(FFile);
  CheckEquals(0, Length(S.All));
  CheckEquals(1, S.Add('first').Id);
end;

procedure TTestTodoStore.Utf8BomIsTolerated;
var
  S: ITodoStore;
begin
  WriteRaw(#$EF#$BB#$BF + '[{"id":7,"title":"bom","done":true,"created_at":"x"}]');
  S := TJsonFileTodoStore.Create(FFile);
  CheckEquals(1, Length(S.All));
  CheckEquals(8, S.Add('next').Id);
end;

procedure TTestTodoStore.CorruptFileRaisesAndIsNotOverwritten;
var
  FS: TFileStream;
  Left: string;
begin
  WriteRaw('[{"id":1,');
  try
    TJsonFileTodoStore.Create(FFile).Free;
    Fail('expected ETodoStore');
  except
    on ETodoStore do ;
  end;
  { the unreadable file must be left exactly as it was, not replaced by []  }
  FS := TFileStream.Create(FFile, fmOpenRead);
  try
    SetLength(Left, FS.Size);
    FS.ReadBuffer(Left[1], FS.Size);
  finally
    FS.Free;
  end;
  CheckEquals('[{"id":1,', Left);
end;

procedure TTestTodoStore.NoTempFileLeftBehind;
var
  S: ITodoStore;
begin
  S := TJsonFileTodoStore.Create(FFile);
  S.Add('x');
  CheckFalse(FileExists(FFile + '.tmp'));
  Check(FileExists(FFile));
end;

{ TTestTodoApi }

procedure TTestTodoApi.SetUp;
begin
  FFile := TempFile('castalia_todo_api_test.json');
  DeleteFile(FFile);
  FStore := TJsonFileTodoStore.Create(FFile);
  FApp := TCastaliaApp.Create(0);
  FApp.Container.AddInstance(ITodoStore, FStore);
  FApp.Router.Resource('/api/todos', TTodoController, 'todos', 'int:1..');
end;

procedure TTestTodoApi.TearDown;
begin
  FApp.Free;
  FStore := nil;
  DeleteFile(FFile);
  DeleteFile(FFile + '.tmp');
end;

function TTestTodoApi.Call(const AMethod, APath, ABody: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create(AMethod, APath, ABody);
  try
    Result := TCastaliaResponse.Create;
    FApp.Handle(Req, Result);
  finally
    Req.Free;
  end;
end;

procedure TTestTodoApi.ListStartsEmpty;
var
  R: TCastaliaResponse;
begin
  R := Call('GET', '/api/todos');
  try
    CheckEquals(200, R.Status);
    CheckEquals('{"data":[],"meta":{"total":0}}', R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestTodoApi.CreateReturns201WithLocation;
var
  R: TCastaliaResponse;
begin
  R := Call('POST', '/api/todos', '{"title":"  Buy milk  "}');
  try
    CheckEquals(201, R.Status);
    Check(Pos('"title":"Buy milk"', R.Body) > 0, 'title trimmed: ' + R.Body);
    Check(Pos('"done":false', R.Body) > 0);
    CheckEquals(1, Length(FStore.All));
  finally
    R.Free;
  end;
end;

procedure TTestTodoApi.CreateRejectsEmptyTitle;
var
  R: TCastaliaResponse;
begin
  R := Call('POST', '/api/todos', '{"title":"   "}');
  try
    CheckEquals(422, R.Status);
    CheckEquals('{"error":"Validation failed","fields":{"title":"is required"}}', R.Body);
  finally
    R.Free;
  end;
  R := Call('POST', '/api/todos', '{}');
  try
    CheckEquals(422, R.Status, 'missing title');
  finally
    R.Free;
  end;
  CheckEquals(0, Length(FStore.All));
end;

procedure TTestTodoApi.CreateRejectsTooLongTitle;
var
  R: TCastaliaResponse;
begin
  R := Call('POST', '/api/todos', '{"title":"' + StringOfChar('x', MaxTitleLength + 1) + '"}');
  try
    CheckEquals(422, R.Status);
  finally
    R.Free;
  end;
  R := Call('POST', '/api/todos', '{"title":"' + StringOfChar('x', MaxTitleLength) + '"}');
  try
    CheckEquals(201, R.Status, 'exactly the limit is fine');
  finally
    R.Free;
  end;
end;

procedure TTestTodoApi.CreateRejectsNonObjectBody;
var
  R: TCastaliaResponse;
begin
  R := Call('POST', '/api/todos', '[1,2]');
  try
    CheckEquals(400, R.Status);
  finally
    R.Free;
  end;
  R := Call('POST', '/api/todos', '');
  try
    CheckEquals(400, R.Status, 'empty body');
  finally
    R.Free;
  end;
end;

procedure TTestTodoApi.ShowAndNotFound;
var
  R: TCastaliaResponse;
begin
  Call('POST', '/api/todos', '{"title":"a"}').Free;
  R := Call('GET', '/api/todos/1');
  try
    CheckEquals(200, R.Status);
    Check(Pos('"id":1', R.Body) > 0);
  finally
    R.Free;
  end;
  R := Call('GET', '/api/todos/2');
  try
    CheckEquals(404, R.Status);
  finally
    R.Free;
  end;
end;

procedure TTestTodoApi.InvalidIdIs404;
var
  R: TCastaliaResponse;
begin
  R := Call('GET', '/api/todos/abc');
  try
    CheckEquals(404, R.Status, 'not a valid id: no route');
  finally
    R.Free;
  end;
  R := Call('DELETE', '/api/todos/0');
  try
    CheckEquals(404, R.Status, 'not a valid id: no route');
  finally
    R.Free;
  end;
end;

procedure TTestTodoApi.PatchTogglesDone;
var
  R: TCastaliaResponse;
begin
  Call('POST', '/api/todos', '{"title":"a"}').Free;
  R := Call('PATCH', '/api/todos/1', '{"done":true}');
  try
    CheckEquals(200, R.Status);
    Check(Pos('"done":true', R.Body) > 0);
    Check(Pos('"title":"a"', R.Body) > 0, 'title untouched');
  finally
    R.Free;
  end;
  R := Call('PATCH', '/api/todos/1', '{"done":false,"title":"b"}');
  try
    Check(Pos('"done":false', R.Body) > 0);
    Check(Pos('"title":"b"', R.Body) > 0);
  finally
    R.Free;
  end;
end;

procedure TTestTodoApi.PatchRejectsBadDone;
var
  R: TCastaliaResponse;
begin
  Call('POST', '/api/todos', '{"title":"a"}').Free;
  R := Call('PATCH', '/api/todos/1', '{"done":"maybe"}');
  try
    CheckEquals(422, R.Status);
  finally
    R.Free;
  end;
  R := Call('PATCH', '/api/todos/1', '{"title":""}');
  try
    CheckEquals(422, R.Status, 'empty title');
  finally
    R.Free;
  end;
end;

procedure TTestTodoApi.PatchNeedsAField;
var
  R: TCastaliaResponse;
begin
  Call('POST', '/api/todos', '{"title":"a"}').Free;
  R := Call('PATCH', '/api/todos/1', '{}');
  try
    CheckEquals(400, R.Status);
  finally
    R.Free;
  end;
end;

procedure TTestTodoApi.PatchMissingIs404;
var
  R: TCastaliaResponse;
begin
  R := Call('PATCH', '/api/todos/9', '{"done":true}');
  try
    CheckEquals(404, R.Status);
  finally
    R.Free;
  end;
end;

procedure TTestTodoApi.DeleteThenGone;
var
  R: TCastaliaResponse;
begin
  Call('POST', '/api/todos', '{"title":"a"}').Free;
  R := Call('DELETE', '/api/todos/1');
  try
    CheckEquals(204, R.Status);
    CheckEquals('', R.Body);
  finally
    R.Free;
  end;
  R := Call('DELETE', '/api/todos/1');
  try
    CheckEquals(404, R.Status);
  finally
    R.Free;
  end;
end;

procedure TTestTodoApi.FilterByDone;
var
  R: TCastaliaResponse;
  Req: TCastaliaRequest;
begin
  Call('POST', '/api/todos', '{"title":"open"}').Free;
  Call('POST', '/api/todos', '{"title":"closed"}').Free;
  Call('PATCH', '/api/todos/2', '{"done":true}').Free;
  Req := TCastaliaRequest.Create('GET', '/api/todos', '', '', 'done=true');
  R := TCastaliaResponse.Create;
  try
    FApp.Handle(Req, R);
    Check(Pos('closed', R.Body) > 0);
    Check(Pos('open', R.Body) = 0, 'open item filtered out');
    Check(Pos('"total":1', R.Body) > 0);
  finally
    R.Free;
    Req.Free;
  end;
end;

procedure TTestTodoApi.BadFilterIs400;
var
  R: TCastaliaResponse;
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('GET', '/api/todos', '', '', 'done=maybe');
  R := TCastaliaResponse.Create;
  try
    FApp.Handle(Req, R);
    CheckEquals(400, R.Status);
  finally
    R.Free;
    Req.Free;
  end;
end;

procedure TTestTodoApi.ShippedPageIsServedFromPublicFolder;
var
  Static: TCastaliaStaticFiles;
  R: TCastaliaResponse;
  Html: string;
  FS: TFileStream;
begin
  { the real public folder of the example (the test exe lives in testsuild) }
  Static := TCastaliaStaticFiles.Create(
    ExtractFilePath(ParamStr(0)) + '..\..\examples\castalia-todo-app\public');
  try
    Static.Mount(FApp.Router, '');       { after the API routes, like the app }
    R := Call('GET', '/app.js');
    try
      CheckEquals(200, R.Status);
      CheckEquals('application/javascript; charset=utf-8', R.ContentType);
      FS := TFileStream.Create(R.FilePath, fmOpenRead or fmShareDenyNone);
      try
        SetLength(Html, FS.Size);
        FS.ReadBuffer(Html[1], FS.Size);
      finally
        FS.Free;
      end;
      Check(Pos('X-CSRF-Token', Html) > 0, 'the page script sends the CSRF token');
    finally
      R.Free;
    end;
    R := Call('GET', '/api/todos');
    try
      CheckEquals(200, R.Status, 'API route still wins over the file catch-all');
      CheckEquals('{"data":[],"meta":{"total":0}}', R.Body);
    finally
      R.Free;
    end;
  finally
    Static.Free;
  end;
end;

procedure TTestTodoApi.DataSurvivesAppRestart;
var
  Second: ITodoStore;
begin
  Call('POST', '/api/todos', '{"title":"persist me"}').Free;
  Second := TJsonFileTodoStore.Create(FFile);     { a fresh process would do this }
  CheckEquals(1, Length(Second.All));
  CheckEquals('persist me', Second.All[0].Title);
end;


{ TTestTodoLogin }

const
  LoginUser = 'ana';
  LoginPassword = 'correct horse';
  HtmlAccept = 'Accept=text/html';
  FormHeader = 'Content-Type=application/x-www-form-urlencoded';

procedure TTestTodoLogin.SetUp;
var
  Users: TMemoryUserProvider;
begin
  FSavedIterations := PasswordIterations;
  PasswordIterations := 1000;                 { fast hashes: the cost is not under test }
  FResponses := TObjectList.Create(True);
  FJar := '';
  FFile := TempFile('castalia_todo_login_test.json');
  DeleteFile(FFile);
  FStore := TJsonFileTodoStore.Create(FFile);
  FSessions := TSessionManager.Create(TMemorySessionStore.Create(60),
    'test-key-test-key-test-key-1234');
  Users := TMemoryUserProvider.Create;
  FViews := TGlassEngine.Create(
    ExtractFilePath(ParamStr(0)) + '..\..\examples\castalia-todo-app\views');
  FLogin := TTodoAuth.Create(Users, FViews);
  FPages := TTodoPages.Create(FLogin);
  Users.Add(LoginUser, '1', LoginPassword);
  FApp := TCastaliaApp.Create(0);
  FApp.Container.AddInstance(ITodoStore, FStore);
  FLogin.Install(FApp, FSessions);
  FPages.Install(FApp);
  FApp.Router.Resource('/api/todos', TTodoController, 'todos', 'int:1..');
  FStatic := TCastaliaStaticFiles.Create(
    ExtractFilePath(ParamStr(0)) + '..\..\examples\castalia-todo-app\public');
  FStatic.Mount(FApp.Router, '');
end;

procedure TTestTodoLogin.TearDown;
begin
  FApp.Free;
  FStatic.Free;
  FPages.Free;
  FLogin.Free;
  FViews.Free;
  FSessions.Free;
  FResponses.Free;
  FStore := nil;
  DeleteFile(FFile);
  DeleteFile(FFile + '.tmp');
  PasswordIterations := FSavedIterations;
end;

function TTestTodoLogin.Send(const AMethod, APath, ABody, AHeaders: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
  Headers: string;
  Cookies: TStringList;
  I, P: Integer;
  V: string;
begin
  Headers := AHeaders;
  if FJar <> '' then
  begin
    if Headers <> '' then Headers := Headers + '|';
    Headers := Headers + 'Cookie=' + FSessions.CookieName + '=' + UrlEncode(FJar);
  end;
  Req := TCastaliaRequest.Create(AMethod, APath, ABody, Headers, '');
  Result := TCastaliaResponse.Create;
  FResponses.Add(Result);
  try
    FApp.Handle(Req, Result);
  finally
    Req.Free;
  end;
  Cookies := TStringList.Create;
  try
    Result.HeaderAll('Set-Cookie', Cookies);
    for I := 0 to Cookies.Count - 1 do
      if Pos(FSessions.CookieName + '=', Cookies[I]) = 1 then
        if Pos('Max-Age=0', Cookies[I]) > 0 then
          FJar := ''
        else
        begin
          V := Copy(Cookies[I], Pos('=', Cookies[I]) + 1, MaxInt);
          P := Pos(';', V);
          if P > 0 then V := Copy(V, 1, P - 1);
          FJar := UrlDecode(V);
        end;
  finally
    Cookies.Free;
  end;
end;

function TTestTodoLogin.Page(const APath: string): TCastaliaResponse;
begin
  Result := Send('GET', APath, '', HtmlAccept);
end;

function TTestTodoLogin.Api(const AMethod, APath, ABody, AToken: string): TCastaliaResponse;
var
  H: string;
begin
  H := 'Content-Type=application/json';
  if AToken <> '' then H := H + '|X-CSRF-Token=' + AToken;
  Result := Send(AMethod, APath, ABody, H);
end;

function TTestTodoLogin.FormToken: string;
const
  Marker = 'name="_token" value="';
var
  R: TCastaliaResponse;
  P, E: Integer;
begin
  R := Page('/login');
  P := Pos(Marker, R.Body);
  Check(P > 0, 'login form has the hidden _token field');
  P := P + Length(Marker);
  E := P;
  while (E <= Length(R.Body)) and (R.Body[E] <> '"') do Inc(E);
  Result := Copy(R.Body, P, E - P);
end;

function TTestTodoLogin.ApiToken: string;
const
  Marker = '"token":"';
var
  R: TCastaliaResponse;
  P, E: Integer;
begin
  R := Send('GET', '/api/csrf', '', '');
  CheckEquals(200, R.Status, '/api/csrf');
  P := Pos(Marker, R.Body) + Length(Marker);
  E := P;
  while (E <= Length(R.Body)) and (R.Body[E] <> '"') do Inc(E);
  Result := Copy(R.Body, P, E - P);
end;

function TTestTodoLogin.SignIn(const AUser, APassword: string): TCastaliaResponse;
begin
  Result := Send('POST', '/login',
    '_token=' + FormToken + '&user=' + UrlEncode(AUser) + '&password=' + UrlEncode(APassword),
    FormHeader + '|' + HtmlAccept);
end;

procedure TTestTodoLogin.AnonymousApiCallIs401;
begin
  CheckEquals(401, Send('GET', '/api/todos', '', '').Status);
  CheckEquals(401, Send('GET', '/api/csrf', '', '').Status, 'even the token needs a login');
end;

procedure TTestTodoLogin.AnonymousBrowserIsSentToTheLoginPage;
var
  R: TCastaliaResponse;
begin
  R := Page('/');
  CheckEquals(303, R.Status);
  CheckEquals('/login', R.Header('Location'));
  CheckEquals(401, Send('GET', '/index.html', '', '').Status, 'no Accept: JSON 401, no file');
end;

procedure TTestTodoLogin.LoginFormCarriesAToken;
var
  R: TCastaliaResponse;
begin
  R := Page('/login');
  CheckEquals(200, R.Status);
  CheckEquals('text/html; charset=utf-8', R.ContentType);
  Check(Pos('name="password" type="password"', R.Body) > 0);
  CheckEquals(64, Length(FormToken), 'token is 32 random bytes in hex');
end;

procedure TTestTodoLogin.WrongPasswordAndUnknownUserLookAlike;
var
  Wrong, Unknown: TCastaliaResponse;
begin
  Wrong := SignIn(LoginUser, 'nope');
  Unknown := SignIn('nobody', 'nope');
  CheckEquals(401, Wrong.Status);
  CheckEquals(401, Unknown.Status);
  Check(Pos('Wrong user or password.', Wrong.Body) > 0);
  Check(Pos('Wrong user or password.', Unknown.Body) > 0);
  CheckEquals(401, Send('GET', '/api/todos', '', '').Status, 'still signed out');
end;

procedure TTestTodoLogin.LoginWithoutTokenIsForbidden;
begin
  Page('/login');
  CheckEquals(403, Send('POST', '/login',
    'user=' + LoginUser + '&password=' + UrlEncode(LoginPassword), FormHeader).Status,
    'login CSRF');
end;

procedure TTestTodoLogin.SignedInUserGetsThePageAndTheApi;
var
  R: TCastaliaResponse;
begin
  R := SignIn(LoginUser, LoginPassword);
  CheckEquals(303, R.Status);
  CheckEquals('/', R.Header('Location'));
  CheckEquals(200, Page('/').Status, 'the page');
  CheckEquals(200, Send('GET', '/api/todos', '', '').Status, 'the API');
  CheckEquals(303, Page('/login').Status, 'the login form sends a signed-in user home');
end;

procedure TTestTodoLogin.WritesNeedTheCsrfHeader;
var
  Token: string;
begin
  SignIn(LoginUser, LoginPassword);
  Token := ApiToken;
  CheckEquals(403, Api('POST', '/api/todos', '{"title":"a"}', '').Status, 'no header');
  CheckEquals(403, Api('POST', '/api/todos', '{"title":"a"}', 'wrong').Status, 'wrong header');
  CheckEquals(0, Length(FStore.All), 'nothing was written');
  CheckEquals(201, Api('POST', '/api/todos', '{"title":"a"}', Token).Status);
  CheckEquals(200, Api('PATCH', '/api/todos/1', '{"done":true}', Token).Status);
  CheckEquals(204, Api('DELETE', '/api/todos/1', '', Token).Status);
end;

procedure TTestTodoLogin.IntendedPageIsRememberedThroughLogin;
var
  R: TCastaliaResponse;
begin
  CheckEquals(303, Page('/some/page').Status);
  R := SignIn(LoginUser, LoginPassword);
  CheckEquals('/some/page', R.Header('Location'));
end;

procedure TTestTodoLogin.LogoutEndsTheSession;
var
  Token, OldJar: string;
begin
  SignIn(LoginUser, LoginPassword);
  Token := ApiToken;
  OldJar := FJar;
  CheckEquals(403, Api('POST', '/logout', '', '').Status, 'logout is CSRF protected too');
  CheckEquals(204, Api('POST', '/logout', '', Token).Status);
  CheckEquals(401, Send('GET', '/api/todos', '', '').Status, 'cookie removed');
  FJar := OldJar;                              { replay the old cookie }
  CheckEquals(401, Send('GET', '/api/todos', '', '').Status, 'old session is dead on the server');
end;

procedure TTestTodoLogin.LoginIsThrottled;
var
  I: Integer;
  R: TCastaliaResponse;
begin
  for I := 1 to FLogin.Auth.Throttle.MaxAttempts do
    CheckEquals(401, SignIn(LoginUser, 'wrong' + IntToStr(I)).Status);
  R := SignIn(LoginUser, LoginPassword);       { right password, but the login is locked }
  CheckEquals(429, R.Status);
  CheckEquals(401, Send('GET', '/api/todos', '', '').Status);
end;


procedure TTestTodoLogin.LoginPageUsesTheLayoutAndEscapesTheMessage;
var
  R: TCastaliaResponse;
begin
  R := SignIn(LoginUser, '<script>x</script>');
  CheckEquals(401, R.Status);
  Check(Pos('<title>Castalia TODO - sign in</title>', R.Body) > 0, 'layout title section');
  Check(Pos('<meta name="csrf-token" content="', R.Body) > 0, 'layout meta tag');
  Check(Pos('<p class="err">Wrong user or password.</p>', R.Body) > 0, 'message');
  Check(Pos('<script>x', R.Body) = 0, 'nothing typed is echoed raw');
  R := Page('/login');
  Check(Pos('class="err"', R.Body) = 0, 'no message on a fresh form');
  CheckEquals('no-store', R.Header('Cache-Control'));
end;

procedure TTestTodoLogin.HomePageIsRenderedOnTheServerAndEscaped;
var
  R: TCastaliaResponse;
  Item: TTodoItem;
begin
  SignIn(LoginUser, LoginPassword);
  R := Page('/');
  CheckEquals(200, R.Status);
  CheckEquals('text/html; charset=utf-8', R.ContentType);
  Check(Pos('<li', R.Body) = 0, 'empty list: no rows');
  FStore.Add('buy <b>milk</b> & eggs');
  FStore.Add('second');
  FStore.Update(2, False, '', True, True, Item);
  R := Page('/');
  Check(Pos('<span>buy &lt;b&gt;milk&lt;/b&gt; &amp; eggs</span>', R.Body) > 0, 'title is escaped');
  Check(Pos('<b>milk', R.Body) = 0);
  Check(Pos('<li class="done">', R.Body) > 0, 'done row is marked');
  Check(Pos('<input type="checkbox" checked>', R.Body) > 0);
  Check(Pos('<script src="/app.js"></script>', R.Body) > 0, 'scripts section of the layout');
end;

procedure TTestTodoLogin.HomePageCarriesTheTokenTheApiAccepts;
var
  R: TCastaliaResponse;
  P, E: Integer;
  Token: string;
begin
  SignIn(LoginUser, LoginPassword);
  R := Page('/');
  P := Pos('<meta name="csrf-token" content="', R.Body);
  Check(P > 0);
  P := P + Length('<meta name="csrf-token" content="');
  E := P;
  while R.Body[E] <> '"' do Inc(E);
  Token := Copy(R.Body, P, E - P);
  CheckEquals(64, Length(Token));
  CheckEquals(201, Api('POST', '/api/todos', '{"title":"from the page token"}', Token).Status);
  CheckEquals(Token, ApiToken, 'same token through /api/csrf');
end;


initialization
  RegisterTest(TTestTodoStore.Suite);
  RegisterTest(TTestTodoApi.Suite);
  RegisterTest(TTestTodoLogin.Suite);

end.
