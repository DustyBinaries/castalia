unit CastaliaHttp;

{$I Castalia.inc}

interface

uses
  Classes, SysUtils, Contnrs, IdCustomHTTPServer, CastaliaStrings,
  CastaliaContainer, CastaliaCookies, CastaliaMultipart;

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
    FRequestId: TCString;
    FIsSecure: Boolean;
    FUrls: TCastaliaUrlGenerator;
    FRouteName: TCString;
    FCookies: TStringList;
    FSession: TCastaliaSessionBase;
    FFormNames, FFormValues: TStringList;
    FRaw: TUtf8Bytes;
    FRawLoaded: Boolean;
    FParts: TObjectList;          { TMultipartPart, owned: the parsed multipart body }
    FJsonFields: TStringList;
    FJsonState: Integer;          { 0 = not tried, 1 = parsed, 2 = not flat JSON }
    function GetMethod: TCString;
    function GetPath: TCString;
    function GetBody: TCString;
    function GetRawBody: TUtf8Bytes;
    procedure SetSession(AValue: TCastaliaSessionBase);
    procedure LoadMultipart;
    function JsonField(const AName: TCString; out AValue: TCString): Boolean;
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
    { The media type of the body, lower-cased and without parameters
      ('application/json'), '' if the request has none. }
    function ContentType: TCString;
    { True for application/json and +json types. }
    function IsJson: Boolean;
    { True when the client prefers an HTML page to JSON: its Accept header lists
      text/html and does not list application/json before it. A browser navigation
      does; curl ("*/*") and fetch/XHR code asking for JSON do not. }
    function WantsHtml: Boolean;
    { A request value by name, wherever it came in: a field of a flat JSON body (when
      the content type is JSON), else a form field (urlencoded or multipart), else the
      query string. ADefault if none has it. Sending a JSON body that is not a flat
      object is a 400 (EHttpError) the first time this is asked. }
    function Input(const AName: TCString; const ADefault: TCString = ''): TCString;
    { Uploaded files of a multipart/form-data body (the form must use
      enctype="multipart/form-data"). Nil / 0 when there are none or the body is some
      other type. A malformed multipart body is a 400 and too many parts a 413
      (EHttpError, raised by the first call). The files live in memory until the
      request ends; their size is bounded by TCastaliaApp.MaxBodyBytes. See
      CastaliaMultipart for what to trust (nothing the client names). }
    function UploadedFile(const AFieldName: TCString): TUploadedFile;
    function UploadCount: Integer;
    function UploadAt(AIndex: Integer): TUploadedFile;
    { The session of this request, nil unless the session middleware ran. The
      request owns it and frees it. }
    property Session: TCastaliaSessionBase read FSession write SetSession;
    property Method: TCString read GetMethod;
    property Path: TCString read GetPath;
    property Body: TCString read GetBody;
    { The body bytes exactly as received (binary-safe). }
    property RawBody: TUtf8Bytes read GetRawBody;
    property RouteParams: TStringList read FRouteParams;
    { Request-scoped services. Set by TCastaliaApp for the duration of the
      request (owned by the app, not the request); nil for bare test requests. }
    property Scope: TCastaliaScope read FScope write FScope;
    { Set by TCastaliaApp.Handle: the client's X-Request-Id when it is short and plain,
      else a random one; also sent back as X-Request-Id and put in the logs. }
    property RequestId: TCString read FRequestId write FRequestId;
    { True when the request came over TLS (set by TCastaliaApp when EnableTls was used;
      behind a proxy that ends TLS it stays False: decide from your own header then). }
    property IsSecure: Boolean read FIsSecure write FIsSecure;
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
    FRaw: TUtf8Bytes;        { binary body, used instead of FBody when FHasRaw }
    FHasRaw: Boolean;
    FErrorMessage: TCString;
    procedure ResetPayload;
    procedure SetBody(const AValue: TCString);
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
    { SendFile that makes the browser save the file instead of showing it
      (Content-Disposition: attachment). ADownloadName is the name offered to the
      user; it is cleaned (no path, quotes or control characters) and sent both as
      a plain ASCII fallback and as UTF-8 (RFC 6266). X-Content-Type-Options: nosniff
      is added. Pass AContentType '' for application/octet-stream. }
    procedure Download(const AFileName: string; const ADownloadName: TCString;
      const AContentType: TCString = '');
    { Sets a binary body (not text: nothing is re-encoded). AContentType '' keeps the
      current content type. }
    procedure SetBodyBytes(const ABytes: TUtf8Bytes; const AContentType: TCString = '');
    { The body as bytes: what SetBodyBytes stored, else Body as UTF-8. Empty for a
      file response. }
    function BodyBytes: TUtf8Bytes;
    { An HTML or plain-text response (UTF-8). }
    procedure Html(AStatus: Integer; const AHtml: TCString);
    procedure Text(AStatus: Integer; const AText: TCString);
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
    property Body: TCString read FBody write SetBody;
    property ContentType: TCString read FContentType write FContentType;
    property FilePath: string read FFilePath;
    { The message of the last Error call that is still the response ('' once anything
      else replaced it): lets the app swap its JSON error for an error page. }
    property ErrorMessage: TCString read FErrorMessage;
  end;

{ The standard reason phrase of an HTTP status ('Not Found' for 404); 'Error' for
  one that has none here. }
function HttpStatusText(AStatus: Integer): TCString;

{ True when APath is APrefix itself or lies below it ('/admin' covers '/admin' and
  '/admin/users' but not '/administrator'). A prefix of '' or '/' covers every path.
  Case-sensitive, like the router. }
function PathIsUnder(const APath, APrefix: TCString): Boolean;

implementation

uses
  CastaliaJson;

function HttpStatusText(AStatus: Integer): TCString;
begin
  case AStatus of
    200: Result := 'OK';
    201: Result := 'Created';
    204: Result := 'No Content';
    301: Result := 'Moved Permanently';
    302: Result := 'Found';
    303: Result := 'See Other';
    304: Result := 'Not Modified';
    307: Result := 'Temporary Redirect';
    400: Result := 'Bad Request';
    401: Result := 'Unauthorized';
    403: Result := 'Forbidden';
    404: Result := 'Not Found';
    405: Result := 'Method Not Allowed';
    408: Result := 'Request Timeout';
    409: Result := 'Conflict';
    410: Result := 'Gone';
    411: Result := 'Length Required';
    413: Result := 'Payload Too Large';
    415: Result := 'Unsupported Media Type';
    422: Result := 'Unprocessable Content';
    429: Result := 'Too Many Requests';
    500: Result := 'Internal Server Error';
    501: Result := 'Not Implemented';
    502: Result := 'Bad Gateway';
    503: Result := 'Service Unavailable';
    504: Result := 'Gateway Timeout';
  else
    Result := 'Error';
  end;
end;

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
  FJsonFields.Free;
  FParts.Free;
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

function TCastaliaRequest.GetRawBody: TUtf8Bytes;
begin
  if not FRawLoaded then
  begin
    FRawLoaded := True;
    if FMemory then
      FRaw := CStrToUtf8(FBody)
    else if Assigned(FInfo.PostStream) and (FInfo.PostStream.Size > 0) then
    begin
      FInfo.PostStream.Position := 0;
      SetLength(FRaw, FInfo.PostStream.Size);
      FInfo.PostStream.ReadBuffer(FRaw[1], Length(FRaw));
    end
    else if FInfo.FormParams <> '' then
      { Indy reads an application/x-www-form-urlencoded body itself, keeps it (still
        percent-encoded) in FormParams and frees PostStream, so the body lives here }
      FRaw := TUtf8Bytes(FInfo.FormParams);
  end;
  Result := FRaw;
end;

function TCastaliaRequest.GetBody: TCString;
begin
  if not FBodyLoaded then
  begin
    FBodyLoaded := True;
    { read raw bytes, then decode UTF-8 -> TCString at the edge }
    FBody := Utf8ToCStr(GetRawBody);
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
    if ContentType = 'multipart/form-data' then
    begin
      LoadMultipart;
      for I := 0 to FParts.Count - 1 do
        if not TMultipartPart(FParts[I]).IsFile then
        begin
          FFormNames.Add(TMultipartPart(FParts[I]).FieldName);
          FFormValues.Add(TMultipartPart(FParts[I]).Text);
        end;
    end
    else if ContentType = 'application/x-www-form-urlencoded' then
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

function TCastaliaRequest.ContentType: TCString;
var
  P: Integer;
begin
  Result := LowerCase(Trim(Header('Content-Type')));
  P := Pos(';', Result);
  if P > 0 then
    Result := Trim(Copy(Result, 1, P - 1));
end;

function TCastaliaRequest.IsJson: Boolean;
var
  T: TCString;
begin
  T := ContentType;
  Result := (T = 'application/json') or
    ((Length(T) > 5) and (Copy(T, Length(T) - 4, 5) = '+json'));
end;

function TCastaliaRequest.WantsHtml: Boolean;
var
  A: TCString;
  H, J: Integer;
begin
  A := LowerCase(Header('Accept'));
  H := Pos('text/html', A);
  J := Pos('application/json', A);
  Result := (H > 0) and ((J = 0) or (J > H));
end;

procedure TCastaliaRequest.LoadMultipart;
var
  Boundary: TCString;
begin
  if FParts <> nil then Exit;
  FParts := TObjectList.Create(True);
  Boundary := MultipartBoundary(Header('Content-Type'));
  if Boundary = '' then
    raise EHttpError.Create(400, 'Multipart body has no boundary');
  try
    ParseMultipart(GetRawBody, Boundary, FParts);
  except
    on E: EMultipartTooMany do
      raise EHttpError.Create(413, 'Too many form parts');
    on E: EMultipartError do
      raise EHttpError.Create(400, 'Malformed multipart body: ' + E.Message);
  end;
end;

function TCastaliaRequest.UploadedFile(const AFieldName: TCString): TUploadedFile;
var
  I: Integer;
begin
  Result := nil;
  if ContentType <> 'multipart/form-data' then Exit;
  LoadMultipart;
  for I := 0 to FParts.Count - 1 do
    if TMultipartPart(FParts[I]).IsFile and
       (TMultipartPart(FParts[I]).FieldName = AFieldName) then
    begin
      Result := TMultipartPart(FParts[I]);
      Exit;
    end;
end;

function TCastaliaRequest.UploadCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  if ContentType <> 'multipart/form-data' then Exit;
  LoadMultipart;
  for I := 0 to FParts.Count - 1 do
    if TMultipartPart(FParts[I]).IsFile then
      Inc(Result);
end;

function TCastaliaRequest.UploadAt(AIndex: Integer): TUploadedFile;
var
  I, N: Integer;
begin
  Result := nil;
  if ContentType <> 'multipart/form-data' then Exit;
  LoadMultipart;
  N := 0;
  for I := 0 to FParts.Count - 1 do
    if TMultipartPart(FParts[I]).IsFile then
    begin
      if N = AIndex then
      begin
        Result := TMultipartPart(FParts[I]);
        Exit;
      end;
      Inc(N);
    end;
end;

function TCastaliaRequest.JsonField(const AName: TCString; out AValue: TCString): Boolean;
begin
  if FJsonState = 0 then
  begin
    FJsonFields := TStringList.Create;
    if Trim(GetBody) = '' then
      FJsonState := 1                      { no body: no fields }
    else if JsonParseFlat(GetBody, FJsonFields) then
      FJsonState := 1
    else
      FJsonState := 2;
  end;
  if FJsonState = 2 then
    raise EHttpError.Create(400, 'Request body is not a flat JSON object');
  Result := FJsonFields.IndexOfName(AName) >= 0;
  if Result then
    AValue := FJsonFields.Values[AName]
  else
    AValue := '';
end;

function TCastaliaRequest.Input(const AName, ADefault: TCString): TCString;
var
  V: TCString;
begin
  if IsJson then
  begin
    if JsonField(AName, V) then
    begin
      Result := V;
      Exit;
    end;
  end
  else
  begin
    Result := Form(AName, #1);
    if Result <> #1 then Exit;
  end;
  Result := Query(AName, ADefault);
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

procedure TCastaliaResponse.ResetPayload;
begin
  FBody := '';
  FFilePath := '';
  FRaw := '';
  FHasRaw := False;
  FErrorMessage := '';
end;

{ The text setters below take a copy of their argument before ResetPayload: a caller
  may pass Res.Body or Res.ErrorMessage itself (a const string parameter aliases the
  field), and ResetPayload clears those fields. }

procedure TCastaliaResponse.SetBody(const AValue: TCString);
var
  Keep: TCString;
begin
  Keep := AValue;
  ResetPayload;
  FBody := Keep;
end;

procedure TCastaliaResponse.SendFile(const AFileName: string;
  const AContentType: TCString);
begin
  ResetPayload;
  FStatus := 200;
  FContentType := AContentType;
  FFilePath := AFileName;
end;

{ A name safe to put in a Content-Disposition header: no path, no control
  characters, quotes, backslashes or semicolons. }
function CleanDownloadName(const AName: TCString): TCString;
var
  I: Integer;
  S: TCString;
begin
  S := AName;
  for I := Length(S) downto 1 do
    if S[I] in ['/', '\'] then
    begin
      S := Copy(S, I + 1, MaxInt);
      Break;
    end;
  Result := '';
  for I := 1 to Length(S) do
    if (Ord(S[I]) >= 32) and (Ord(S[I]) <> 127) and not (S[I] in ['"', ';', '%']) then
      Result := Result + S[I];
  Result := Trim(Result);
  if Result = '' then Result := 'download';
end;

procedure TCastaliaResponse.Download(const AFileName: string;
  const ADownloadName: TCString; const AContentType: TCString);
var
  Clean, Fallback: TCString;
  I: Integer;
begin
  if AContentType = '' then
    SendFile(AFileName, 'application/octet-stream')
  else
    SendFile(AFileName, AContentType);
  Clean := CleanDownloadName(ADownloadName);
  Fallback := '';
  for I := 1 to Length(Clean) do
    if (Ord(Clean[I]) < 128) then
      Fallback := Fallback + Clean[I]
    else if (Fallback = '') or (Fallback[Length(Fallback)] <> '_') then
      Fallback := Fallback + '_';
  SetHeader('Content-Disposition', 'attachment; filename="' + Fallback +
    '"; filename*=UTF-8' + #39#39 + UrlEncode(Clean));
  SetHeader('X-Content-Type-Options', 'nosniff');
end;

procedure TCastaliaResponse.SetBodyBytes(const ABytes: TUtf8Bytes;
  const AContentType: TCString);
begin
  ResetPayload;
  FRaw := ABytes;
  FHasRaw := True;
  if AContentType <> '' then
    FContentType := AContentType;
end;

function TCastaliaResponse.BodyBytes: TUtf8Bytes;
begin
  if FHasRaw then
    Result := FRaw
  else
    Result := CStrToUtf8(FBody);
end;

procedure TCastaliaResponse.Html(AStatus: Integer; const AHtml: TCString);
var
  Keep: TCString;
begin
  Keep := AHtml;
  ResetPayload;
  FStatus := AStatus;
  FContentType := 'text/html; charset=utf-8';
  FBody := Keep;
end;

procedure TCastaliaResponse.Text(AStatus: Integer; const AText: TCString);
var
  Keep: TCString;
begin
  Keep := AText;
  ResetPayload;
  FStatus := AStatus;
  FContentType := 'text/plain; charset=utf-8';
  FBody := Keep;
end;

procedure TCastaliaResponse.Json(AStatus: Integer; const AJson: TCString);
var
  Keep: TCString;
begin
  Keep := AJson;
  ResetPayload;
  FStatus := AStatus;
  FContentType := 'application/json; charset=utf-8';
  FBody := Keep;
end;

procedure TCastaliaResponse.Error(AStatus: Integer; const AMessage: TCString);
var
  Keep: TCString;
begin
  Keep := AMessage;
  Json(AStatus, '{"error":' + JsonStr(Keep) + '}');
  FErrorMessage := Keep;
end;

procedure TCastaliaResponse.NoContent;
begin
  ResetPayload;
  FStatus := 204;
end;

procedure TCastaliaResponse.Redirect(const ALocation: TCString; AStatus: Integer);
begin
  if (AStatus < 300) or (AStatus > 399) then
    raise Exception.Create('Redirect needs a 3xx status');
  SetHeader('Location', ALocation);
  ResetPayload;
  FStatus := AStatus;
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
  else if (BodyBytes <> '') and (FStatus <> 204) then
  begin
    { raw UTF-8 bytes - avoids any Ansi/Unicode re-encoding by Indy }
    Raw := BodyBytes;
    Stream := TMemoryStream.Create;
    Stream.WriteBuffer(Raw[1], Length(Raw));
    Stream.Position := 0;
    AInfo.ContentStream := Stream;
    AInfo.FreeContentStream := True;
  end;
end;

end.
