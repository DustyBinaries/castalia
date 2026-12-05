unit CastaliaHttp;

{$I Castalia.inc}

interface

uses
  Classes, SysUtils, IdCustomHTTPServer, CastaliaStrings,
  CastaliaContainer;

type
  { Raise from anywhere in a handler to produce a JSON error response. }
  EHttpError = class(Exception)
  private
    FStatus: Integer;
  public
    constructor Create(AStatus: Integer; const AMessage: TCString);
    property Status: Integer read FStatus;
  end;

  TCastaliaRequest = class
  private
    FInfo: TIdHTTPRequestInfo;
    FRouteParams: TStringList;
    FBody: TCString;
    FBodyLoaded: Boolean;
    { In-memory mode (no Indy): used by unit tests }
    FMemory: Boolean;
    FMethod, FPath: TCString;
    FHeaders, FQuery: TStringList;
    FScope: TCastaliaScope;
    function GetMethod: TCString;
    function GetPath: TCString;
    function GetBody: TCString;
  public
    constructor Create(AInfo: TIdHTTPRequestInfo); overload;
    { Builds a request without Indy (for tests). AHeaders/AQuery are Name=Value lines. }
    constructor Create(const AMethod, APath: TCString; const ABody: TCString = '';
      const AHeaders: TCString = ''; const AQuery: TCString = ''); overload;
    destructor Destroy; override;
    function Header(const AName: TCString): TCString;
    function Query(const AName: TCString; const ADefault: TCString = ''): TCString;
    function Route(const AName: TCString): TCString;
    property Method: TCString read GetMethod;
    property Path: TCString read GetPath;
    property Body: TCString read GetBody;
    property RouteParams: TStringList read FRouteParams;
    { Request-scoped services. Set by TCastaliaApp for the duration of the
      request (owned by the app, not the request); nil for bare test requests. }
    property Scope: TCastaliaScope read FScope write FScope;
  end;

  TCastaliaResponse = class
  private
    FStatus: Integer;
    FBody: TCString;
    FContentType: TCString;
    FHeaders: TStringList;
  public
    constructor Create;
    destructor Destroy; override;
    procedure SetHeader(const AName, AValue: TCString);
    procedure Json(AStatus: Integer; const AJson: TCString);
    procedure Error(AStatus: Integer; const AMessage: TCString);
    procedure NoContent;
    procedure WriteTo(AInfo: TIdHTTPResponseInfo);
    property Status: Integer read FStatus write FStatus;
    property Body: TCString read FBody write FBody;
    property ContentType: TCString read FContentType write FContentType;
  end;

implementation

uses
  CastaliaJson;

{ EHttpError }

constructor EHttpError.Create(AStatus: Integer; const AMessage: TCString);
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
  AQuery: TCString);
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

function TCastaliaRequest.GetMethod: TCString;
begin
  if FMemory then
    Result := FMethod
  else
    Result := UpperCase(FInfo.Command);
end;

function TCastaliaRequest.GetPath: TCString;
begin
  if FMemory then
    Result := FPath
  else
    Result := FInfo.Document;
end;

function TCastaliaRequest.GetBody: TCString;
var
  Raw: TUtf8Bytes;
begin
  if not FBodyLoaded then
  begin
    FBodyLoaded := True;
    if Assigned(FInfo.PostStream) and (FInfo.PostStream.Size > 0) then
    begin
      { read raw bytes, then decode UTF-8 -> TCString at the edge }
      FInfo.PostStream.Position := 0;
      SetLength(Raw, FInfo.PostStream.Size);
      FInfo.PostStream.ReadBuffer(Raw[1], Length(Raw));
      FBody := Utf8ToCStr(Raw);
    end;
  end;
  Result := FBody;
end;

function TCastaliaRequest.Header(const AName: TCString): TCString;
begin
  if FMemory then
    Result := FHeaders.Values[AName]
  else
    Result := FInfo.RawHeaders.Values[AName];
end;

function TCastaliaRequest.Query(const AName, ADefault: TCString): TCString;
begin
  if FMemory then
    Result := FQuery.Values[AName]
  else
    Result := FInfo.Params.Values[AName];
  if Result = '' then
    Result := ADefault;
end;

function TCastaliaRequest.Route(const AName: TCString): TCString;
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

procedure TCastaliaResponse.SetHeader(const AName, AValue: TCString);
begin
  FHeaders.Values[AName] := AValue;
end;

procedure TCastaliaResponse.Json(AStatus: Integer; const AJson: TCString);
begin
  FStatus := AStatus;
  FContentType := 'application/json; charset=utf-8';
  FBody := AJson;
end;

procedure TCastaliaResponse.Error(AStatus: Integer; const AMessage: TCString);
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
  Raw: TUtf8Bytes;
begin
  AInfo.ResponseNo := FStatus;
  AInfo.ContentType := FContentType;
  for I := 0 to FHeaders.Count - 1 do
    AInfo.CustomHeaders.AddValue(FHeaders.Names[I], FHeaders.Values[FHeaders.Names[I]]);
  if (FBody <> '') and (FStatus <> 204) then
  begin
    { raw UTF-8 bytes - avoids any Ansi/Unicode re-encoding by Indy }
    Raw := CStrToUtf8(FBody);
    Stream := TMemoryStream.Create;
    Stream.WriteBuffer(Raw[1], Length(Raw));
    Stream.Position := 0;
    AInfo.ContentStream := Stream;
    AInfo.FreeContentStream := True;
  end;
end;

end.
