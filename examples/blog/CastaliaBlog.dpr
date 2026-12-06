program CastaliaBlog;

{ A small blog: public list and post pages, and a signed-in admin area. Posts live in a
  database (SQLite file by default, Firebird 2.5 by config) through the query builder.

    config      blog.ini + CASTALIA_* environment overrides   (CastaliaConfig)
    data        db.* keys, one connection per request          (CastaliaDatabase, CastaliaDataZeos)
    migrations  versioned schema changes                       (BlogMigrations, CastaliaMigrate)
    controllers published methods are actions                  (BlogController)
    views       Glass Bead layout, pages, forms                (views\)
    auth        sessions, CSRF, /admin guarded                 (BlogAuth)

  Run it from this directory. The table comes from migrations (BlogMigrations), applied at start. }

{$APPTYPE CONSOLE}

uses
  SysUtils, Classes,
  CastaliaStrings in '..\..\src\CastaliaStrings.pas',
  CastaliaConfig in '..\..\src\CastaliaConfig.pas',
  CastaliaContainer in '..\..\src\CastaliaContainer.pas',
  CastaliaHttp in '..\..\src\CastaliaHttp.pas',
  CastaliaRouter in '..\..\src\CastaliaRouter.pas',
  CastaliaSession in '..\..\src\CastaliaSession.pas',
  CastaliaPassword in '..\..\src\CastaliaPassword.pas',
  CastaliaCrypto in '..\..\src\CastaliaCrypto.pas',
  CastaliaAuth in '..\..\src\CastaliaAuth.pas',
  CastaliaGlassBead in '..\..\src\CastaliaGlassBead.pas',
  CastaliaData in '..\..\src\CastaliaData.pas',
  CastaliaDatabase in '..\..\src\CastaliaDatabase.pas',
  CastaliaMigrate in '..\..\src\CastaliaMigrate.pas',
  CastaliaSeed in '..\..\src\CastaliaSeed.pas',
  CastaliaDataZeos in '..\..\src\CastaliaDataZeos.pas',
  CastaliaApp in '..\..\src\CastaliaApp.pas',
  CastaliaRouteList in '..\..\src\CastaliaRouteList.pas',
  BlogText in 'BlogText.pas',
  BlogMigrations in 'BlogMigrations.pas',
  BlogSeeders in 'BlogSeeders.pas',
  BlogView in 'BlogView.pas',
  BlogAuth in 'BlogAuth.pas',
  BlogPost in 'BlogPost.pas',
  BlogComment in 'BlogComment.pas',
  BlogController in 'BlogController.pas';

var
  Config: TCastaliaConfig;
  App: TCastaliaApp;
  Sessions: TSessionManager;
  Auth: TBlogAuth;
  Views: TGlassEngine;
  Users: TMemoryUserProvider;
  View: IBlogView;
  Scope: TCastaliaScope;
  Db: IConnection;
  Migrator: TMigrator;
  Seeds: TSeederRunner;
  MigLog: TStringList;
  Handled: Boolean;
  Port: Integer;
  ViewsDir, SessionDir, AppKey, UserName, UserPassword: string;
begin
  Config := TCastaliaConfig.Create;
  App := nil;
  Sessions := nil;
  Auth := nil;
  Views := nil;
  Migrator := nil;
  Seeds := nil;
  Handled := False;
  try
    Config.LoadFromFile('blog.ini');                    { optional }
    Port := Config.GetInt('port', 8082);                { CASTALIA_PORT }
    ViewsDir := Config.Get('views.dir', 'views');       { CASTALIA_VIEWS_DIR }
    SessionDir := Config.Get('session.dir', 'sessions');
    AppKey := Config.Get('app.key', 'dev-only-key-change-me!!');   { CASTALIA_APP_KEY }
    UserName := Config.Get('auth.user', 'admin');
    UserPassword := Config.Get('auth.password', '');    { CASTALIA_AUTH_PASSWORD }

    App := TCastaliaApp.Create(Port);
    Sessions := TSessionManager.Create(TFileSessionStore.Create(SessionDir, 7200), AppKey);
    Views := TGlassEngine.Create(ViewsDir);
    Users := TMemoryUserProvider.Create;     { refcounted through IUserProvider: not freed by hand }
    Auth := TBlogAuth.Create(Users);

    { the per-request connection (db.* keys). Open one now for the migrations, so a wrong
      host, password or library stops startup with a clear message. }
    AddZeosDatabase(App.Container, Config);
    Scope := TCastaliaScope.Create(App.Container);
    try
      Db := Database(Scope);
      Migrator := TMigrator.Create(Db);
      RegisterBlogMigrations(Migrator);
      Seeds := TSeederRunner.Create(Db);
      RegisterBlogSeeders(Seeds);
      Handled := RunMigrationCommand(Migrator);   { -castalia-migrate[-rollback|-status] }
      if not Handled then Handled := RunSeedCommand(Seeds);   { -castalia-seed[=Name] }
      if not Handled then
        if Config.GetBool('db.auto_migrate', True) then      { CASTALIA_DB_AUTO_MIGRATE }
        begin
          MigLog := TStringList.Create;
          try
            Migrator.Log := MigLog;
            Migrator.Migrate;
            WriteLn(TrimRight(MigLog.Text));
          finally
            Migrator.Log := nil;
            MigLog.Free;
          end;
          if Config.GetBool('db.auto_seed', False) then         { CASTALIA_DB_AUTO_SEED }
          begin
            Seeds.Run;
            WriteLn('Seeders run.');
          end;
        end;
    finally
      Seeds.Free;
      Seeds := nil;
      Migrator.Free;
      Migrator := nil;
      Db := nil;
      Scope.Free;
    end;
    if Handled then Exit;

    if AppKey = 'dev-only-key-change-me!!' then
      WriteLn('WARNING: using the built-in development app.key; set CASTALIA_APP_KEY');
    if UserPassword = '' then
    begin
      UserPassword := RandomHex(8);
      WriteLn('No auth.password set; generated one for this run.');
    end;
    Users.Add(UserName, '1', UserPassword);
    WriteLn('Admin: sign in as "', UserName, '" with password "', UserPassword, '"');

    View := TBlogView.Create(Views, Auth.Csrf, Auth.Auth);
    App.Container.AddInstance(IBlogView, View);
    Auth.SetView(View);

    App.Router.Use(App.LogMiddleware);
    Auth.Install(App, Sessions);          { sessions, csrf, /admin guard, /login, /logout }
    RegisterBlogRoutes(App.Router);

    { `magister route:list` runs the app with -castalia-routes }
    if RunRouteListCommand(App.Router) then Exit;

    App.Start;
    WriteLn('Castalia Blog on http://localhost:', Port, '  (Enter to stop)');
    ReadLn;
    App.Stop;
  finally
    Auth.Free;
    Views.Free;
    Sessions.Free;
    App.Free;
    Config.Free;
  end;
end.
