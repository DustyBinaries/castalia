unit TodoStore;

(* Todo storage for the example app: an interface (so the container can hand out
  any implementation) and a store that keeps the whole list in memory and
  rewrites a JSON file after every change.

  File format - a JSON array of flat objects, readable with JsonParseFlatArray:
      [
        {"id":1,"title":"Buy milk","done":false,"created_at":"2026-12-03T10:15:00"}
      ]
  Titles are UTF-8 (non-ASCII is written as \uXXXX escapes by JsonStr). *)

interface

uses
  Classes, SysUtils, Contnrs, SyncObjs, Windows,
  CastaliaStrings, CastaliaJson;

type
  ETodoStore = class(Exception);

  TTodoItem = record
    Id: Integer;
    Title: TCString;
    Done: Boolean;
    CreatedAt: TCString;     { local time, yyyy-mm-ddThh:nn:ss }
  end;

  TTodoArray = array of TTodoItem;

  ITodoStore = interface
    ['{5D0C7A9E-61B4-4F6A-8E2D-3C1B9A7F0E21}']
    { Snapshot, ordered by id. Safe to use while other threads change the store. }
    function All: TTodoArray;
    function Find(AId: Integer; out Item: TTodoItem): Boolean;
    function Add(const ATitle: TCString): TTodoItem;
    { Changes only the fields flagged; False if AId does not exist. }
    function Update(AId: Integer; ASetTitle: Boolean; const ATitle: TCString;
      ASetDone: Boolean; ADone: Boolean; out Item: TTodoItem): Boolean;
    function Remove(AId: Integer): Boolean;
  end;

  { Thread-safe: every operation holds one lock, including the file write.
    If writing the file fails the exception propagates (the app answers 500)
    and the in-memory list keeps the change until the next successful save. }
  TJsonFileTodoStore = class(TInterfacedObject, ITodoStore)
  private
    FFileName: string;
    FLock: TCriticalSection;
    FItems: TTodoArray;
    FNextId: Integer;
    procedure Load;
    procedure Save;
    function IndexOf(AId: Integer): Integer;
  public
    { Loads AFileName if it exists. An existing but unparseable file raises
      ETodoStore instead of being overwritten. }
    constructor Create(const AFileName: string);
    destructor Destroy; override;
    function All: TTodoArray;
    function Find(AId: Integer; out Item: TTodoItem): Boolean;
    function Add(const ATitle: TCString): TTodoItem;
    function Update(AId: Integer; ASetTitle: Boolean; const ATitle: TCString;
      ASetDone: Boolean; ADone: Boolean; out Item: TTodoItem): Boolean;
    function Remove(AId: Integer): Boolean;
  end;

function TodoToJson(const AItem: TTodoItem): TCString;

implementation

function BoolJson(AValue: Boolean): string;
begin
  if AValue then Result := 'true' else Result := 'false';
end;

function TodoToJson(const AItem: TTodoItem): TCString;
begin
  Result := '{"id":' + IntToStr(AItem.Id) + ',"title":' + JsonStr(AItem.Title) +
    ',"done":' + BoolJson(AItem.Done) + ',"created_at":' + JsonStr(AItem.CreatedAt) + '}';
end;

constructor TJsonFileTodoStore.Create(const AFileName: string);
begin
  inherited Create;
  FFileName := AFileName;
  FLock := TCriticalSection.Create;
  FNextId := 1;
  Load;
end;

destructor TJsonFileTodoStore.Destroy;
begin
  FLock.Free;
  inherited Destroy;
end;

procedure TJsonFileTodoStore.Load;
var
  FS: TFileStream;
  Raw: TUtf8Bytes;
  Rows: TObjectList;
  Row: TStringList;
  I: Integer;
begin
  if not FileExists(FFileName) then Exit;
  FS := TFileStream.Create(FFileName, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Raw, FS.Size);
    if FS.Size > 0 then
      FS.ReadBuffer(Raw[1], FS.Size);
  finally
    FS.Free;
  end;
  if Copy(Raw, 1, 3) = #$EF#$BB#$BF then
    Delete(Raw, 1, 3);                       { tolerate a UTF-8 BOM }
  if Trim(Raw) = '' then Exit;               { empty file = empty list }

  Rows := TObjectList.Create(True);
  try
    if not JsonParseFlatArray(Utf8ToCStr(Raw), Rows) then
      raise ETodoStore.Create('Cannot parse todo file: ' + FFileName);
    SetLength(FItems, Rows.Count);
    for I := 0 to Rows.Count - 1 do
    begin
      Row := TStringList(Rows[I]);
      FItems[I].Id := StrToIntDef(Row.Values['id'], 0);
      if FItems[I].Id <= 0 then
        raise ETodoStore.Create('Todo without a valid id in ' + FFileName);
      FItems[I].Title := Row.Values['title'];
      FItems[I].Done := LowerCase(Row.Values['done']) = 'true';
      FItems[I].CreatedAt := Row.Values['created_at'];
      if FItems[I].Id >= FNextId then FNextId := FItems[I].Id + 1;
    end;
  finally
    Rows.Free;
  end;
end;

procedure TJsonFileTodoStore.Save;
var
  I: Integer;
  Text, Tmp: string;
  Raw: TUtf8Bytes;
  FS: TFileStream;
begin
  Text := '[';
  for I := 0 to High(FItems) do
  begin
    if I > 0 then Text := Text + ',';
    Text := Text + #13#10 + '  ' + TodoToJson(FItems[I]);
  end;
  Text := Text + #13#10 + ']' + #13#10;
  Raw := CStrToUtf8(Text);

  { write a temp file, then replace the real one, so a crash mid-write
    cannot leave a truncated todo list behind }
  Tmp := FFileName + '.tmp';
  FS := TFileStream.Create(Tmp, fmCreate);
  try
    FS.WriteBuffer(Raw[1], Length(Raw));
  finally
    FS.Free;
  end;
  if not MoveFileEx(PChar(Tmp), PChar(FFileName),
       MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then
    RaiseLastOSError;
end;

function TJsonFileTodoStore.IndexOf(AId: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FItems) do
    if FItems[I].Id = AId then
    begin
      Result := I;
      Exit;
    end;
end;

function TJsonFileTodoStore.All: TTodoArray;
var
  I: Integer;
begin
  FLock.Enter;
  try
    SetLength(Result, Length(FItems));
    for I := 0 to High(FItems) do
      Result[I] := FItems[I];
  finally
    FLock.Leave;
  end;
end;

function TJsonFileTodoStore.Find(AId: Integer; out Item: TTodoItem): Boolean;
var
  I: Integer;
begin
  FLock.Enter;
  try
    I := IndexOf(AId);
    Result := I >= 0;
    if Result then Item := FItems[I];
  finally
    FLock.Leave;
  end;
end;

function TJsonFileTodoStore.Add(const ATitle: TCString): TTodoItem;
begin
  FLock.Enter;
  try
    Result.Id := FNextId;
    Inc(FNextId);
    Result.Title := ATitle;
    Result.Done := False;
    Result.CreatedAt := FormatDateTime('yyyy"-"mm"-"dd"T"hh":"nn":"ss', Now);
    SetLength(FItems, Length(FItems) + 1);
    FItems[High(FItems)] := Result;
    Save;
  finally
    FLock.Leave;
  end;
end;

function TJsonFileTodoStore.Update(AId: Integer; ASetTitle: Boolean;
  const ATitle: TCString; ASetDone: Boolean; ADone: Boolean;
  out Item: TTodoItem): Boolean;
var
  I: Integer;
begin
  FLock.Enter;
  try
    I := IndexOf(AId);
    Result := I >= 0;
    if not Result then Exit;
    if ASetTitle then FItems[I].Title := ATitle;
    if ASetDone then FItems[I].Done := ADone;
    Item := FItems[I];
    Save;
  finally
    FLock.Leave;
  end;
end;

function TJsonFileTodoStore.Remove(AId: Integer): Boolean;
var
  I, J: Integer;
begin
  FLock.Enter;
  try
    I := IndexOf(AId);
    Result := I >= 0;
    if not Result then Exit;
    for J := I to High(FItems) - 1 do
      FItems[J] := FItems[J + 1];
    SetLength(FItems, Length(FItems) - 1);
    Save;
  finally
    FLock.Leave;
  end;
end;

end.
