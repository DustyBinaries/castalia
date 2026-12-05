unit TodoPages;

{ The todo app's HTML page, rendered with Glass Bead (views/todos.html, which extends
  views/layouts/main.html and includes views/partials/todo.html). The list is in the
  page already, so it shows without JavaScript; public/app.js then takes over and
  talks to the JSON API. }

interface

uses
  SysUtils, CastaliaStrings, CastaliaHttp, CastaliaApp, CastaliaGlassBead,
  TodoStore, TodoAuth;

type
  TTodoPages = class
  private
    FAuth: TTodoAuth;
  public
    { AAuth (not owned) renders views and supplies the CSRF token. }
    constructor Create(AAuth: TTodoAuth);
    { GET / : register before the static files so the page wins over a file. }
    procedure Install(App: TCastaliaApp);
    procedure Home(Req: TCastaliaRequest; Res: TCastaliaResponse);
  end;

implementation

constructor TTodoPages.Create(AAuth: TTodoAuth);
begin
  inherited Create;
  FAuth := AAuth;
end;

procedure TTodoPages.Install(App: TCastaliaApp);
begin
  App.Router.Get('/', Home);
end;

procedure TTodoPages.Home(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Store: ITodoStore;
  Items: TTodoArray;
  Data, List, Row: TGlassValue;
  I: Integer;
begin
  Req.Scope.Require(ITodoStore, Store);
  Items := Store.All;
  Data := TGlassValue.Create(gkMap);
  try
    List := Data.NewList('todos');
    for I := 0 to High(Items) do
    begin
      Row := List.AddMap;
      Row.SetInt('id', Items[I].Id);
      Row.SetStr('title', Items[I].Title);
      Row.SetBool('done', Items[I].Done);
    end;
    FAuth.RenderView(Req, Res, 200, 'todos', Data);
  finally
    Data.Free;
  end;
end;

end.
