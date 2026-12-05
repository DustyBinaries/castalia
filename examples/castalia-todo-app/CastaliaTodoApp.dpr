program CastaliaTodoApp;

{ Todo list backed by a JSON file. Shows the framework end to end:
    config      todo.ini + CASTALIA_* environment overrides  (CastaliaConfig)
    container   the todo store is a singleton service         (CastaliaContainer)
    router      REST routes in a group                        (CastaliaRouter)
    json        todos read from / written to a file           (CastaliaJson) }

{$APPTYPE CONSOLE}

uses
  SysUtils,
  CastaliaStrings in '..\..\src\CastaliaStrings.pas',
  CastaliaJson in '..\..\src\CastaliaJson.pas',
  CastaliaConfig in '..\..\src\CastaliaConfig.pas',
  CastaliaContainer in '..\..\src\CastaliaContainer.pas',
  CastaliaHttp in '..\..\src\CastaliaHttp.pas',
  CastaliaRouter in '..\..\src\CastaliaRouter.pas',
  CastaliaApp in '..\..\src\CastaliaApp.pas',
  TodoStore in 'TodoStore.pas',
  TodoPage in 'TodoPage.pas',
  TodoController in 'TodoController.pas';

type
  { Factory for the container: any object with a TServiceFactory method works. }
  TTodoServices = class
  private
    FFileName: string;
  public
    constructor Create(const AFileName: string);
    function MakeStore(AResolver: TCastaliaResolver): IInterface;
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

var
  Config: TCastaliaConfig;
  App: TCastaliaApp;
  Services: TTodoServices;
  Todos: TTodoController;
  Store: ITodoStore;
  Port: Integer;
  FileName: string;
begin
  Config := TCastaliaConfig.Create;
  try
    Config.LoadFromFile('todo.ini');                 { optional }
    Port := Config.GetInt('port', 8081);             { CASTALIA_PORT }
    FileName := Config.Get('todos.file', 'todos.json');   { CASTALIA_TODOS_FILE }
  finally
    Config.Free;
  end;

  App := TCastaliaApp.Create(Port);
  Services := TTodoServices.Create(FileName);
  Todos := TTodoController.Create;
  try
    App.Container.AddSingleton(ITodoStore, Services.MakeStore);
    { resolve once now: a corrupt todo file stops startup with a clear message
      instead of failing the first request }
    App.Container.Require(ITodoStore, Store);
    Store := nil;
    App.Router.Use(App.LogMiddleware);
    Todos.RegisterRoutes(App.Router);

    App.Start;
    WriteLn('Castalia TODO on http://localhost:', Port, '  file: ', FileName,
      '  (Enter to stop)');
    ReadLn;
    App.Stop;
  finally
    Todos.Free;
    Services.Free;
    App.Free;
  end;
end.
