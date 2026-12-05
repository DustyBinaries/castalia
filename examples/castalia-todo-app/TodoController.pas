unit TodoController;

{ The todo API as a Castalia controller: published methods are the actions, and the
  published property Id is filled from the ":id" route parameter before an action runs.
  A new controller object is created for every request, so Id (and any other field) is
  per-request state.

  Registered with one line:   Router.Resource('/api/todos', TTodoController, 'todos', 'int:1..');
  which maps  Index GET /  |  Show GET /:id  |  Store POST /  |
              Update PUT and PATCH /:id  |  Delete DELETE /:id.

  Delphi 7 rule: every action is declared exactly as  procedure Name;  with no
  parameters (see CastaliaController). }

interface

uses
  Classes, SysUtils, CastaliaStrings, CastaliaHttp, CastaliaController, TodoStore;

type
  { What a client may send. Only the properties named in a Bind() call can be set
    from a request body. }
  {$M+}
  TTodoInput = class(TPersistent)
  private
    FTitle: TCString;
    FDone: Boolean;
  published
    property Title: TCString read FTitle write FTitle;
    property Done: Boolean read FDone write FDone;
  end;
  {$M-}

  TTodoController = class(TCastaliaController)
  private
    FId: Integer;
    function Todos: ITodoStore;
  published
    property Id: Integer read FId write FId;       { from /api/todos/:id }
    procedure Index;
    procedure Show;
    procedure Store;
    procedure Update;
    procedure Delete;
  end;

const
  MaxTitleLength = 200;     { characters }

implementation

function TTodoController.Todos: ITodoStore;
begin
  Require(ITodoStore, Result);
end;

procedure TTodoController.Index;
var
  Items: TTodoArray;
  Filter, Body: TCString;
  I, Count: Integer;
begin
  Filter := LowerCase(Query('done'));
  if (Filter <> '') and (Filter <> 'true') and (Filter <> 'false') then
    Fail(400, 'done must be true or false');
  Items := Todos.All;
  Body := '';
  Count := 0;
  for I := 0 to High(Items) do
  begin
    if (Filter <> '') and ((Filter = 'true') <> Items[I].Done) then Continue;
    if Count > 0 then Body := Body + ',';
    Body := Body + TodoToJson(Items[I]);
    Inc(Count);
  end;
  Respond(200, '{"data":[' + Body + '],"meta":{"total":' + IntToStr(Count) + '}}');
end;

procedure TTodoController.Show;
var
  Item: TTodoItem;
begin
  if not Todos.Find(FId, Item) then
    Fail(404, 'Todo not found');
  Respond(200, '{"data":' + TodoToJson(Item) + '}');
end;

procedure TTodoController.Store;
var
  Dto: TTodoInput;
  Item: TTodoItem;
begin
  if not Validate('title=required|max:' + IntToStr(MaxTitleLength)) then Exit;
  Dto := TTodoInput.Create;
  try
    { only "title" may come from the body; a stray "done" is ignored on create }
    if not Bind(Dto, 'title') then Exit;
    Dto.Title := Trim(Dto.Title);
    Item := Todos.Add(Dto.Title);
    Created(UrlFor('todos.show', ['id', Item.Id]), '{"data":' + TodoToJson(Item) + '}');
  finally
    Dto.Free;
  end;
end;

procedure TTodoController.Update;
var
  Dto: TTodoInput;
  SetTitle, SetDone: Boolean;
  Item: TTodoItem;
  TodoId: Integer;
begin
  TodoId := FId;
  SetTitle := Input.IndexOfName('title') >= 0;        { which fields were sent }
  SetDone := Input.IndexOfName('done') >= 0;
  if not (SetTitle or SetDone) then
    Fail(400, 'Nothing to update: send title and/or done');
  { a title that is sent must be a real one; "done" is checked by Bind below }
  if SetTitle and not Validate('title=required|max:' + IntToStr(MaxTitleLength)) then Exit;
  Dto := TTodoInput.Create;
  try
    if not Bind(Dto, 'title,done') then Exit;         { 422 on a bad value }
    if SetTitle then Dto.Title := Trim(Dto.Title);
    if not Todos.Update(TodoId, SetTitle, Dto.Title, SetDone, Dto.Done, Item) then
      Fail(404, 'Todo not found');
    Respond(200, '{"data":' + TodoToJson(Item) + '}');
  finally
    Dto.Free;
  end;
end;

procedure TTodoController.Delete;
begin
  if not Todos.Remove(FId) then
    Fail(404, 'Todo not found');
  NoContent;
end;

end.
