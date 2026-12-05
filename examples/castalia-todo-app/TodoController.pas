unit TodoController;

{ The todo API as a Castalia controller: published methods are the actions, and the
  published property Id is filled from the ":id" route parameter before an action runs.
  A new controller object is created for every request, so Id (and any other field) is
  per-request state.

  Registered with one line:   Router.Resource('/api/todos', TTodoController);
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
    function RequireId: Integer;
    { Adds "title=<message>" to AErrors if ATitle is not an acceptable title. }
    procedure CheckTitle(const ATitle, AEmptyMessage: TCString; AErrors: TStrings);
  published
    property Id: Integer read FId write FId;       { from /api/todos/:id }
    procedure Index;
    procedure Show;
    procedure Store;
    procedure Update;
    procedure Delete;
  end;

const
  MaxTitleLength = 200;     { bytes on Delphi 7 (TCString holds UTF-8) }

implementation

function TTodoController.Todos: ITodoStore;
begin
  Require(ITodoStore, Result);
end;

function TTodoController.RequireId: Integer;
begin
  { a non-numeric id already answered 400 during route binding }
  if FId < 1 then Fail(400, 'Invalid id');
  Result := FId;
end;

procedure TTodoController.CheckTitle(const ATitle, AEmptyMessage: TCString;
  AErrors: TStrings);
begin
  if ATitle = '' then
    AErrors.Add('title=' + AEmptyMessage)
  else if Length(ATitle) > MaxTitleLength then
    AErrors.Add('title=must be at most ' + IntToStr(MaxTitleLength) + ' characters');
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
  if not Todos.Find(RequireId, Item) then
    Fail(404, 'Todo not found');
  Respond(200, '{"data":' + TodoToJson(Item) + '}');
end;

procedure TTodoController.Store;
var
  Dto: TTodoInput;
  Errors: TStringList;
  Item: TTodoItem;
begin
  Dto := TTodoInput.Create;
  Errors := TStringList.Create;
  try
    { only "title" may come from the body; a stray "done" is ignored on create }
    if not Bind(Dto, 'title') then Exit;
    Dto.Title := Trim(Dto.Title);
    CheckTitle(Dto.Title, 'is required', Errors);
    if Errors.Count > 0 then
    begin
      Invalid(Errors);
      Exit;
    end;
    Item := Todos.Add(Dto.Title);
    Created('/api/todos/' + IntToStr(Item.Id), '{"data":' + TodoToJson(Item) + '}');
  finally
    Errors.Free;
    Dto.Free;
  end;
end;

procedure TTodoController.Update;
var
  Dto: TTodoInput;
  Errors: TStringList;
  SetTitle, SetDone: Boolean;
  Item: TTodoItem;
  TodoId: Integer;
begin
  TodoId := RequireId;
  Dto := TTodoInput.Create;
  Errors := TStringList.Create;
  try
    if not Bind(Dto, 'title,done') then Exit;         { 422 on a bad value }
    SetTitle := Input.IndexOfName('title') >= 0;      { which fields were sent }
    SetDone := Input.IndexOfName('done') >= 0;
    if not (SetTitle or SetDone) then
      Fail(400, 'Nothing to update: send title and/or done');
    if SetTitle then
    begin
      Dto.Title := Trim(Dto.Title);
      CheckTitle(Dto.Title, 'must not be empty', Errors);
      if Errors.Count > 0 then
      begin
        Invalid(Errors);
        Exit;
      end;
    end;
    if not Todos.Update(TodoId, SetTitle, Dto.Title, SetDone, Dto.Done, Item) then
      Fail(404, 'Todo not found');
    Respond(200, '{"data":' + TodoToJson(Item) + '}');
  finally
    Errors.Free;
    Dto.Free;
  end;
end;

procedure TTodoController.Delete;
begin
  if not Todos.Remove(RequireId) then
    Fail(404, 'Todo not found');
  NoContent;
end;

end.
