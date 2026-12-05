unit CastaliaHttp;

{$I Castalia.inc}

interface

uses
  Classes, SysUtils, IdCustomHTTPServer, CastaliaStrings,
  CastaliaContainer, CastaliaCookies;

type
  { Raise from anywhere in a handler to produce a JSON error response. }
  EHttpError = class(Exception)
  private
    FStatus: Integer;
  public
    constructor Create(AStatus: Integer; const AMessage: TCString);
    property Status: Integer read FStatus;
  end;

  { Builds URLs from route names. Implemented by the router and handed to every
    request (Req.Urls) so handlers can generate links without knowing the router. }
  TCastaliaUrlGenerator = class
  public
    { Name/value pairs alternate: UrlFor('users.show', ['id', 42, 'tab', 'posts']).
      Raises ERouteError (CastaliaRouteConstraints) for an unknown route, a missing
      or invalid parameter. Extra pairs become the query string. }
    function UrlFor(const AName: TCString; const AParams: array of const): TCString;
      virtual; abstract;
  end;

  { Base of the per-request session object (see CastaliaSession). It lives here so
    the request can own it without CastaliaHttp depending on the session unit. }
  TCastaliaSessionBase = class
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
    FUrls: TCastaliaUrlGenerator;
    FRouteName: TCString;
    FCookies: TStringList;
    FSession: TCastaliaSessionBase;
    FFormNames, FFormValues: TStringList;
    function GetMethod: TCString;
    function GetPath: TCString;
    function GetBody: TCString;
    procedure SetSession(AValue: TCastaliaSessionBase);
  public
    constructor Create(AInfo: TIdHTTPRequestInfo); overload;
    { Builds a request without Indy (for tests). AHeaders/AQuery are Name=Value lines. }
    constructor Create(const AMethod, APath: TCString; const ABody: TCString = '';
      const AHeaders: TCString = ''; const AQuery: TCString = ''); overload;
    destructor Destroy; override;
    function Header(const AName: TCString): TCString;
    function Query(const AName: TCString; const ADefault: TCString = ''): TCString;
    function Route(const AName: TCString): TCString;
    { A cookie sent by the client (percent-decoded), ADefault if absent. }
    function Cookie(const AName: TCString; const ADefault: TCString = ''): TCString;
    { A cookie written by SetSignedCookie with the same key. False when absent,
      altered, or signed with another key; AValue is then ''. }
    function SignedCookie(const AName, AKey: TCString; out AValue: TCString): Boolean;
    { A field of an application/x-www-form-urlencoded body (percent- and '+'-decoded),
      ADefault if absent or the body is some other content type. The first occurrence
      of a name wins; names are case-sensitive. }
    function Form(const AName: TCString; const ADefault: TCString = ''): TCString;
    { The session of this request, nil unless the session middleware ran. The
      request owns it and frees it. }
    property Session: TCastaliaSessionBase read FSession write SetSession;
    property Method: TCString read GetMethod;
    property Path: TCString read GetPath;
    property Body: TCString read GetBody;
    property RouteParams: TStringList read FRouteParams;
    { Request-scoped services. Set by TCastaliaApp for the duration of the
      request (owned by the app, not the request); nil for bare test requests. }
    property Scope: TCastaliaScope read FScope write FScope;
    { Set by the router for the matched route; '' if the route is unnamed. }
    property RouteName: TCString read FRouteName write FRouteName;
    { Set by the router while dispatching; nil for bare test requests. }
    property Urls: TCastaliaUrlGenerator read FUrls write FUrls;
    { URL of a named route (see TCastaliaRouter.UrlFor). }
    function UrlFor(const AName: TCString; const AParams: array of const): TCString;
  end;

  TCastaliaResponse = class
  private
    FStatus: Integer;
    FBody: TCString;
    FContentType: TCString;
    FHeaders: TStringList;
    FFilePath: string;       { an OS file name (see CStrToFileName), not UTF-8 text }
  public
    constructor Create;
    destructor Destroy; override;
    { Replaces every header of that name. Raises on a CR or LF in the name or value
      (header injection). }
    procedure SetHeader(const AName, AValue: TCString);
    { Appends a header, keeping earlier ones of the same name (Set-Cookie needs it). }
    procedure AddHeader(const AName, AValue: TCString);
    { First response header of that name ('' if absent). }
    function Header(const AName: TCString): TCString;
    { Every value of that header, in the order added; AInto is cleared first. }
    procedure HeaderAll(const AName: TCString; AInto: TStrings);
    { Cookies: see CastaliaCookies for what is validated and the safe defaults. }
    procedure SetCookie(const AName, AValue: TCString; const AOptions: TCookieOptions);
    procedure SetSignedCookie(const AName, AValue, AKey: TCString;
      const AOptions: TCookieOptions);
    { Tells the browser to drop the cookie; AOptions must match how it was set. }
    procedure DeleteCookie(const AName: TCString; const AOptions: TCookieOptions);
    { Streams a file as the body (binary-safe, not loaded into memory). Sets
      status 200 and the content type. If the file cannot be opened when the
      response is written, the client gets a 404 JSON error instead. }
    procedure SendFile(const AFileName: string; const AContentType: TCString);
    procedure Json(AStatus: Integer; const AJson: TCString);
    procedure Error(AStatus: Integer; const AMessage: TCString);
    procedure NoContent;
    { Sends the client elsewhere. 303 (the default) turns a POST into a GET of the new
      place, which is what a form handler wants; use 302/307 only when you know why.
      ALocation is written into a header: CR/LF raise (header injection). It is NOT
      checked for being on this site, so never pass a user-supplied URL (see
      TCastaliaAuth.IntendedUrl for a validated one). }
    procedure Redirect(const ALocation: TCString; AStatus: Integer = 303);
    procedure WriteTo(AInfo: TIdHTTPResponseInfo);
    property Status: Integer read FStatus write FStatus;
    property Body: TCString read FBody write FBody;
    property ContentType: TCString read FContentType write FContentType;
    property FilePath: string read FFilePath;
  end;

{ True when APath is APrefix itself or lies below it ('/admin' covers '/admin' and
  '/admin/users' but not '/administrator'). A prefix of '' or '/' covers every path.
  Case-sensitive, like the router. }
function PathIsUnder(const APath, APrefix: TCString): Boolean;

implementation

uses
  CastaliaJson;

function PathIsUnder(const APath, APrefix: TCString): Boolean;
var
  Prefix: TCString;
begin
  Prefix := APrefix;
  while (Length(Prefix) > 0) and (Prefix[Length(Prefix)] = '/') do
    Delete(Prefix, Length(Prefix), 1);
  if Prefix = '' then
    Result := True
  else
    Result := (APath = Prefix) or (Copy(APath, 1, Length(Prefix) + 1) = Prefix + '/');
end;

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
  FSession.Free;
  FFormValues.Free;
  FFormNames.Free;
  FCookies.Free;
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
    end
    else if FInfo.FormParams <> '' then
      { Indy reads an application/x-www-form-urlencoded body itself, keeps it (still
        percent-encoded) in FormParams and frees PostStream, so the body lives here }
      FBody := Utf8ToCStr(TUtf8Bytes(FInfo.FormParams));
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

function TCastaliaRequest.UrlFor(const AName: TCString;
  const AParams: array of const): TCString;
begin
  if FUrls = nil then
    raise Exception.Create('No URL generator on this request (is it dispatched by a router?)');
  Result := FUrls.UrlFor(AName, AParams);
end;

procedure TCastaliaRequest.SetSession(AValue: TCastaliaSessionBase);
begin
  if AValue = FSession then Exit;
  FSession.Free;
  FSession := AValue;
end;

function TCastaliaRequest.Form(const AName, ADefault: TCString): TCString;
var
  I, P, Amp: Integer;
  Body, Pair: TCString;
begin
  if FFormNames = nil then
  begin
    FFormNames := TStringList.Create;
    FFormValues := TStringList.Create;
    if SameText(Copy(Trim(Header('Content-Type')), 1, 33),
        'application/x-www-form-urlencoded') then
    begin
      Body := GetBody;
      while Body <> '' do
      begin
        Amp := Pos('&', Body);
        if Amp = 0 then Amp := Length(Body) + 1;
        Pair := Copy(Body, 1, Amp - 1);
        Delete(Body, 1, Amp);
        if Pair = '' then Continue;
        P := Pos('=', Pair);
        if P = 0 then P := Length(Pair) + 1;
        { '+' is a space in form encoding; UrlDecode only handles %XX }
        FFormNames.Add(UrlDecode(StringReplace(Copy(Pair, 1, P - 1), '+', ' ',
          [rfReplaceAll])));
        FFormValues.Add(UrlDecode(StringReplace(Copy(Pair, P + 1, MaxInt), '+', ' ',
          [rfReplaceAll])));
      end;
    end;
  end;
  Result := ADefault;
  for I := 0 to FFormNames.Count - 1 do
    if FFormNames[I] = AName then                  { exact case; first one wins }
    begin
      Result := FFormValues[I];
      Exit;
    end;
end;

function TCastaliaRequest.Cookie(const AName, ADefault: TCString): TCString;
begin
  if FCookies = nil then
  begin
    FCookies := TStringList.Create;
    ParseCookieHeader(Header('Cookie'), FCookies);
  end;
  if FCookies.IndexOfName(AName) >= 0 then
    Result := FCookies.Values[AName]
  else
    Result := ADefault;
end;

function TCastaliaRequest.SignedCookie(const AName, AKey: TCString;
  out AValue: TCString): Boolean;
begin
  AValue := '';
  Result := (Cookie(AName, #1) <> #1) and
    VerifyCookieValue(AName, Cookie(AName), AKey, AValue);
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

procedure CheckHeaderText(const AName, AValue: TCString);
begin
  if (AName = '') or (Pos('=', AName) > 0) or (Pos(#13, AName) > 0) or
     (Pos(#10, AName) > 0) or (Pos(#13, AValue) > 0) or (Pos(#10, AValue) > 0) then
    raise Exception.Create('Illegal response header "' + AName + '" (empty name, ''='', CR or LF)');
end;

procedure TCastaliaResponse.SetHeader(const AName, AValue: TCString);
var
  I: Integer;
begin
  CheckHeaderText(AName, AValue);
  for I := FHeaders.Count - 1 downto 0 do
    if SameText(FHeaders.Names[I], AName) then FHeaders.Delete(I);
  FHeaders.Add(AName + '=' + AValue);
end;

procedure TCastaliaResponse.AddHeader(const AName, AValue: TCString);
begin
  CheckHeaderText(AName, AValue);
  FHeaders.Add(AName + '=' + AValue);
end;

function TCastaliaResponse.Header(const AName: TCString): TCString;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to FHeaders.Count - 1 do
    if SameText(FHeaders.Names[I], AName) then
    begin
      Result := Copy(FHeaders[I], Pos('=', FHeaders[I]) + 1, MaxInt);
      Exit;
    end;
end;

procedure TCastaliaResponse.HeaderAll(const AName: TCString; AInto: TStrings);
var
  I: Integer;
begin
  AInto.Clear;
  for I := 0 to FHeaders.Count - 1 do
    if SameText(FHeaders.Names[I], AName) then
      AInto.Add(Copy(FHeaders[I], Pos('=', FHeaders[I]) + 1, MaxInt));
end;

procedure TCastaliaResponse.SetCookie(const AName, AValue: TCString;
  const AOptions: TCookieOptions);
begin
  AddHeader('Set-Cookie', BuildSetCookie(AName, AValue, AOptions));
end;

procedure TCastaliaResponse.SetSignedCookie(const AName, AValue, AKey: TCString;
  const AOptions: TCookieOptions);
begin
  AddHeader('Set-Cookie',
    BuildSetCookie(AName, SignCookieValue(AName, AValue, AKey), AOptions));
end;

procedure TCastaliaResponse.DeleteCookie(const AName: TCString;
  const AOptions: TCookieOptions);
begin
  AddHeader('Set-Cookie', BuildDeleteCookie(AName, AOptions));
end;

procedure TCastaliaResponse.SendFile(const AFileName: string;
  const AContentType: TCString);
begin
  FStatus := 200;
  FContentType := AContentType;
  FBody := '';
  FFilePath := AFileName;
end;

procedure TCastaliaResponse.Json(AStatus: Integer; const AJson: TCString);
begin
  FStatus := AStatus;
  FContentType := 'application/json; charset=utf-8';
  FBody := AJson;
  FFilePath := '';
end;

procedure TCastaliaResponse.Error(AStatus: Integer; const AMessage: TCString);
begin
  Json(AStatus, '{"error":' + JsonStr(AMessage) + '}');
end;

procedure TCastaliaResponse.NoContent;
begin
  FStatus := 204;
  FBody := '';
  FFilePath := '';
end;

procedure TCastaliaResponse.Redirect(const ALocation: TCString; AStatus: Integer);
begin
  if (AStatus < 300) or (AStatus > 399) then
    raise Exception.Create('Redirect needs a 3xx status');
  SetHeader('Location', ALocation);
  FStatus := AStatus;
  FBody := '';
  FFilePath := '';
end;

procedure TCastaliaResponse.WriteTo(AInfo: TIdHTTPResponseInfo);
var
  I: Integer;
  Stream: TMemoryStream;
  FileStream: TFileStream;
  Raw: TUtf8Bytes;
begin
  AInfo.ResponseNo := FStatus;
  AInfo.ContentType := FContentType;
  for I := 0 to FHeaders.Count - 1 do
    AInfo.CustomHeaders.AddValue(FHeaders.Names[I],
      Copy(FHeaders[I], Pos('=', FHeaders[I]) + 1, MaxInt));
  if (FFilePath <> '') and (FStatus = 200) then
  begin
    try
      FileStream := TFileStream.Create(FFilePath, fmOpenRead or fmShareDenyNone);
    except
      on EFOpenError do
      begin
        { file vanished or is locked between the check and now }
        AInfo.ResponseNo := 404;
        AInfo.ContentType := 'application/json; charset=utf-8';
        AInfo.ContentText := '{"error":"File not available"}';
        Exit;
      end;
    end;
    AInfo.ContentStream := FileStream;
    AInfo.FreeContentStream := True;
    AInfo.ContentLength := FileStream.Size;   { so HEAD reports the size GET would send }
  end
  else if (FBody <> '') and (FStatus <> 204) then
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
