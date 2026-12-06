unit TestCastaliaSession;

{ Crypto helpers, cookies and sessions. }

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, TestFramework, CastaliaStrings, CastaliaCrypto, CastaliaCookies,
  CastaliaHttp, CastaliaRouter, CastaliaController, CastaliaApp, CastaliaSession;

type
  TTestCrypto = class(TTestCase)
  published
    procedure Sha256KnownVectors;
    procedure Sha256PaddingBoundaries;
    procedure Sha256MillionAs;
    procedure HmacRfc4231Vectors;
    procedure HmacLongKeyIsHashedFirst;
    procedure ToHexIsLowercase;
    procedure SecureEqualsComparesWholeStrings;
    procedure RandomBytesHasRequestedLengthAndVaries;
    procedure RandomHexIsHex;
    procedure RandomRejectsNegative;
  end;

  TTestCookies = class(TTestCase)
  private
    procedure BadCookie(const AName: string; const AOptions: TCookieOptions);
  published
    procedure UrlDecodeReversesUrlEncode;
    procedure UrlDecodeIsLenient;
    procedure DefaultOptionsAreSafe;
    procedure BuildDefaultCookie;
    procedure BuildWithAllAttributes;
    procedure ValueIsPercentEncoded;
    procedure InvalidNamesRaise;
    procedure HeaderInjectionInAttributesRaises;
    procedure SameSiteNoneNeedsSecure;
    procedure HostPrefixRules;
    procedure SecurePrefixRule;
    procedure DeleteCookieExpiresIt;
    procedure ParseBasic;
    procedure ParseKeepsEqualsInValue;
    procedure ParseFirstDuplicateWins;
    procedure ParseSkipsMalformedPieces;
    procedure ParseDecodesAndKeepsEmptyValues;
    procedure ParseStripsQuotes;
    procedure ParseEmptyHeader;
    procedure SignAndVerify;
    procedure VerifyRejectsWrongNameKeyOrTampering;
    procedure SignedValueMayContainDots;
    procedure ShortKeysAreRefused;
    procedure RequestReadsCookies;
    procedure RequestSignedCookie;
    procedure ResponseSetCookieAddsHeaders;
    procedure SetHeaderReplacesAddHeaderAppends;
    procedure HeadersRejectLineBreaks;
  end;

  TTestSessionStores = class(TTestCase)
  private
    FDir: string;
    procedure RoundTrip(const AStore: ISessionStore);
    procedure RejectsBadIds(const AStore: ISessionStore);
    procedure Expires(const AStore: ISessionStore);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure MemoryRoundTrip;
    procedure FileRoundTrip;
    procedure MemoryRejectsBadIds;
    procedure FileRejectsBadIds;
    procedure MemoryExpires;
    procedure FileExpires;
    procedure MemoryCollect;
    procedure FileCollect;
    procedure FileStoreSurvivesANewInstance;
    procedure FileStoreLeavesNoTempFiles;
    procedure FileStoreCorruptFileIsMissing;
    procedure FileStoreStaysInItsFolder;
  end;

  TTestSessionObject = class(TTestCase)
  private
    FStore: ISessionStore;
  protected
    procedure SetUp; override;
  published
    procedure IsLazy;
    procedure PutGetForgetClear;
    procedure KeysAreCaseSensitive;
    procedure EmptyValuesAreKept;
    procedure BadKeysRaise;
    procedure UnknownCookieIdIsNotAdopted;
    procedure FlashIsReadableOnlyNextTime;
    procedure RegenerateRetiresTheOldId;
    procedure InvalidateStartsOver;
  end;

  TTestSessionFlow = class(TTestCase)
  private
    FApp: TCastaliaApp;
    FStore: ISessionStore;
    FMem: TMemorySessionStore;
    FSessions: TSessionManager;
    FJar: string;                  { the browser's cookie value ('' = none) }
    FLastSetCookies: TStringList;
    FKey: string;
    procedure HNoop(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure HPut(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure HGet(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure HFlash(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure HLogin(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure HLogout(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure HId(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure HForget(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure HClear(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure HBoom(Req: TCastaliaRequest; Res: TCastaliaResponse);
    function Call(const APath: string; const AQuery: string = ''): TCastaliaResponse;
    function CallWith(const ACookieValue, APath, AQuery: string): TCastaliaResponse;
    function Text(const APath: string; const AQuery: string = ''): string;
    function CookieIdFromJar: string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure UntouchedSessionSetsNoCookie;
    procedure FirstWriteSetsSignedHttpOnlyCookie;
    procedure DataSurvivesBetweenRequests;
    procedure BrowsersAreIsolated;
    procedure TamperedCookieStartsANewSession;
    procedure UnsignedIdCookieIsIgnored;
    procedure SignedButUnknownIdIsNotAdopted;
    procedure CookieIsNotResentWhenNothingChanged;
    procedure FlashLastsOneRequest;
    procedure FlashSurvivesRequestsThatSkipTheSession;
    procedure RegenerateChangesTheIdKeepsTheData;
    procedure OldIdStopsWorkingAfterRegenerate;
    procedure LogoutRemovesSessionAndCookie;
    procedure EmptySessionIsNotStored;
    procedure ClearedSessionIsDeleted;
    procedure SessionIsSavedEvenWhenTheHandlerFails;
    procedure SecureOptionReachesTheCookie;
    procedure ExpiredSessionStartsNew;
    procedure NewRequestsAfterLogoutGetAFreshId;
  end;

  TWhoController = class(TCastaliaController)
  published
    procedure Index;
  end;

  TTestControllerSession = class(TTestCase)
  private
    FApp: TCastaliaApp;
    FSessions: TSessionManager;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure ControllerReachesTheSession;
    procedure WithoutMiddlewareItIsA500;
  end;

implementation

const
  TestKey = 'a-test-signing-key-of-32-bytes!!';

function SetCookieValue(const ASetCookie: string): string;
var
  P: Integer;
begin
  Result := Copy(ASetCookie, Pos('=', ASetCookie) + 1, MaxInt);
  P := Pos(';', Result);
  if P > 0 then Result := Copy(Result, 1, P - 1);
end;

function JsonValue(const ABody, AName: string): string;
var
  P, E: Integer;
begin
  Result := '';
  P := Pos('"' + AName + '":"', ABody);
  if P = 0 then Exit;
  P := P + Length(AName) + 4;
  E := P;
  while (E <= Length(ABody)) and (ABody[E] <> '"') do Inc(E);
  Result := Copy(ABody, P, E - P);
end;

{ ---- crypto ---- }

procedure TTestCrypto.Sha256KnownVectors;
begin
  CheckEquals('e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855', Sha256Hex(''));
  CheckEquals('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad', Sha256Hex('abc'));
  CheckEquals('248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
    Sha256Hex('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq'));
  CheckEquals(32, Length(Sha256Raw('abc')));
end;

procedure TTestCrypto.Sha256PaddingBoundaries;
begin
  { lengths around the 55/56 and 63/64 byte padding edges }
  CheckEquals('9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318', Sha256Hex(StringOfChar('a', 55)));
  CheckEquals('b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a', Sha256Hex(StringOfChar('a', 56)));
  CheckEquals('f13b2d724659eb3bf47f2dd6af1accc87b81f09f59f2b75e5c0bed6589dfe8c6', Sha256Hex(StringOfChar('a', 57)));
  CheckEquals('7d3e74a05d7db15bce4ad9ec0658ea98e3f06eeecf16b4c6fff2da457ddc2f34', Sha256Hex(StringOfChar('a', 63)));
  CheckEquals('ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb', Sha256Hex(StringOfChar('a', 64)));
  CheckEquals('635361c48bb9eab14198e76ea8ab7f1a41685d6ad62aa9146d301d4f17eb0ae0', Sha256Hex(StringOfChar('a', 65)));
  CheckEquals('31eba51c313a5c08226adf18d4a359cfdfd8d2e816b13f4af952f7ea6584dcfb', Sha256Hex(StringOfChar('a', 119)));
  CheckEquals('2f3d335432c70b580af0e8e1b3674a7c020d683aa5f73aaaedfdc55af904c21c', Sha256Hex(StringOfChar('a', 120)));
end;

procedure TTestCrypto.Sha256MillionAs;
begin
  CheckEquals('cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0',
    Sha256Hex(StringOfChar('a', 1000000)));
end;

procedure TTestCrypto.HmacRfc4231Vectors;
begin
  CheckEquals('b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7',
    HmacSha256Hex(StringOfChar(#$0B, 20), 'Hi There'));
  CheckEquals('5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843',
    HmacSha256Hex('Jefe', 'what do ya want for nothing?'));
end;

procedure TTestCrypto.HmacLongKeyIsHashedFirst;
begin
  CheckEquals('60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54',
    HmacSha256Hex(StringOfChar(#$AA, 131), 'Test Using Larger Than Block-Size Key - Hash Key First'));
end;

procedure TTestCrypto.ToHexIsLowercase;
begin
  CheckEquals('00ff10ab', ToHex(#0#255#16#171));
  CheckEquals('', ToHex(''));
end;

procedure TTestCrypto.SecureEqualsComparesWholeStrings;
begin
  Check(SecureEquals('abc', 'abc'));
  Check(SecureEquals('', ''));
  CheckFalse(SecureEquals('abc', 'abd'));
  CheckFalse(SecureEquals('abc', 'abcd'));
  CheckFalse(SecureEquals('abcd', 'abc'));
  CheckFalse(SecureEquals('', 'a'));
end;

procedure TTestCrypto.RandomBytesHasRequestedLengthAndVaries;
begin
  CheckEquals(0, Length(RandomBytes(0)));
  CheckEquals(16, Length(RandomBytes(16)));
  CheckEquals(100, Length(RandomBytes(100)));
  CheckFalse(RandomBytes(32) = RandomBytes(32), 'two draws must differ');
end;

procedure TTestCrypto.RandomHexIsHex;
var
  S: string;
  I: Integer;
begin
  S := RandomHex(16);
  CheckEquals(32, Length(S));
  for I := 1 to Length(S) do
    Check(S[I] in ['0'..'9', 'a'..'f']);
end;

procedure TTestCrypto.RandomRejectsNegative;
begin
  try
    RandomBytes(-1);
    Fail('expected ECryptoError');
  except
    on ECryptoError do ;
  end;
end;

{ ---- cookies ---- }

procedure TTestCookies.BadCookie(const AName: string; const AOptions: TCookieOptions);
begin
  try
    BuildSetCookie(AName, 'v', AOptions);
    Fail('expected ECookieError for "' + AName + '"');
  except
    on ECookieError do ;
  end;
end;

procedure TTestCookies.UrlDecodeReversesUrlEncode;
begin
  CheckEquals('a b/c', UrlDecode('a%20b%2Fc'));
  CheckEquals('caf'#$C3#$A9, UrlDecode('caf%C3%A9'));
  CheckEquals('caf'#$C3#$A9, UrlDecode('caf%c3%a9'));
  CheckEquals('x?y=1&z', UrlDecode(UrlEncode('x?y=1&z')));
  CheckEquals(#$F0#$9F#$98#$80, UrlDecode(UrlEncode(#$F0#$9F#$98#$80)));
  CheckEquals('', UrlDecode(''));
end;

procedure TTestCookies.UrlDecodeIsLenient;
begin
  CheckEquals('100%', UrlDecode('100%'));
  CheckEquals('%zz', UrlDecode('%zz'));
  CheckEquals('%4', UrlDecode('%4'));
  CheckEquals('a+b', UrlDecode('a+b'), '+ is not a space in a URL component');
  CheckEquals('%A', UrlDecode('%25A'));
end;

procedure TTestCookies.DefaultOptionsAreSafe;
var
  O: TCookieOptions;
begin
  O := DefaultCookieOptions;
  CheckEquals('/', O.Path);
  CheckEquals('', O.Domain);
  Check(O.HttpOnly);
  Check(O.SameSite = ssLax);
  Check(O.MaxAge < 0);
end;

procedure TTestCookies.BuildDefaultCookie;
begin
  CheckEquals('theme=dark; Path=/; HttpOnly; SameSite=Lax',
    BuildSetCookie('theme', 'dark', DefaultCookieOptions));
end;

procedure TTestCookies.BuildWithAllAttributes;
var
  O: TCookieOptions;
begin
  O := DefaultCookieOptions;
  O.MaxAge := 3600;
  O.Domain := 'example.com';
  O.Path := '/app';
  O.Secure := True;
  O.SameSite := ssStrict;
  CheckEquals('a=b; Max-Age=3600; Path=/app; Domain=example.com; Secure; HttpOnly; SameSite=Strict',
    BuildSetCookie('a', 'b', O));
  O.HttpOnly := False;
  O.SameSite := ssUnset;
  O.MaxAge := 0;
  CheckEquals('a=b; Max-Age=0; Path=/app; Domain=example.com; Secure',
    BuildSetCookie('a', 'b', O));
end;

procedure TTestCookies.ValueIsPercentEncoded;
begin
  CheckEquals('a=x%20y%3Bz%2C%22q%22%0D%0ASet-Cookie%3A%20evil; Path=/; HttpOnly; SameSite=Lax',
    BuildSetCookie('a', 'x y;z,"q"'#13#10'Set-Cookie: evil', DefaultCookieOptions));
  CheckEquals('a=caf%C3%A9; Path=/; HttpOnly; SameSite=Lax',
    BuildSetCookie('a', 'caf'#$C3#$A9, DefaultCookieOptions));
  CheckEquals('a=; Path=/; HttpOnly; SameSite=Lax',
    BuildSetCookie('a', '', DefaultCookieOptions));
end;

procedure TTestCookies.InvalidNamesRaise;
var
  O: TCookieOptions;
  I: Integer;
const
  Bad: array[0..9] of string = ('', 'a b', 'a;b', 'a=b', 'a,b', 'a'#13, 'a'#10'b', 'a"b', 'a/b', 'caf'#$C3#$A9);
begin
  O := DefaultCookieOptions;
  for I := 0 to High(Bad) do BadCookie(Bad[I], O);
  Check(IsValidCookieName('castalia_session'));
  Check(IsValidCookieName('__Host-id'));
  CheckFalse(IsValidCookieName(''));
end;

procedure TTestCookies.HeaderInjectionInAttributesRaises;
var
  O: TCookieOptions;
begin
  O := DefaultCookieOptions;
  O.Path := '/'#13#10'Set-Cookie: x=y';
  BadCookie('a', O);
  O := DefaultCookieOptions;
  O.Path := '/a; Domain=evil.com';
  BadCookie('a', O);
  O := DefaultCookieOptions;
  O.Domain := 'a.com, b.com';
  BadCookie('a', O);
  O := DefaultCookieOptions;
  O.Domain := 'a.com'#10;
  BadCookie('a', O);
end;

procedure TTestCookies.SameSiteNoneNeedsSecure;
var
  O: TCookieOptions;
begin
  O := DefaultCookieOptions;
  O.SameSite := ssNone;
  BadCookie('a', O);
  O.Secure := True;
  CheckEquals('a=v; Path=/; Secure; HttpOnly; SameSite=None', BuildSetCookie('a', 'v', O));
end;

procedure TTestCookies.HostPrefixRules;
var
  O: TCookieOptions;
begin
  O := DefaultCookieOptions;
  BadCookie('__Host-id', O);                 { not Secure }
  O.Secure := True;
  O.Path := '/x';
  BadCookie('__Host-id', O);                 { wrong path }
  O.Path := '/';
  O.Domain := 'example.com';
  BadCookie('__Host-id', O);                 { has a Domain }
  O.Domain := '';
  CheckEquals('__Host-id=v; Path=/; Secure; HttpOnly; SameSite=Lax',
    BuildSetCookie('__Host-id', 'v', O));
end;

procedure TTestCookies.SecurePrefixRule;
var
  O: TCookieOptions;
begin
  O := DefaultCookieOptions;
  BadCookie('__Secure-id', O);
  O.Secure := True;
  Check(BuildSetCookie('__Secure-id', 'v', O) <> '');
end;

procedure TTestCookies.DeleteCookieExpiresIt;
var
  S: string;
begin
  S := BuildDeleteCookie('theme', DefaultCookieOptions);
  CheckEquals('theme=; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Path=/; HttpOnly; SameSite=Lax', S);
end;

procedure TTestCookies.ParseBasic;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    ParseCookieHeader('a=1; b=2;c=3 ;  d = 4', L);
    CheckEquals(4, L.Count);
    CheckEquals('1', L.Values['a']);
    CheckEquals('2', L.Values['b']);
    CheckEquals('3', L.Values['c']);
    CheckEquals('4', L.Values['d']);
  finally
    L.Free;
  end;
end;

procedure TTestCookies.ParseKeepsEqualsInValue;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    ParseCookieHeader('token=abc==; x=a=b', L);
    CheckEquals('abc==', L.Values['token']);
    CheckEquals('a=b', L.Values['x']);
  finally
    L.Free;
  end;
end;

procedure TTestCookies.ParseFirstDuplicateWins;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    ParseCookieHeader('id=first; id=second; ID=third', L);
    CheckEquals(1, L.Count);
    CheckEquals('first', L.Values['id']);
  finally
    L.Free;
  end;
end;

procedure TTestCookies.ParseSkipsMalformedPieces;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    ParseCookieHeader('novalue; =x; ;;  ; bad name=1; ok=2; a;b=3', L);
    CheckEquals(2, L.Count, L.Text);
    CheckEquals('2', L.Values['ok']);
    CheckEquals('3', L.Values['b']);
  finally
    L.Free;
  end;
end;

procedure TTestCookies.ParseDecodesAndKeepsEmptyValues;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    ParseCookieHeader('a=x%20y; empty=; u=caf%C3%A9', L);
    CheckEquals('x y', L.Values['a']);
    CheckEquals(3, L.Count);
    Check(L.IndexOfName('empty') >= 0, 'an empty value is kept');
    CheckEquals('caf'#$C3#$A9, L.Values['u']);
  finally
    L.Free;
  end;
end;

procedure TTestCookies.ParseStripsQuotes;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    ParseCookieHeader('a="quoted"; b="; c=""', L);
    CheckEquals('quoted', L.Values['a']);
    CheckEquals('"', L.Values['b']);
    Check(L.IndexOfName('c') >= 0);
    CheckEquals('', L.Values['c']);
  finally
    L.Free;
  end;
end;

procedure TTestCookies.ParseEmptyHeader;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    L.Add('stale=1');
    ParseCookieHeader('', L);
    CheckEquals(0, L.Count, 'cleared first');
  finally
    L.Free;
  end;
end;

procedure TTestCookies.SignAndVerify;
var
  S, V: string;
begin
  S := SignCookieValue('uid', '42', TestKey);
  CheckEquals(2 + 1 + 64, Length(S));
  Check(VerifyCookieValue('uid', S, TestKey, V));
  CheckEquals('42', V);
  CheckEquals(S, SignCookieValue('uid', '42', TestKey), 'deterministic');
end;

procedure TTestCookies.VerifyRejectsWrongNameKeyOrTampering;
var
  S, V: string;
begin
  S := SignCookieValue('uid', '42', TestKey);
  CheckFalse(VerifyCookieValue('other', S, TestKey, V), 'name is part of the signature');
  CheckEquals('', V);
  CheckFalse(VerifyCookieValue('uid', S, 'another-key-of-32-bytes-long!!!!!', V));
  CheckFalse(VerifyCookieValue('uid', '43' + Copy(S, 3, MaxInt), TestKey, V), 'value changed');
  CheckFalse(VerifyCookieValue('uid', Copy(S, 1, Length(S) - 1) + 'x', TestKey, V), 'signature changed');
  CheckFalse(VerifyCookieValue('uid', Copy(S, 1, Length(S) - 1), TestKey, V), 'signature cut');
  CheckFalse(VerifyCookieValue('uid', '42', TestKey, V), 'unsigned');
  CheckFalse(VerifyCookieValue('uid', '', TestKey, V));
  CheckFalse(VerifyCookieValue('uid', '.', TestKey, V));
end;

procedure TTestCookies.SignedValueMayContainDots;
var
  S, V: string;
begin
  S := SignCookieValue('v', '1.2.3', TestKey);
  Check(VerifyCookieValue('v', S, TestKey, V));
  CheckEquals('1.2.3', V);
  S := SignCookieValue('v', '', TestKey);
  Check(VerifyCookieValue('v', S, TestKey, V));
  CheckEquals('', V);
end;

procedure TTestCookies.ShortKeysAreRefused;
var
  V: string;
begin
  try
    SignCookieValue('a', 'b', 'short');
    Fail('expected ECookieError');
  except
    on ECookieError do ;
  end;
  try
    VerifyCookieValue('a', 'b.c', 'short', V);
    Fail('expected ECookieError');
  except
    on ECookieError do ;
  end;
end;

procedure TTestCookies.RequestReadsCookies;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('GET', '/', '', 'Cookie=a=1; b=hello%20world');
  try
    CheckEquals('1', Req.Cookie('a'));
    CheckEquals('hello world', Req.Cookie('b'));
    CheckEquals('', Req.Cookie('zzz'));
    CheckEquals('dflt', Req.Cookie('zzz', 'dflt'));
  finally
    Req.Free;
  end;
  Req := TCastaliaRequest.Create('GET', '/');
  try
    CheckEquals('none', Req.Cookie('a', 'none'), 'no Cookie header at all');
  finally
    Req.Free;
  end;
end;

procedure TTestCookies.RequestSignedCookie;
var
  Req: TCastaliaRequest;
  V: string;
begin
  Req := TCastaliaRequest.Create('GET', '/', '',
    'Cookie=uid=' + UrlEncode(SignCookieValue('uid', '42', TestKey)) + '; bad=42.deadbeef');
  try
    Check(Req.SignedCookie('uid', TestKey, V));
    CheckEquals('42', V);
    CheckFalse(Req.SignedCookie('bad', TestKey, V));
    CheckFalse(Req.SignedCookie('missing', TestKey, V));
    CheckEquals('', V);
  finally
    Req.Free;
  end;
end;

procedure TTestCookies.ResponseSetCookieAddsHeaders;
var
  Res: TCastaliaResponse;
  L: TStringList;
begin
  Res := TCastaliaResponse.Create;
  L := TStringList.Create;
  try
    Res.SetCookie('a', '1', DefaultCookieOptions);
    Res.SetSignedCookie('b', '2', TestKey, DefaultCookieOptions);
    Res.DeleteCookie('c', DefaultCookieOptions);
    Res.HeaderAll('set-cookie', L);
    CheckEquals(3, L.Count, 'three separate Set-Cookie headers');
    CheckEquals('a=1; Path=/; HttpOnly; SameSite=Lax', L[0]);
    Check(Pos('b=2.', L[1]) = 1);
    Check(Pos('c=; Max-Age=0', L[2]) = 1);
  finally
    L.Free;
    Res.Free;
  end;
end;

procedure TTestCookies.SetHeaderReplacesAddHeaderAppends;
var
  Res: TCastaliaResponse;
  L: TStringList;
begin
  Res := TCastaliaResponse.Create;
  L := TStringList.Create;
  try
    Res.SetHeader('X-One', 'a');
    Res.SetHeader('x-one', 'b');
    Res.HeaderAll('X-One', L);
    CheckEquals(1, L.Count);
    CheckEquals('b', Res.Header('X-ONE'));
    Res.AddHeader('X-Two', '1');
    Res.AddHeader('X-Two', '2');
    Res.HeaderAll('X-Two', L);
    CheckEquals(2, L.Count);
    CheckEquals('1', Res.Header('X-Two'), 'Header returns the first');
    Res.SetHeader('X-Two', '3');
    Res.HeaderAll('X-Two', L);
    CheckEquals(1, L.Count, 'SetHeader replaced both');
    Res.SetHeader('X-Eq', 'a=b=c');
    CheckEquals('a=b=c', Res.Header('X-Eq'), 'values may contain =');
    CheckEquals('', Res.Header('X-None'));
  finally
    L.Free;
    Res.Free;
  end;
end;

procedure TTestCookies.HeadersRejectLineBreaks;
var
  Res: TCastaliaResponse;
  I: Integer;
const
  Names: array[0..4] of string = ('X'#13#10'Y', '', 'A=B', 'X', 'X');
  Values: array[0..4] of string = ('v', 'v', 'v', 'v'#13#10'Set-Cookie: x=1', 'v'#10'w');
begin
  Res := TCastaliaResponse.Create;
  try
    for I := 0 to 4 do
    begin
      try
        Res.SetHeader(Names[I], Values[I]);
        Fail('SetHeader should refuse case ' + IntToStr(I));
      except
        on ETestFailure do raise;
        on Exception do ;
      end;
      try
        Res.AddHeader(Names[I], Values[I]);
        Fail('AddHeader should refuse case ' + IntToStr(I));
      except
        on ETestFailure do raise;
        on Exception do ;
      end;
    end;
  finally
    Res.Free;
  end;
end;

{ ---- stores ---- }

procedure TTestSessionStores.SetUp;
begin
  FDir := GetEnvironmentVariable('TEMP');
  if FDir = '' then FDir := '.';
  FDir := IncludeTrailingPathDelimiter(FDir) + 'castalia_sess_' + RandomHex(4);
end;

procedure TTestSessionStores.TearDown;
var
  SR: TSearchRec;
begin
  if DirectoryExists(FDir) then
  begin
    if FindFirst(IncludeTrailingPathDelimiter(FDir) + '*', faAnyFile, SR) = 0 then
    try
      repeat
        if (SR.Attr and faDirectory) = 0 then
          SysUtils.DeleteFile(IncludeTrailingPathDelimiter(FDir) + SR.Name);
      until FindNext(SR) <> 0;
    finally
      SysUtils.FindClose(SR);
    end;
    RemoveDir(FDir);
  end;
end;

procedure TTestSessionStores.RoundTrip(const AStore: ISessionStore);
var
  Id: string;
  Data, Back: TStringList;
begin
  Id := NewSessionId;
  Data := TStringList.Create;
  Back := TStringList.Create;
  try
    CheckFalse(AStore.Load(Id, Back), 'missing');
    Data.Add('plain=value');
    Data.Add('empty=');
    Data.Add('uni=caf'#$C3#$A9' '#$E2#$82#$AC);
    Data.Add('quote=he said "hi" \ done');
    Data.Add('eq=a=b=c');
    Data.Add('nl=line1'#10'line2');
    AStore.Save(Id, Data);
    Check(AStore.Load(Id, Back));
    CheckEquals(6, Back.Count, Back.Text);
    CheckEquals('value', Back.Values['plain']);
    Check(Back.IndexOfName('empty') >= 0);
    CheckEquals('', Back.Values['empty']);
    CheckEquals('caf'#$C3#$A9' '#$E2#$82#$AC, Back.Values['uni']);
    CheckEquals('he said "hi" \ done', Back.Values['quote']);
    CheckEquals('a=b=c', Back.Values['eq']);
    CheckEquals('line1'#10'line2', Back.Values['nl']);
    Data.Clear;
    Data.Add('only=one');
    AStore.Save(Id, Data);
    Check(AStore.Load(Id, Back));
    CheckEquals(1, Back.Count, 'a save replaces the old data');
    AStore.Delete(Id);
    CheckFalse(AStore.Load(Id, Back), 'deleted');
    AStore.Delete(Id);                      { deleting twice is fine }
  finally
    Back.Free;
    Data.Free;
  end;
end;

procedure TTestSessionStores.RejectsBadIds(const AStore: ISessionStore);
var
  L: TStringList;
  I: Integer;
const
  Bad: array[0..6] of string = ('', 'short', '..\..\evil', '../../evil',
    'ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789',
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdeg',
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0');
begin
  L := TStringList.Create;
  try
    L.Add('a=b');
    for I := 0 to High(Bad) do
    begin
      CheckFalse(AStore.Load(Bad[I], L), 'Load "' + Bad[I] + '"');
      try
        AStore.Save(Bad[I], L);
        Fail('Save should refuse "' + Bad[I] + '"');
      except
        on ESessionError do ;
      end;
      AStore.Delete(Bad[I]);                { must not raise or touch anything }
    end;
  finally
    L.Free;
  end;
end;

procedure TTestSessionStores.Expires(const AStore: ISessionStore);
var
  Id: string;
  L: TStringList;
begin
  Id := NewSessionId;
  L := TStringList.Create;
  try
    L.Add('a=b');
    AStore.Save(Id, L);
    Check(AStore.Load(Id, L), 'fresh');
    Sleep(2300);
    CheckFalse(AStore.Load(Id, L), 'idle for longer than the timeout');
    CheckFalse(AStore.Load(Id, L), 'and it stays gone');
  finally
    L.Free;
  end;
end;

procedure TTestSessionStores.MemoryRoundTrip;
var
  S: ISessionStore;
begin
  S := TMemorySessionStore.Create(60);
  RoundTrip(S);
end;

procedure TTestSessionStores.FileRoundTrip;
var
  S: ISessionStore;
begin
  S := TFileSessionStore.Create(FDir, 60);
  RoundTrip(S);
end;

procedure TTestSessionStores.MemoryRejectsBadIds;
var
  S: ISessionStore;
begin
  S := TMemorySessionStore.Create(60);
  RejectsBadIds(S);
end;

procedure TTestSessionStores.FileRejectsBadIds;
var
  S: ISessionStore;
begin
  S := TFileSessionStore.Create(FDir, 60);
  RejectsBadIds(S);
end;

procedure TTestSessionStores.MemoryExpires;
var
  S: ISessionStore;
begin
  S := TMemorySessionStore.Create(1);
  Expires(S);
end;

procedure TTestSessionStores.FileExpires;
var
  S: ISessionStore;
begin
  S := TFileSessionStore.Create(FDir, 1);
  Expires(S);
end;

procedure TTestSessionStores.MemoryCollect;
var
  Store: ISessionStore;
  Mem: TMemorySessionStore;
  L: TStringList;
begin
  Mem := TMemorySessionStore.Create(1);
  Store := Mem;
  L := TStringList.Create;
  try
    L.Add('a=b');
    Store.Save(NewSessionId, L);
    Store.Save(NewSessionId, L);
    CheckEquals(2, Mem.Count);
    CheckEquals(0, Store.Collect, 'nothing expired yet');
    Sleep(2300);
    Store.Save(NewSessionId, L);
    CheckEquals(2, Store.Collect, 'the two old ones');
    CheckEquals(1, Mem.Count);
  finally
    L.Free;
  end;
end;

procedure TTestSessionStores.FileCollect;
var
  Store: ISessionStore;
  L: TStringList;
  Keep: string;
begin
  Store := TFileSessionStore.Create(FDir, 1);
  L := TStringList.Create;
  try
    L.Add('a=b');
    Store.Save(NewSessionId, L);
    Store.Save(NewSessionId, L);
    CheckEquals(0, Store.Collect);
    Sleep(2300);
    Keep := NewSessionId;
    Store.Save(Keep, L);
    CheckEquals(2, Store.Collect);
    Check(Store.Load(Keep, L), 'the fresh one is kept');
  finally
    L.Free;
  end;
end;

procedure TTestSessionStores.FileStoreSurvivesANewInstance;
var
  A, B: ISessionStore;
  Id: string;
  L: TStringList;
begin
  Id := NewSessionId;
  L := TStringList.Create;
  try
    A := TFileSessionStore.Create(FDir, 60);
    L.Add('k=v');
    A.Save(Id, L);
    A := nil;
    B := TFileSessionStore.Create(FDir, 60);
    L.Clear;
    Check(B.Load(Id, L));
    CheckEquals('v', L.Values['k']);
  finally
    L.Free;
  end;
end;

procedure TTestSessionStores.FileStoreLeavesNoTempFiles;
var
  S: ISessionStore;
  L: TStringList;
  SR: TSearchRec;
  Files: Integer;
  Id: string;
begin
  S := TFileSessionStore.Create(FDir, 60);
  L := TStringList.Create;
  try
    Id := NewSessionId;
    L.Add('k=v');
    S.Save(Id, L);
    S.Save(Id, L);
    Files := 0;
    if FindFirst(IncludeTrailingPathDelimiter(FDir) + '*', faAnyFile and not faDirectory, SR) = 0 then
    try
      repeat
        Inc(Files);
        CheckEquals('.json', ExtractFileExt(SR.Name), SR.Name);
      until FindNext(SR) <> 0;
    finally
      SysUtils.FindClose(SR);
    end;
    CheckEquals(1, Files, 'one file per session, no .tmp');
  finally
    L.Free;
  end;
end;

procedure TTestSessionStores.FileStoreCorruptFileIsMissing;
var
  S: ISessionStore;
  Id: string;
  F: TFileStream;
  L: TStringList;
begin
  S := TFileSessionStore.Create(FDir, 60);
  Id := NewSessionId;
  F := TFileStream.Create(IncludeTrailingPathDelimiter(FDir) + 'sess_' + Id + '.json', fmCreate);
  try
    F.WriteBuffer('not json {{{', 12);
  finally
    F.Free;
  end;
  L := TStringList.Create;
  try
    CheckFalse(S.Load(Id, L), 'a damaged file starts a new session instead of crashing');
  finally
    L.Free;
  end;
end;

procedure TTestSessionStores.FileStoreStaysInItsFolder;
var
  S: ISessionStore;
  L: TStringList;
  Outside: string;
begin
  S := TFileSessionStore.Create(FDir, 60);
  L := TStringList.Create;
  try
    L.Add('a=b');
    Outside := ExtractFilePath(ExcludeTrailingPathDelimiter(FDir)) + 'evil.json';
    try
      S.Save('..\evil', L);
    except
      on ESessionError do ;
    end;
    CheckFalse(FileExists(Outside), 'nothing was written outside the folder');
  finally
    L.Free;
  end;
end;

{ ---- session object ---- }

procedure TTestSessionObject.SetUp;
begin
  FStore := TMemorySessionStore.Create(60);
end;

procedure TTestSessionObject.IsLazy;
var
  S: TCastaliaSession;
begin
  S := TCastaliaSession.Create(FStore, '');
  try
    CheckFalse(S.Loaded, 'creating it loads nothing');
    S.Get('x');
    Check(S.Loaded);
    Check(S.IsNew);
    CheckEquals(64, Length(S.Id));
    Check(IsValidSessionId(S.Id));
  finally
    S.Free;
  end;
end;

procedure TTestSessionObject.PutGetForgetClear;
var
  S: TCastaliaSession;
begin
  S := TCastaliaSession.Create(FStore, '');
  try
    CheckEquals('d', S.Get('a', 'd'));
    CheckFalse(S.Has('a'));
    S.Put('a', '1');
    S.Put('b', '2');
    S.Put('a', '3');
    Check(S.Has('a'));
    CheckEquals('3', S.Get('a'));
    CheckEquals(2, S.Count);
    S.Forget('a');
    CheckFalse(S.Has('a'));
    S.Forget('zzz');
    S.Clear;
    CheckEquals(0, S.Count);
    Check(S.IsEmpty);
  finally
    S.Free;
  end;
end;

procedure TTestSessionObject.KeysAreCaseSensitive;
var
  S: TCastaliaSession;
begin
  S := TCastaliaSession.Create(FStore, '');
  try
    S.Put('User', 'ada');
    S.Put('user', 'eve');
    CheckEquals(2, S.Count);
    CheckEquals('ada', S.Get('User'));
    CheckEquals('eve', S.Get('user'));
    CheckFalse(S.Has('USER'));
  finally
    S.Free;
  end;
end;

procedure TTestSessionObject.EmptyValuesAreKept;
var
  S: TCastaliaSession;
begin
  S := TCastaliaSession.Create(FStore, '');
  try
    S.Put('e', '');
    Check(S.Has('e'));
    CheckEquals('', S.Get('e', 'default'), 'an empty value is not "missing"');
    S.Put('e', 'x');
    S.Put('e', '');
    CheckEquals(1, S.Count);
  finally
    S.Free;
  end;
end;

procedure TTestSessionObject.BadKeysRaise;
var
  S: TCastaliaSession;
  I: Integer;
const
  Bad: array[0..4] of string = ('', 'a=b', 'a'#10'b', '_flash.x', '_flash.');
begin
  S := TCastaliaSession.Create(FStore, '');
  try
    for I := 0 to High(Bad) do
      try
        S.Put(Bad[I], 'v');
        Fail('Put should refuse "' + Bad[I] + '"');
      except
        on ESessionError do ;
      end;
    try
      S.Flash('', 'v');
      Fail('Flash should refuse an empty key');
    except
      on ESessionError do ;
    end;
    Check(S.Has('_flash') = False);
    S.Put('_flashy', 'ok');             { only the exact prefix is reserved }
    CheckEquals('ok', S.Get('_flashy'));
  finally
    S.Free;
  end;
end;

procedure TTestSessionObject.UnknownCookieIdIsNotAdopted;
var
  S: TCastaliaSession;
  Chosen: string;
begin
  Chosen := NewSessionId;
  S := TCastaliaSession.Create(FStore, Chosen);
  try
    Check(S.IsNew, 'the store does not know that id');
    Check(S.Id <> Chosen, 'a client cannot pick its own session id');
  finally
    S.Free;
  end;
end;

procedure TTestSessionObject.FlashIsReadableOnlyNextTime;
var
  S1, S2: TCastaliaSession;
  Data: TStringList;
begin
  Data := TStringList.Create;
  try
    S1 := TCastaliaSession.Create(FStore, '');
    try
      S1.Flash('msg', 'saved');
      CheckFalse(S1.HasFlash('msg'), 'not visible in the same request');
      S1.BuildStorable(Data);
      CheckEquals(1, Data.Count);
      CheckEquals('_flash.msg=saved', Data[0]);
      FStore.Save(S1.Id, Data);
      S2 := TCastaliaSession.Create(FStore, S1.Id);
    finally
      S1.Free;
    end;
    try
      Check(S2.HasFlash('msg'));
      CheckEquals('saved', S2.GetFlash('msg'));
      CheckEquals('dflt', S2.GetFlash('other', 'dflt'));
      Check(S2.Dirty, 'loading flash marks the session dirty so it is erased');
      S2.BuildStorable(Data);
      CheckEquals(0, Data.Count, 'and it is not stored again');
      CheckEquals(0, S2.Count, 'flash is not a normal value');
    finally
      S2.Free;
    end;
  finally
    Data.Free;
  end;
end;

procedure TTestSessionObject.RegenerateRetiresTheOldId;
var
  S: TCastaliaSession;
  Old: string;
begin
  S := TCastaliaSession.Create(FStore, '');
  try
    S.Put('a', '1');
    Old := S.Id;
    S.Regenerate;
    Check(S.Id <> Old);
    Check(S.Regenerated);
    CheckEquals(1, S.Retired.Count);
    CheckEquals(Old, S.Retired[0]);
    CheckEquals('1', S.Get('a'), 'data stays');
  finally
    S.Free;
  end;
end;

procedure TTestSessionObject.InvalidateStartsOver;
var
  S: TCastaliaSession;
  Old: string;
begin
  S := TCastaliaSession.Create(FStore, '');
  try
    S.Put('a', '1');
    S.Flash('m', 'x');
    Old := S.Id;
    S.Invalidate;
    Check(S.Id <> Old);
    CheckEquals(0, S.Count);
    Check(S.IsEmpty, 'pending flash is gone too');
    Check(S.IsNew);
    CheckEquals(Old, S.Retired[0]);
  finally
    S.Free;
  end;
end;

{ ---- end to end through TCastaliaApp ---- }

procedure TTestSessionFlow.SetUp;
begin
  FKey := TestKey;
  FMem := TMemorySessionStore.Create(60);
  FStore := FMem;
  FSessions := TSessionManager.Create(FStore, FKey);
  FApp := TCastaliaApp.Create(0);
  FApp.Router.Use(FSessions.Middleware);
  FApp.AddFinisher(FSessions.Finish);
  FApp.Router.Get('/noop', HNoop);
  FApp.Router.Get('/put', HPut);
  FApp.Router.Get('/get', HGet);
  FApp.Router.Get('/flash', HFlash);
  FApp.Router.Get('/login', HLogin);
  FApp.Router.Get('/logout', HLogout);
  FApp.Router.Get('/id', HId);
  FApp.Router.Get('/forget', HForget);
  FApp.Router.Get('/clear', HClear);
  FApp.Router.Get('/boom', HBoom);
  FLastSetCookies := TStringList.Create;
  FJar := '';
end;

procedure TTestSessionFlow.TearDown;
begin
  FLastSetCookies.Free;
  FApp.Free;
  FSessions.Free;
end;

procedure TTestSessionFlow.HNoop(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Json(200, '{"ok":true}');
end;

procedure TTestSessionFlow.HPut(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  SessionOf(Req).Put(Req.Query('k'), Req.Query('v'));
  Res.Json(200, '{"ok":true}');
end;

procedure TTestSessionFlow.HGet(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Json(200, '{"v":"' + SessionOf(Req).Get(Req.Query('k'), '<none>') +
    '","flash":"' + SessionOf(Req).GetFlash('msg', '<none>') + '"}');
end;

procedure TTestSessionFlow.HFlash(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  SessionOf(Req).Flash('msg', Req.Query('v'));
  Res.Json(200, '{"ok":true}');
end;

procedure TTestSessionFlow.HLogin(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  SessionOf(Req).Put('user', 'ada');
  SessionOf(Req).Regenerate;
  Res.Json(200, '{"ok":true}');
end;

procedure TTestSessionFlow.HLogout(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  SessionOf(Req).Invalidate;
  Res.Json(200, '{"ok":true}');
end;

procedure TTestSessionFlow.HId(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  NewText: string;
begin
  if SessionOf(Req).IsNew then NewText := 'true' else NewText := 'false';
  Res.Json(200, '{"id":"' + SessionOf(Req).Id + '","new":"' + NewText + '"}');
end;

procedure TTestSessionFlow.HForget(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  SessionOf(Req).Forget(Req.Query('k'));
  Res.Json(200, '{"ok":true}');
end;

procedure TTestSessionFlow.HClear(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  SessionOf(Req).Clear;
  Res.Json(200, '{"ok":true}');
end;

procedure TTestSessionFlow.HBoom(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  SessionOf(Req).Put('before', 'boom');
  raise Exception.Create('handler failed');
end;

function TTestSessionFlow.CallWith(const ACookieValue, APath, AQuery: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
  Headers: string;
begin
  Headers := '';
  if ACookieValue <> '' then
    Headers := 'Cookie=' + FSessions.CookieName + '=' + UrlEncode(ACookieValue);
  Req := TCastaliaRequest.Create('GET', APath, '', Headers, AQuery);
  try
    Result := TCastaliaResponse.Create;
    FApp.Handle(Req, Result);
  finally
    Req.Free;
  end;
  Result.HeaderAll('Set-Cookie', FLastSetCookies);
end;

function TTestSessionFlow.Call(const APath, AQuery: string): TCastaliaResponse;
var
  I: Integer;
begin
  Result := CallWith(FJar, APath, AQuery);
  { behave like a browser: keep the cookie the server sets, drop it on Max-Age=0 }
  for I := 0 to FLastSetCookies.Count - 1 do
    if Pos(FSessions.CookieName + '=', FLastSetCookies[I]) = 1 then
      if Pos('Max-Age=0', FLastSetCookies[I]) > 0 then
        FJar := ''
      else
        FJar := UrlDecode(SetCookieValue(FLastSetCookies[I]));
end;

function TTestSessionFlow.Text(const APath, AQuery: string): string;
var
  R: TCastaliaResponse;
begin
  R := Call(APath, AQuery);
  try
    Result := R.Body;
  finally
    R.Free;
  end;
end;

function TTestSessionFlow.CookieIdFromJar: string;
var
  V: string;
begin
  if VerifyCookieValue(FSessions.CookieName, FJar, FKey, V) then Result := V else Result := '';
end;

procedure TTestSessionFlow.UntouchedSessionSetsNoCookie;
begin
  Text('/noop');
  CheckEquals(0, FLastSetCookies.Count, 'no cookie when the session was not used');
  CheckEquals(0, FMem.Count);
end;

procedure TTestSessionFlow.FirstWriteSetsSignedHttpOnlyCookie;
begin
  Text('/put', 'k=a|v=1');
  CheckEquals(1, FLastSetCookies.Count);
  Check(Pos('castalia_session=', FLastSetCookies[0]) = 1);
  Check(Pos('HttpOnly', FLastSetCookies[0]) > 0, FLastSetCookies[0]);
  Check(Pos('SameSite=Lax', FLastSetCookies[0]) > 0);
  Check(Pos('Path=/', FLastSetCookies[0]) > 0);
  CheckFalse(Pos('Secure', FLastSetCookies[0]) > 0, 'Secure is opt-in');
  Check(IsValidSessionId(CookieIdFromJar), 'the cookie holds a signed id');
  CheckEquals(1, FMem.Count);
end;

procedure TTestSessionFlow.DataSurvivesBetweenRequests;
begin
  Text('/put', 'k=name|v=Ada');
  CheckEquals('Ada', JsonValue(Text('/get', 'k=name'), 'v'));
  CheckEquals('<none>', JsonValue(Text('/get', 'k=other'), 'v'));
end;

procedure TTestSessionFlow.BrowsersAreIsolated;
var
  JarA: string;
begin
  Text('/put', 'k=who|v=A');
  JarA := FJar;
  FJar := '';
  Text('/put', 'k=who|v=B');
  CheckEquals('B', JsonValue(Text('/get', 'k=who'), 'v'));
  FJar := JarA;
  CheckEquals('A', JsonValue(Text('/get', 'k=who'), 'v'));
end;

procedure TTestSessionFlow.TamperedCookieStartsANewSession;
var
  Good, Bad, Body: string;
  R: TCastaliaResponse;
begin
  Text('/put', 'k=secret|v=1');
  Good := FJar;
  Bad := Copy(Good, 1, Length(Good) - 1);
  if Good[Length(Good)] = '0' then Bad := Bad + '1' else Bad := Bad + '0';
  R := CallWith(Bad, '/get', 'k=secret');
  try
    Body := R.Body;
  finally
    R.Free;
  end;
  CheckEquals('<none>', JsonValue(Body, 'v'), 'a forged signature gets an empty session');
end;

procedure TTestSessionFlow.UnsignedIdCookieIsIgnored;
var
  Id, Body: string;
  R: TCastaliaResponse;
begin
  Text('/put', 'k=secret|v=1');
  Id := CookieIdFromJar;
  Check(Id <> '');
  { someone who learned the bare id (not the signature) cannot use it }
  R := CallWith(Id, '/get', 'k=secret');
  try
    Body := R.Body;
  finally
    R.Free;
  end;
  CheckEquals('<none>', JsonValue(Body, 'v'));
end;

procedure TTestSessionFlow.SignedButUnknownIdIsNotAdopted;
var
  Chosen, Signed, Body: string;
  R: TCastaliaResponse;
begin
  Chosen := NewSessionId;
  Signed := SignCookieValue(FSessions.CookieName, Chosen, FKey);
  R := CallWith(Signed, '/id', '');
  try
    Body := R.Body;
  finally
    R.Free;
  end;
  Check(JsonValue(Body, 'id') <> Chosen, 'the store never saw that id');
  CheckEquals('true', JsonValue(Body, 'new'));
end;

procedure TTestSessionFlow.CookieIsNotResentWhenNothingChanged;
begin
  Text('/put', 'k=a|v=1');
  Text('/get', 'k=a');
  CheckEquals(0, FLastSetCookies.Count, 'same id, nothing to set');
end;

procedure TTestSessionFlow.FlashLastsOneRequest;
var
  Body: string;
begin
  Text('/flash', 'v=saved!');
  Body := Text('/get', 'k=x');
  CheckEquals('saved!', JsonValue(Body, 'flash'), 'visible on the next request');
  Body := Text('/get', 'k=x');
  CheckEquals('<none>', JsonValue(Body, 'flash'), 'and then gone');
end;

procedure TTestSessionFlow.FlashSurvivesRequestsThatSkipTheSession;
begin
  Text('/flash', 'v=hello');
  Text('/noop');                             { e.g. a stylesheet request }
  Text('/noop');
  CheckEquals('hello', JsonValue(Text('/get', 'k=x'), 'flash'));
end;

procedure TTestSessionFlow.RegenerateChangesTheIdKeepsTheData;
var
  Before, After: string;
begin
  Text('/put', 'k=cart|v=3 items');
  Before := CookieIdFromJar;
  Text('/login');
  After := CookieIdFromJar;
  Check(After <> '');
  Check(After <> Before, 'a new id after login');
  CheckEquals('3 items', JsonValue(Text('/get', 'k=cart'), 'v'));
  CheckEquals('ada', JsonValue(Text('/get', 'k=user'), 'v'));
end;

procedure TTestSessionFlow.OldIdStopsWorkingAfterRegenerate;
var
  OldJar, Body: string;
  R: TCastaliaResponse;
begin
  Text('/put', 'k=cart|v=1');
  OldJar := FJar;
  Text('/login');
  R := CallWith(OldJar, '/get', 'k=cart');
  try
    Body := R.Body;
  finally
    R.Free;
  end;
  CheckEquals('<none>', JsonValue(Body, 'v'), 'a stolen pre-login id is useless');
end;

procedure TTestSessionFlow.LogoutRemovesSessionAndCookie;
var
  OldJar, Body: string;
  R: TCastaliaResponse;
begin
  Text('/put', 'k=user|v=ada');
  OldJar := FJar;
  Text('/logout');
  Check(FLastSetCookies.Count = 1);
  Check(Pos('Max-Age=0', FLastSetCookies[0]) > 0, FLastSetCookies[0]);
  CheckEquals('', FJar, 'the browser dropped the cookie');
  CheckEquals(0, FMem.Count, 'nothing left on the server');
  R := CallWith(OldJar, '/get', 'k=user');
  try
    Body := R.Body;
  finally
    R.Free;
  end;
  CheckEquals('<none>', JsonValue(Body, 'v'));
end;

procedure TTestSessionFlow.NewRequestsAfterLogoutGetAFreshId;
var
  First: string;
begin
  Text('/put', 'k=a|v=1');
  First := CookieIdFromJar;
  Text('/logout');
  Text('/put', 'k=a|v=2');
  Check(CookieIdFromJar <> '');
  Check(CookieIdFromJar <> First);
end;

procedure TTestSessionFlow.EmptySessionIsNotStored;
begin
  Text('/get', 'k=a');                       { reads: loads a brand-new, empty session }
  CheckEquals(0, FMem.Count);
  CheckEquals(0, FLastSetCookies.Count, 'no cookie for an empty session');
end;

procedure TTestSessionFlow.ClearedSessionIsDeleted;
begin
  Text('/put', 'k=a|v=1');
  CheckEquals(1, FMem.Count);
  Text('/forget', 'k=a');
  CheckEquals(0, FMem.Count, 'last value removed: session deleted');
  Check(FLastSetCookies.Count = 1);
  Check(Pos('Max-Age=0', FLastSetCookies[0]) > 0);
  Text('/put', 'k=a|v=1');
  Text('/clear');
  CheckEquals(0, FMem.Count);
end;

procedure TTestSessionFlow.SessionIsSavedEvenWhenTheHandlerFails;
var
  R: TCastaliaResponse;
begin
  R := Call('/boom');
  try
    CheckEquals(500, R.Status);
  finally
    R.Free;
  end;
  CheckEquals('boom', JsonValue(Text('/get', 'k=before'), 'v'));
end;

procedure TTestSessionFlow.SecureOptionReachesTheCookie;
var
  O: TCookieOptions;
begin
  O := FSessions.CookieOptions;
  O.Secure := True;
  FSessions.CookieOptions := O;
  Text('/put', 'k=a|v=1');
  Check(Pos('Secure', FLastSetCookies[0]) > 0, FLastSetCookies[0]);
end;

procedure TTestSessionFlow.ExpiredSessionStartsNew;
var
  Mem: TMemorySessionStore;
begin
  FApp.Free;
  FSessions.Free;
  FStore := nil;
  Mem := TMemorySessionStore.Create(1);
  FStore := Mem;
  FSessions := TSessionManager.Create(FStore, FKey);
  FApp := TCastaliaApp.Create(0);
  FApp.Router.Use(FSessions.Middleware);
  FApp.AddFinisher(FSessions.Finish);
  FApp.Router.Get('/put', HPut);
  FApp.Router.Get('/get', HGet);
  FJar := '';
  Text('/put', 'k=a|v=1');
  CheckEquals('1', JsonValue(Text('/get', 'k=a'), 'v'));
  Sleep(2300);
  CheckEquals('<none>', JsonValue(Text('/get', 'k=a'), 'v'), 'idle timeout passed');
end;

{ ---- controller ---- }

procedure TWhoController.Index;
begin
  Session.Put('seen', 'yes');
  Respond(200, '{"cookie":"' + Cookie('x', 'none') + '","seen":"' + Session.Get('seen') + '"}');
end;

procedure TTestControllerSession.SetUp;
begin
  FApp := TCastaliaApp.Create(0);
  FSessions := TSessionManager.Create(TMemorySessionStore.Create(60), TestKey);
end;

procedure TTestControllerSession.TearDown;
begin
  FApp.Free;
  FSessions.Free;
end;

procedure TTestControllerSession.ControllerReachesTheSession;
var
  Req: TCastaliaRequest;
  Res: TCastaliaResponse;
begin
  FApp.Router.Use(FSessions.Middleware);
  FApp.AddFinisher(FSessions.Finish);
  FApp.Router.Get('/who', TWhoController, 'Index');
  Req := TCastaliaRequest.Create('GET', '/who', '', 'Cookie=x=hello');
  Res := TCastaliaResponse.Create;
  try
    FApp.Handle(Req, Res);
    CheckEquals(200, Res.Status, Res.Body);
    CheckEquals('{"cookie":"hello","seen":"yes"}', Res.Body);
    Check(Pos('castalia_session=', Res.Header('Set-Cookie')) = 1);
  finally
    Res.Free;
    Req.Free;
  end;
end;

procedure TTestControllerSession.WithoutMiddlewareItIsA500;
var
  Req: TCastaliaRequest;
  Res: TCastaliaResponse;
begin
  FApp.Router.Get('/who', TWhoController, 'Index');
  Req := TCastaliaRequest.Create('GET', '/who');
  Res := TCastaliaResponse.Create;
  try
    FApp.Handle(Req, Res);
    CheckEquals(500, Res.Status);
  finally
    Res.Free;
    Req.Free;
  end;
end;

initialization
  RegisterTest(TTestCrypto.Suite);
  RegisterTest(TTestCookies.Suite);
  RegisterTest(TTestSessionStores.Suite);
  RegisterTest(TTestSessionObject.Suite);
  RegisterTest(TTestSessionFlow.Suite);
  RegisterTest(TTestControllerSession.Suite);

end.
