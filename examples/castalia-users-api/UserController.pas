unit UserController;

interface

uses
  Classes, SysUtils, Contnrs, SyncObjs,
  CastaliaHttp, CastaliaRouter, CastaliaJson;

type
  TUser = class
  public
    Id: Integer;
    Name: string;
    Email: string;
  end;

  { Demo controller: in-memory store guarded by a lock, because Indy serves
    each connection on its own thread. Swap the store for the data layer later. }
  TUserController = class
  private
    FUsers: TObjectList;
    FNextId: Integer;
    FLock: TCriticalSection;
    function FindIndex(AId: Integer): Integer;               { caller holds lock }
    function EmailTaken(const AEmail: string; AExcludeId: Integer): Boolean; { idem }
    function ToJson(AUser: TUser): string;
    function RequireId(Req: TCastaliaRequest): Integer;
    function ReadInput(Req: TCastaliaRequest; Res: TCastaliaResponse;
      out AName, AEmail: string): Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    procedure RegisterRoutes(ARouter: TCastaliaRouter);
    procedure Index(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Show(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Store(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Update(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Remove(Req: TCastaliaRequest; Res: TCastaliaResponse);
  end;

implementation

constructor TUserController.Create;
var
  U: TUser;
begin
  inherited Create;
  FUsers := TObjectList.Create(True);
  FLock := TCriticalSection.Create;
  FNextId := 1;
  U := TUser.Create;               { seed row }
  U.Id := FNextId;
  Inc(FNextId);
  U.Name := 'Ada Lovelace';
  U.Email := 'ada@example.com';
  FUsers.Add(U);
end;

destructor TUserController.Destroy;
begin
  FLock.Free;
  FUsers.Free;
  inherited Destroy;
end;

procedure TUserController.RegisterRoutes(ARouter: TCastaliaRouter);
begin
  ARouter.Group('/api/users');
  try
    ARouter.Get('', Index);
    ARouter.Get('/:id', Show);
    ARouter.Post('', Store);
    ARouter.Put('/:id', Update);
    ARouter.Delete('/:id', Remove);
  finally
    ARouter.EndGroup;
  end;
end;

function TUserController.FindIndex(AId: Integer): Integer;
begin
  for Result := 0 to FUsers.Count - 1 do
    if TUser(FUsers[Result]).Id = AId then Exit;
  Result := -1;
end;

function TUserController.EmailTaken(const AEmail: string; AExcludeId: Integer): Boolean;
var
  I: Integer;
begin
  Result := True;
  for I := 0 to FUsers.Count - 1 do
    with TUser(FUsers[I]) do
      if (Id <> AExcludeId) and SameText(Email, AEmail) then Exit;
  Result := False;
end;

function TUserController.ToJson(AUser: TUser): string;
begin
  Result := Format('{"id":%d,"name":%s,"email":%s}',
    [AUser.Id, JsonStr(AUser.Name), JsonStr(AUser.Email)]);
end;

function TUserController.RequireId(Req: TCastaliaRequest): Integer;
begin
  Result := StrToIntDef(Req.Route('id'), -1);
  if Result <= 0 then
    raise EHttpError.Create(400, 'Invalid id');
end;

function TUserController.ReadInput(Req: TCastaliaRequest; Res: TCastaliaResponse;
  out AName, AEmail: string): Boolean;
var
  Data: TStringList;
  Fields: string;
begin
  Result := False;
  Data := TStringList.Create;
  try
    if not JsonParseFlat(Req.Body, Data) then
      raise EHttpError.Create(400, 'Body must be a flat JSON object');
    AName := Trim(Data.Values['name']);
    AEmail := Trim(Data.Values['email']);
  finally
    Data.Free;
  end;

  Fields := '';
  if AName = '' then
    Fields := '"name":"is required"';
  if Pos('@', AEmail) < 2 then
  begin
    if Fields <> '' then Fields := Fields + ',';
    Fields := Fields + '"email":"must be a valid address"';
  end;
  if Fields <> '' then
  begin
    Res.Json(422, '{"error":"Validation failed","fields":{' + Fields + '}}');
    Exit;
  end;
  Result := True;
end;

procedure TUserController.Index(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  I, Limit, Offset, Total, Count: Integer;
  Q, Items: string;
  U: TUser;
begin
  Q := LowerCase(Req.Query('q'));
  Limit := StrToIntDef(Req.Query('limit', '20'), 20);
  Offset := StrToIntDef(Req.Query('offset', '0'), 0);
  if Limit < 1 then Limit := 1;
  if Limit > 100 then Limit := 100;
  if Offset < 0 then Offset := 0;

  Items := '';
  Total := 0;
  Count := 0;
  FLock.Enter;
  try
    for I := 0 to FUsers.Count - 1 do
    begin
      U := TUser(FUsers[I]);
      if (Q <> '') and (Pos(Q, LowerCase(U.Name)) = 0) then Continue;
      if (Total >= Offset) and (Count < Limit) then
      begin
        if Count > 0 then Items := Items + ',';
        Items := Items + ToJson(U);
        Inc(Count);
      end;
      Inc(Total);
    end;
  finally
    FLock.Leave;
  end;
  Res.Json(200, Format('{"data":[%s],"meta":{"total":%d,"limit":%d,"offset":%d}}',
    [Items, Total, Limit, Offset]));
end;

procedure TUserController.Show(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Id, Idx: Integer;
  Body: string;
begin
  Id := RequireId(Req);
  FLock.Enter;
  try
    Idx := FindIndex(Id);
    if Idx < 0 then
      raise EHttpError.Create(404, 'User not found');
    Body := ToJson(TUser(FUsers[Idx]));
  finally
    FLock.Leave;
  end;
  Res.Json(200, '{"data":' + Body + '}');
end;

procedure TUserController.Store(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Name, Email, Body: string;
  U: TUser;
  NewId: Integer;
begin
  if not ReadInput(Req, Res, Name, Email) then Exit;
  FLock.Enter;
  try
    if EmailTaken(Email, 0) then
      raise EHttpError.Create(409, 'Email already in use');
    U := TUser.Create;
    U.Id := FNextId;
    Inc(FNextId);
    U.Name := Name;
    U.Email := Email;
    FUsers.Add(U);
    NewId := U.Id;
    Body := ToJson(U);
  finally
    FLock.Leave;
  end;
  Res.SetHeader('Location', '/api/users/' + IntToStr(NewId));
  Res.Json(201, '{"data":' + Body + '}');
end;

procedure TUserController.Update(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Id, Idx: Integer;
  Name, Email, Body: string;
  U: TUser;
begin
  Id := RequireId(Req);
  if not ReadInput(Req, Res, Name, Email) then Exit;
  FLock.Enter;
  try
    Idx := FindIndex(Id);
    if Idx < 0 then
      raise EHttpError.Create(404, 'User not found');
    if EmailTaken(Email, Id) then
      raise EHttpError.Create(409, 'Email already in use');
    U := TUser(FUsers[Idx]);
    U.Name := Name;
    U.Email := Email;
    Body := ToJson(U);
  finally
    FLock.Leave;
  end;
  Res.Json(200, '{"data":' + Body + '}');
end;

procedure TUserController.Remove(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Id, Idx: Integer;
begin
  Id := RequireId(Req);
  FLock.Enter;
  try
    Idx := FindIndex(Id);
    if Idx < 0 then
      raise EHttpError.Create(404, 'User not found');
    FUsers.Delete(Idx);          { OwnsObjects = True frees the TUser }
  finally
    FLock.Leave;
  end;
  Res.NoContent;
end;

end.
