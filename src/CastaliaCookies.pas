unit CastaliaCookies;

{$I Castalia.inc}

{ Cookie parsing, Set-Cookie building and signed values (ROADMAP phase 6).

      Res.SetCookie('theme', 'dark', DefaultCookieOptions);
      Theme := Req.Cookie('theme', 'light');

      Res.SetSignedCookie('uid', '42', Key, Opts);          // tamper-proof, not secret
      if Req.SignedCookie('uid', Key, Uid) then ...

  Safe by default
    - DefaultCookieOptions is HttpOnly, SameSite=Lax, Path=/. Secure is OFF because
      development usually runs on plain http: switch it on when you serve https.
    - Values are percent-encoded (UTF-8) on the way out and decoded on the way in, so
      a value can hold ';', ',', spaces, quotes or non-ASCII text and can never break
      out of the header. Names, paths and domains are validated instead (ECookieError
      on a CR, LF, ';' or other illegal character: that would be header injection).
    - SameSite=None requires Secure. The "__Host-" prefix requires Secure, Path=/ and
      no Domain; "__Secure-" requires Secure. These are rules browsers enforce, and
      they are enforced here too so a mistake fails in development.
    - Signed values are  value.signature  where the signature is HMAC-SHA256 over the
      cookie NAME and value, so a signed cookie cannot be replayed under another name.
      Signing proves the server wrote it; it does NOT hide it: do not put secrets in
      a cookie value. The key must be at least 16 bytes; use 32+ random bytes.
    - On a request, if a name appears twice the FIRST occurrence wins. }

interface

uses
  Classes, SysUtils, CastaliaStrings, CastaliaCrypto;

type
  ECookieError = class(Exception);

  TSameSite = (ssLax, ssStrict, ssNone, ssUnset);

  TCookieOptions = record
    Path: TCString;           { '' omits the attribute }
    Domain: TCString;         { '' = host-only cookie (the safer choice) }
    MaxAge: Integer;          { seconds; < 0 = a session cookie (no Max-Age) }
    Secure: Boolean;
    HttpOnly: Boolean;
    SameSite: TSameSite;
  end;

{ Path '/', session cookie, HttpOnly, SameSite=Lax, not Secure. }
function DefaultCookieOptions: TCookieOptions;

{ The value of a Set-Cookie header. Raises ECookieError for an invalid name, path or
  domain, or an option combination browsers reject. }
function BuildSetCookie(const AName, AValue: TCString;
  const AOptions: TCookieOptions): TCString;

{ A Set-Cookie header that removes the cookie. AOptions must carry the same Path and
  Domain the cookie was set with. }
function BuildDeleteCookie(const AName: TCString;
  const AOptions: TCookieOptions): TCString;

{ Parses a Cookie request header ('a=b; c=d') into Name=Value lines. Values are
  percent-decoded; the first occurrence of a name wins; malformed pieces are skipped.
  AInto is cleared first. }
procedure ParseCookieHeader(const AHeader: TCString; AInto: TStringList);

{ value + '.' + hex(HMAC-SHA256(key, name + '=' + value)). The value is NOT encoded
  here (SetSignedCookie encodes the whole result). }
function SignCookieValue(const AName, AValue, AKey: TCString): TCString;

{ Checks and strips the signature. False for any unsigned, altered or wrongly keyed
  value. }
function VerifyCookieValue(const AName, ASigned, AKey: TCString;
  out AValue: TCString): Boolean;

function IsValidCookieName(const AName: TCString): Boolean;

const
  MinCookieKeyLength = 16;

implementation

function DefaultCookieOptions: TCookieOptions;
begin
  Result.Path := '/';
  Result.Domain := '';
  Result.MaxAge := -1;
  Result.Secure := False;
  Result.HttpOnly := True;
  Result.SameSite := ssLax;
end;

function IsValidCookieName(const AName: TCString): Boolean;
var
  I: Integer;
begin
  Result := AName <> '';
  if not Result then Exit;
  for I := 1 to Length(AName) do
    { RFC 6265 token: visible ASCII except separators }
    if (Ord(AName[I]) <= 32) or (Ord(AName[I]) >= 127) or
       (AName[I] in ['(', ')', '<', '>', '@', ',', ';', ':', '\', '"', '/', '[', ']',
                     '?', '=', '{', '}']) then
    begin
      Result := False;
      Exit;
    end;
end;

{ attribute values: printable ASCII, no ';' ',' or space }
function IsSafeAttribute(const S: TCString): Boolean;
var
  I: Integer;
begin
  Result := True;
  for I := 1 to Length(S) do
    if (Ord(S[I]) <= 32) or (Ord(S[I]) >= 127) or (S[I] in [';', ',']) then
    begin
      Result := False;
      Exit;
    end;
end;

function StartsWith(const AText, APrefix: string): Boolean;
begin
  Result := Copy(AText, 1, Length(APrefix)) = APrefix;
end;

procedure ValidateOptions(const AName: TCString; const AOptions: TCookieOptions);
begin
  if not IsValidCookieName(AName) then
    raise ECookieError.Create('Invalid cookie name "' + AName + '"');
  if not IsSafeAttribute(AOptions.Path) then
    raise ECookieError.Create('Invalid cookie path');
  if not IsSafeAttribute(AOptions.Domain) then
    raise ECookieError.Create('Invalid cookie domain');
  if (AOptions.SameSite = ssNone) and not AOptions.Secure then
    raise ECookieError.Create('SameSite=None requires Secure');
  if StartsWith(AName, '__Host-') then
  begin
    if not AOptions.Secure then
      raise ECookieError.Create('A __Host- cookie must be Secure');
    if AOptions.Path <> '/' then
      raise ECookieError.Create('A __Host- cookie must have Path=/');
    if AOptions.Domain <> '' then
      raise ECookieError.Create('A __Host- cookie must not have a Domain');
  end
  else if StartsWith(AName, '__Secure-') and not AOptions.Secure then
    raise ECookieError.Create('A __Secure- cookie must be Secure');
end;

function Attributes(const AOptions: TCookieOptions): TCString;
begin
  Result := '';
  if AOptions.Path <> '' then Result := Result + '; Path=' + AOptions.Path;
  if AOptions.Domain <> '' then Result := Result + '; Domain=' + AOptions.Domain;
  if AOptions.Secure then Result := Result + '; Secure';
  if AOptions.HttpOnly then Result := Result + '; HttpOnly';
  case AOptions.SameSite of
    ssLax: Result := Result + '; SameSite=Lax';
    ssStrict: Result := Result + '; SameSite=Strict';
    ssNone: Result := Result + '; SameSite=None';
  end;
end;

function BuildSetCookie(const AName, AValue: TCString;
  const AOptions: TCookieOptions): TCString;
begin
  ValidateOptions(AName, AOptions);
  Result := AName + '=' + UrlEncode(AValue);
  if AOptions.MaxAge >= 0 then
    Result := Result + '; Max-Age=' + IntToStr(AOptions.MaxAge);
  Result := Result + Attributes(AOptions);
end;

function BuildDeleteCookie(const AName: TCString;
  const AOptions: TCookieOptions): TCString;
begin
  ValidateOptions(AName, AOptions);
  { Max-Age=0 for current browsers, a past Expires for old ones }
  Result := AName + '=; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT' +
    Attributes(AOptions);
end;

procedure ParseCookieHeader(const AHeader: TCString; AInto: TStringList);
var
  Rest, Piece, Name: string;
  P, Eq: Integer;
begin
  AInto.Clear;
  Rest := AHeader;
  while Rest <> '' do
  begin
    P := Pos(';', Rest);
    if P = 0 then
    begin
      Piece := Rest;
      Rest := '';
    end
    else
    begin
      Piece := Copy(Rest, 1, P - 1);
      Delete(Rest, 1, P);
    end;
    Piece := Trim(Piece);
    Eq := Pos('=', Piece);
    if Eq < 2 then Continue;                    { no name, or no '=' }
    Name := Trim(Copy(Piece, 1, Eq - 1));
    if not IsValidCookieName(Name) then Continue;
    if AInto.IndexOfName(Name) >= 0 then Continue;       { first one wins }
    { a quoted value (RFC 6265 allows DQUOTEs around it) loses its quotes }
    Piece := Trim(Copy(Piece, Eq + 1, MaxInt));
    if (Length(Piece) >= 2) and (Piece[1] = '"') and (Piece[Length(Piece)] = '"') then
      Piece := Copy(Piece, 2, Length(Piece) - 2);
    AInto.Add(Name + '=' + UrlDecode(Piece));    { Add: Values[] drops empty values }
  end;
end;

function SignatureOf(const AName, AValue, AKey: TCString): string;
begin
  Result := HmacSha256Hex(CStrToUtf8(AKey), CStrToUtf8(AName + '=' + AValue));
end;

procedure CheckKey(const AKey: TCString);
begin
  if Length(AKey) < MinCookieKeyLength then
    raise ECookieError.Create('The cookie signing key must be at least ' +
      IntToStr(MinCookieKeyLength) + ' bytes');
end;

function SignCookieValue(const AName, AValue, AKey: TCString): TCString;
begin
  CheckKey(AKey);
  Result := AValue + '.' + SignatureOf(AName, AValue, AKey);
end;

function VerifyCookieValue(const AName, ASigned, AKey: TCString;
  out AValue: TCString): Boolean;
var
  I, Dot: Integer;
  Value: TCString;
begin
  Result := False;
  AValue := '';
  CheckKey(AKey);
  Dot := 0;
  for I := Length(ASigned) downto 1 do
    if ASigned[I] = '.' then
    begin
      Dot := I;
      Break;
    end;
  if Dot = 0 then Exit;
  Value := Copy(ASigned, 1, Dot - 1);
  if not SecureEquals(Copy(ASigned, Dot + 1, MaxInt), SignatureOf(AName, Value, AKey)) then
    Exit;
  AValue := Value;
  Result := True;
end;

end.
