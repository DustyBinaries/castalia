unit CastaliaHttp;

{$I Castalia.inc}

interface

uses
  Classes, SysUtils, IdCustomHTTPServer;

type
  { Raise from anywhere in a handler to produce a JSON error response. }
  EHttpError = class(Exception)
  private
    FStatus: Integer;
  public
    constructor Create(AStatus: Integer; const AMessage: string);
    property Status: Integer read FStatus;
  end;

  TCastaliaRequest = class
  private
    FInfo: TIdHTTPRequestInfo;
    FRouteParams: TStringList;
    FBody: string;
    FBodyLoaded: Boolean;
    { In-memory mode (no Indy): used by unit tests }
    FMemory: Boolean;
    FMethod, FPath: string;
    FHeaders, FQuery: TStringList;
    function GetMethod: string;
    function GetPath: string;
    function GetBody: string;
  public
    constructor Create(AInfo: TIdHTTPRequestInfo); overload;
    { Builds a request without Indy (for tests). AHeaders/AQuery are Name=Value lines. }
    constructor Create(const AMethod, APath: string; const ABody: string = '';
      const AHeaders: string = ''; const AQuery: string = ''); overload;
    destructor Destroy; override;
    function Header(const AName: string): string;
    function Query(const AName: string; const ADefault: string = ''): string;
    function Route(const AName: string): string;
    property Method: string read GetMethod;
    property Path: string read GetPath;
    property Body: string read GetBody;
    property RouteParams: TStringList read FRouteParams;
  end;

  TCastaliaResponse = class
  private
    FStatus: Integer;
    FBody: string;
    FContentType: string;
    FHeaders: TStringList;
  public
    constructor Create;
    destructor Destroy; override;
    procedure SetHeader(const AName, AValue: string);
    procedure Json(AStatus: Integer; const AJson: string);
    procedure Error(AStatus: Integer; const AMessage: string);
    procedure NoContent;
    procedure WriteTo(AInfo: TIdHTTPResponseInfo);
    property Status: Integer read FStatus write FStatus;
    property Body: string read FBody write FBody;
    property ContentType: string read FContentType write FContentType;
  end;

implementation

uses
  CastaliaJson;

{ EHttpError }

constructor EHttpError.Create(AStatus: Integer; const AMessage: string);
begin
  inherited Create(AMessage);
  FStatus := AStatus;
end;

{ TCastaliaRequest }

constructor TCastaliaRequest.Create(AInfo: TIdHTTPRequestInfo);
begin
  inherited Create;
  FInfo := AInfo;
  FRouteParams := TStringList.Create;
end;

constructor TCastaliaRequest.Create(const AMethod, APath, ABody, AHeaders,
  AQuery: string);
begin
  inherited Create;
  FMemory := True;
  FMethod := UpperCase(AMethod);
  FPath := APath;
  FBody := ABody;
  FBodyLoaded := True;
  FRouteParams := TStringList.Create;
  FHeaders := TStringList.Create;
  FHeaders.Text := StringReplace(AHeaders, '|', #13#10, [rfReplaceAll]);
  FQuery := TStringList.Create;
  FQuery.Text := StringReplace(AQuery, '|', #13#10, [rfReplaceAll]);
end;

destructor TCastaliaRequest.Destroy;
begin
  FHeaders.Free;
  FQuery.Free;
  FRouteParams.Free;
  inherited Destroy;
end;

function TCastaliaRequest.GetMethod: string;
begin
  if FMemory then
    Result := FMethod
  else
    Result := UpperCase(FInfo.Command);
end;

function TCastaliaRequest.GetPath: string;
begin
  if FMemory then
    Result := FPath
  else
    Result := FInfo.Document;
end;

function TCastaliaRequest.GetBody: string;
begin
  if not FBodyLoaded then
  begin
    FBodyLoaded := True;
    if Assigned(FInfo.PostStream) and (FInfo.PostStream.Size > 0) then
    begin
      FInfo.PostStream.Position := 0;
      SetLength(FBody, FInfo.PostStream.Size);
      FInfo.PostStream.ReadBuffer(FBody[1], Length(FBody));
    end;
  end;
  Result := FBody;
end;

function TCastaliaRequest.Header(const AName: string): string;
begin
  if FMemory then
    Result := FHeaders.Values[AName]
  else
    Result := FInfo.RawHeaders.Values[AName];
end;

function TCastaliaRequest.Query(const AName, ADefault: string): string;
begin
  if FMemory then
    Result := FQuery.Values[AName]
  else
    Result := FInfo.Params.Values[AName];
  if Result = '' then
    Result := ADefault;
end;

function TCastaliaRequest.Route(const AName: string): string;
begin
  Result := FRouteParams.Values[AName];
end;

{ TCastaliaResponse }

constructor TCastaliaResponse.Create;
begin
  inherited Create;
  FStatus := 200;
  FContentType := 'application/json; charset=utf-8';
  FHeaders := TStringList.Create;
end;

destructor TCastaliaResponse.Destroy;
begin
  FHeaders.Free;
  inherited Destroy;
end;

procedure TCastaliaResponse.SetHeader(const AName, AValue: string);
begin
  FHeaders.Values[AName] := AValue;
end;

procedure TCastaliaResponse.Json(AStatus: Integer; const AJson: string);
begin
  FStatus := AStatus;
  FContentType := 'application/json; charset=utf-8';
  FBody := AJson;
end;

procedure TCastaliaResponse.Error(AStatus: Integer; const AMessage: string);
begin
  Json(AStatus, '{"error":' + JsonStr(AMessage) + '}');
end;

procedure TCastaliaResponse.NoContent;
begin
  FStatus := 204;
  FBody := '';
end;

procedure TCastaliaResponse.WriteTo(AInfo: TIdHTTPResponseInfo);
var
  I: Integer;
  Stream: TMemoryStream;
begin
  AInfo.ResponseNo := FStatus;
  AInfo.ContentType := FContentType;
  for I := 0 to FHeaders.Count - 1 do
    AInfo.CustomHeaders.AddValue(FHeaders.Names[I], FHeaders.Values[FHeaders.Names[I]]);
  if (FBody <> '') and (FStatus <> 204) then
  begin
    { raw bytes (UTF-8 by convention) - avoids any Ansi/Unicode re-encoding by Indy }
    Stream := TMemoryStream.Create;
    Stream.WriteBuffer(FBody[1], Length(FBody));
    Stream.Position := 0;
    AInfo.ContentStream := Stream;
    AInfo.FreeContentStream := True;
  end;
end;

end.
