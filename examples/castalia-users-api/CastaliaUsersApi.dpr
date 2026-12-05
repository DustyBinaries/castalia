program CastaliaUsersApi;

{$APPTYPE CONSOLE}

uses
  SysUtils,
  CastaliaStrings in '..\..\src\CastaliaStrings.pas',
  CastaliaJson in '..\..\src\CastaliaJson.pas',
  CastaliaHttp in '..\..\src\CastaliaHttp.pas',
  CastaliaRouteConstraints in '..\..\src\CastaliaRouteConstraints.pas',
  CastaliaRouter in '..\..\src\CastaliaRouter.pas',
  CastaliaApp in '..\..\src\CastaliaApp.pas',
  CastaliaRouteList in '..\..\src\CastaliaRouteList.pas',
  UserController in 'UserController.pas',
  ApiKeyGuard in 'ApiKeyGuard.pas';

const
  PORT = 8080;

var
  App: TCastaliaApp;
  Users: TUserController;
  Guard: TApiKeyGuard;
  Key: string;
begin
  Key := GetEnvironmentVariable('CASTALIA_API_KEY');
  if Key = '' then Key := 'dev-key';

  App := TCastaliaApp.Create(PORT);
  Users := TUserController.Create;
  Guard := TApiKeyGuard.Create(Key);
  try
    { middleware order matters: CORS first so preflight never hits the key check }
    App.Router.Use(App.CorsMiddleware);
    App.Router.Use(App.LogMiddleware);
    App.Router.Use(Guard.Handle);

    App.Router.Get('/api/health', App.Health);
    Users.RegisterRoutes(App.Router);

    { `magister route:list` runs the app with -castalia-routes }
    if RunRouteListCommand(App.Router) then Exit;

    App.Start;
    WriteLn('Castalia API on http://localhost:', PORT, '  (Enter to stop)');
    ReadLn;
    App.Stop;
  finally
    Guard.Free;
    Users.Free;
    App.Free;
  end;
end.
