program CastaliaTodoApp;

{ Todo list backed by a JSON file. Shows the framework end to end:
    config      todo.ini + CASTALIA_* environment overrides  (CastaliaConfig)
    static      the web page is public\index.html              (CastaliaStatic)
    container   the todo store is a singleton service         (CastaliaContainer)
    router      Resource() maps published controller methods  (CastaliaRouter, CastaliaController)
    json        todos read from / written to a file           (CastaliaJson)
    auth        login, CSRF tokens, the whole site guarded    (TodoAuth)
    views       pages are Glass Bead templates in views        (CastaliaGlassBead, TodoPages) }

{$APPTYPE CONSOLE}

uses
  SysUtils,
  CastaliaStrings in '..\..\src\CastaliaStrings.pas',
  CastaliaJson in '..\..\src\CastaliaJson.pas',
  CastaliaConfig in '..\..\src\CastaliaConfig.pas',
  CastaliaContainer in '..\..\src\CastaliaContainer.pas',
  CastaliaHttp in '..\..\src\CastaliaHttp.pas',
  CastaliaRouteConstraints in '..\..\src\CastaliaRouteConstraints.pas',
  CastaliaRouter in '..\..\src\CastaliaRouter.pas',
  CastaliaStatic in '..\..\src\CastaliaStatic.pas',
  CastaliaBinder in '..\..\src\CastaliaBinder.pas',
  CastaliaValidation in '..\..\src\CastaliaValidation.pas',
  CastaliaCrypto in '..\..\src\CastaliaCrypto.pas',
  CastaliaCookies in '..\..\src\CastaliaCookies.pas',
  CastaliaSession in '..\..\src\CastaliaSession.pas',
  CastaliaPassword in '..\..\src\CastaliaPassword.pas',
  CastaliaCsrf in '..\..\src\CastaliaCsrf.pas',
  CastaliaAuth in '..\..\src\CastaliaAuth.pas',
  CastaliaGlassBead in '..\..\src\CastaliaGlassBead.pas',
  CastaliaController in '..\..\src\CastaliaController.pas',
  CastaliaApp in '..\..\src\CastaliaApp.pas',
  CastaliaRouteList in '..\..\src\CastaliaRouteList.pas',
  TodoStore in 'TodoStore.pas',
  TodoController in 'TodoController.pas',
  TodoAuth in 'TodoAuth.pas',
  TodoPages in 'TodoPages.pas';

type
  { Factory for the container: any object with a TServiceFactory method works. }
  TTodoServices = class
  private
    FFileName: string;
  public
    constructor Create(const AFileName: string);
    function MakeStore(AResolver: TCastaliaResolver): IInterface;
  end;

  { Shows sessions: counts this browser's visits, and flashes a welcome message
    to its next request. }
  TVisitHandler = class
  public
    procedure Visits(Req: TCastaliaRequest; Res: TCastaliaResponse);
  end;

constructor TTodoServices.Create(const AFileName: string);
begin
  inherited Create;
  FFileName := AFileName;
end;

function TTodoServices.MakeStore(AResolver: TCastaliaResolver): IInterface;
begin
  Result := TJsonFileTodoStore.Create(FFileName);
end;

procedure TVisitHandler.Visits(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  S: TCastaliaSession;
  N: Integer;
begin
  S := SessionOf(Req);
  N := StrToIntDef(S.Get('visits', '0'), 0) + 1;
  S.Put('visits', IntToStr(N));
  if N = 1 then S.Flash('notice', 'first visit: welcome!');
  Res.Json(200, '{"visits":' + IntToStr(N) + ',"notice":' +
    JsonStr(S.GetFlash('notice', '')) + '}');
end;

var
  Config: TCastaliaConfig;
  App: TCastaliaApp;
  Services: TTodoServices;
  Static: TCastaliaStaticFiles;
  Sessions: TSessionManager;
  VisitHandler: TVisitHandler;
  Login: TTodoAuth;
  Pages: TTodoPages;
  Views: TGlassEngine;
  ViewsDir: string;
  Users: TMemoryUserProvider;
  UserName, UserPassword: string;
  AppKey, SessionDir: string;
  Store: ITodoStore;
  Port: Integer;
  FileName, StaticDir: string;
begin
  Config := TCastaliaConfig.Create;
  try
    Config.LoadFromFile('todo.ini');                 { optional }
    Port := Config.GetInt('port', 8081);             { CASTALIA_PORT }
    FileName := Config.Get('todos.file', 'todos.json');   { CASTALIA_TODOS_FILE }
    StaticDir := Config.Get('static.dir', 'public');      { CASTALIA_STATIC_DIR }
    SessionDir := Config.Get('session.dir', 'sessions');  { CASTALIA_SESSION_DIR }
    ViewsDir := Config.Get('views.dir', 'views');        { CASTALIA_VIEWS_DIR }
    AppKey := Config.Get('app.key', 'dev-only-key-change-me!!');   { CASTALIA_APP_KEY }
    UserName := Config.Get('auth.user', 'admin');         { CASTALIA_AUTH_USER }
    UserPassword := Config.Get('auth.password', '');      { CASTALIA_AUTH_PASSWORD }
  finally
    Config.Free;
  end;

  App := TCastaliaApp.Create(Port);
  Services := TTodoServices.Create(FileName);
  Static := TCastaliaStaticFiles.Create(StaticDir);   { raises if the folder is missing }
  Sessions := TSessionManager.Create(TFileSessionStore.Create(SessionDir, 7200), AppKey);
  VisitHandler := TVisitHandler.Create;
  Users := TMemoryUserProvider.Create;     { refcounted through IUserProvider: not freed by hand }
  Views := TGlassEngine.Create(ViewsDir);    { parsed views are cached; a changed file is re-read }
  Login := TTodoAuth.Create(Users, Views);
  Pages := TTodoPages.Create(Login);
  try
    if AppKey = 'dev-only-key-change-me!!' then
      WriteLn('WARNING: using the built-in development app.key; set CASTALIA_APP_KEY');
    App.Container.AddSingleton(ITodoStore, Services.MakeStore);
    { resolve once now: a corrupt todo file stops startup with a clear message
      instead of failing the first request }
    App.Container.Require(ITodoStore, Store);
    Store := nil;
    App.Router.Use(App.LogMiddleware);
    if UserPassword = '' then
    begin
      UserPassword := RandomHex(8);
      WriteLn('No auth.password set; generated one for this run.');
    end;
    Users.Add(UserName, '1', UserPassword);
    WriteLn('Sign in as "', UserName, '" with password "', UserPassword, '"');
    { sessions, then CSRF, then the auth guard; plus /login, /logout and /api/csrf }
    Login.Install(App, Sessions);
    Pages.Install(App);                 { GET / : the page, before the static files }
    App.Router.Get('/api/visits', VisitHandler.Visits);
    App.Router.Resource('/api/todos', TTodoController, 'todos', 'int:1..');
    { last: the first matching route wins, so the API keeps priority over files }
    Static.Mount(App.Router, '');

    { `magister route:list` runs the app with -castalia-routes }
    if RunRouteListCommand(App.Router) then Exit;

    App.Start;
    WriteLn('Castalia TODO on http://localhost:', Port, '  file: ', FileName,
      '  (Enter to stop)');
    ReadLn;
    App.Stop;
  finally
    Pages.Free;
    Login.Free;
    Views.Free;
    VisitHandler.Free;
    Sessions.Free;
    Static.Free;
    Services.Free;
    App.Free;
  end;
end.
