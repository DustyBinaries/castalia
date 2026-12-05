unit TodoController;

{ HTTP handlers for the todo API. The controller keeps no state: each request
  resolves ITodoStore through its service scope (Req.Scope), so the store is
  whatever the application registered in the container. }

interface

uses
  Classes, SysUtils, CastaliaStrings, CastaliaJson, CastaliaHttp, CastaliaRouter,
  CastaliaContainer, TodoStore;

type
  TTodoController = class
  private
    function Store(Req: TCastaliaRequest): ITodoStore;
    function RequireId(Req: TCastaliaRequest): Integer;
    procedure Invalid(Res: TCastaliaResponse; const AField, AMessage: TCString);
    procedure ReadBody(Req: TCastaliaRequest; Data: TStrings);
  public
    procedure RegisterRoutes(ARouter: TCastaliaRouter);
    procedure Page(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Index(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Show(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Add(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Update(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Remove(Req: TCastaliaRequest; Res: TCastaliaResponse);
  end;

const
  MaxTitleLength = 200;     { bytes on Delphi 7 (TCString holds UTF-8) }

implementation

uses
  TodoPage;

procedure TTodoController.RegisterRoutes(ARouter: TCastaliaRouter);
begin
  ARouter.Get('/', Page);
  ARouter.Group('/api/todos');
  try
    ARouter.Get('', Index);
    ARouter.Get('/:id', Show);
    ARouter.Post('', Add);
    ARouter.Patch('/:id', Update);
    ARouter.Delete('/:id', Remove);
  finally
    ARouter.EndGroup;
  end;
end;

function TTodoController.Store(Req: TCastaliaRequest): ITodoStore;
begin
  Req.Scope.Require(ITodoStore, Result);
end;

function TTodoController.RequireId(Req: TCastaliaRequest): Integer;
begin
  Result := StrToIntDef(Req.Route('id'), -1);
  if Result < 1 then
    raise EHttpError.Create(400, 'Invalid id');
end;

procedure TTodoController.Invalid(Res: TCastaliaResponse; const AField,
  AMessage: TCString);
begin
  Res.Json(422, '{"error":"Validation failed","fields":{' + JsonStr(AField) +
    ':' + JsonStr(AMessage) + '}}');
end;

procedure TTodoController.ReadBody(Req: TCastaliaRequest; Data: TStrings);
begin
  if not JsonParseFlat(Req.Body, Data) then
    raise EHttpError.Create(400, 'Body must be a flat JSON object');
end;

procedure TTodoController.Page(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Status := 200;
  Res.ContentType := 'text/html; charset=utf-8';
  Res.Body := TodoPageHtml;
end;

procedure TTodoController.Index(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Items: TTodoArray;
  Filter, Body: TCString;
  I, Count: Integer;
  Keep: Boolean;
begin
  Filter := LowerCase(Req.Query('done'));
  if (Filter <> '') and (Filter <> 'true') and (Filter <> 'false') then
    raise EHttpError.Create(400, 'done must be true or false');
  Items := Store(Req).All;
  Body := '';
  Count := 0;
  for I := 0 to High(Items) do
  begin
    Keep := (Filter = '') or ((Filter = 'true') = Items[I].Done);
    if not Keep then Continue;
    if Count > 0 then Body := Body + ',';
    Body := Body + TodoToJson(Items[I]);
    Inc(Count);
  end;
  Res.Json(200, '{"data":[' + Body + '],"meta":{"total":' + IntToStr(Count) + '}}');
end;

procedure TTodoController.Show(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Item: TTodoItem;
begin
  if not Store(Req).Find(RequireId(Req), Item) then
    raise EHttpError.Create(404, 'Todo not found');
  Res.Json(200, '{"data":' + TodoToJson(Item) + '}');
end;

procedure TTodoController.Add(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Data: TStringList;
  Title: TCString;
  Item: TTodoItem;
begin
  Data := TStringList.Create;
  try
    ReadBody(Req, Data);
    Title := Trim(Data.Values['title']);
  finally
    Data.Free;
  end;
  if Title = '' then
    Invalid(Res, 'title', 'is required')
  else if Length(Title) > MaxTitleLength then
    Invalid(Res, 'title', 'must be at most ' + IntToStr(MaxTitleLength) + ' characters')
  else
  begin
    Item := Store(Req).Add(Title);
    Res.SetHeader('Location', '/api/todos/' + IntToStr(Item.Id));
    Res.Json(201, '{"data":' + TodoToJson(Item) + '}');
  end;
end;

procedure TTodoController.Update(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Data: TStringList;
  Id: Integer;
  SetTitle, SetDone, Done: Boolean;
  Title, DoneText: TCString;
  Item: TTodoItem;
begin
  Id := RequireId(Req);
  Data := TStringList.Create;
  try
    ReadBody(Req, Data);
    SetTitle := Data.IndexOfName('title') >= 0;
    SetDone := Data.IndexOfName('done') >= 0;
    Title := Trim(Data.Values['title']);
    DoneText := LowerCase(Data.Values['done']);
  finally
    Data.Free;
  end;
  if not (SetTitle or SetDone) then
    raise EHttpError.Create(400, 'Nothing to update: send title and/or done');
  if SetTitle and (Title = '') then
  begin
    Invalid(Res, 'title', 'must not be empty');
    Exit;
  end;
  if SetTitle and (Length(Title) > MaxTitleLength) then
  begin
    Invalid(Res, 'title', 'must be at most ' + IntToStr(MaxTitleLength) + ' characters');
    Exit;
  end;
  Done := DoneText = 'true';
  if SetDone and not Done and (DoneText <> 'false') then
  begin
    Invalid(Res, 'done', 'must be true or false');
    Exit;
  end;
  if not Store(Req).Update(Id, SetTitle, Title, SetDone, Done, Item) then
    raise EHttpError.Create(404, 'Todo not found');
  Res.Json(200, '{"data":' + TodoToJson(Item) + '}');
end;

procedure TTodoController.Remove(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  if not Store(Req).Remove(RequireId(Req)) then
    raise EHttpError.Create(404, 'Todo not found');
  Res.NoContent;
end;

end.
