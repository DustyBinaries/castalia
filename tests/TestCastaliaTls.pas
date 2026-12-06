unit TestCastaliaTls;

{ HTTPS of TCastaliaApp against a live server on localhost. Skipped (passes without
  checking) when the OpenSSL 1.0.x DLLs are not found: see TestCastaliaMailSmtp. }

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, Windows, TestFramework, IdHTTP, IdTCPClient, IdSSLOpenSSL,
  IdException, CastaliaHttp, CastaliaApp, CastaliaConfig;

type
  TTestTls = class(TTestCase)
  private
    FApp: TCastaliaApp;
    FPort: Word;
    FLib: string;
    LastHsts: string;
    procedure Hello(Req: TCastaliaRequest; Res: TCastaliaResponse);
    function StartTls(AHsts: Integer = 0): Boolean;
    function Get(const AUrl, ACa: string): string;
    function Client(const ACa: string; out AIO: TIdSSLIOHandlerSocketOpenSSL): TIdHTTP;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure ServesHttpsAndKnowsItIsSecure;
    procedure HstsOnlyWhenAsked;
    procedure ClientThatDoesNotTrustTheCertificateIsRefused;
    procedure PlainHttpToTheTlsPortDoesNotHurtTheServer;
    procedure MissingFilesAndDllsRaiseInsteadOfServingPlain;
    procedure ConfigEnablesTls;
    procedure PlainAppIsNotSecure;
  end;

implementation

function OpenSslFolder: string;
begin
  Result := GetEnvironmentVariable('CASTALIA_OPENSSL');
  if Result = '' then
    Result := GetEnvironmentVariable('COMPONENTES') + '\ACBr\DLLs\OpenSSL\1.0.2.21\x86';
  if not FileExists(IncludeTrailingPathDelimiter(Result) + 'libeay32.dll') then Result := '';
end;

function CertPath(const AName: string): string;
begin
  Result := ExpandFileName(ExtractFilePath(ParamStr(0)) + '..\tools\certs\' + AName);
end;

procedure TTestTls.SetUp;
begin
  FLib := OpenSslFolder;
  FApp := TCastaliaApp.Create(0);
  FApp.Router.Get('/hello', Hello);
end;

procedure TTestTls.TearDown;
begin
  FApp.Free;
end;

procedure TTestTls.Hello(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  if Req.IsSecure then Res.Text(200, 'secure') else Res.Text(200, 'plain');
end;

{ Finds a free port by trying; False when OpenSSL is not available (test skipped). }
function TTestTls.StartTls(AHsts: Integer): Boolean;
var
  Try_: Integer;
begin
  Result := False;
  if FLib = '' then Exit;
  Randomize;
  for Try_ := 1 to 20 do
  begin
    FPort := 38000 + Random(2000);
    FApp.Free;
    FApp := TCastaliaApp.Create(FPort);
    FApp.Router.Get('/hello', Hello);
    FApp.HstsMaxAge := AHsts;
    FApp.EnableTls(CertPath('localhost.pem'), CertPath('localhost.pem'), '', FLib);
    try
      FApp.Start;
      Result := True;
      Exit;
    except
      on E: EIdException do ;      { port taken: try another }
    end;
  end;
  Fail('no free port');
end;

function TTestTls.Client(const ACa: string; out AIO: TIdSSLIOHandlerSocketOpenSSL): TIdHTTP;
begin
  Result := TIdHTTP.Create(nil);
  AIO := TIdSSLIOHandlerSocketOpenSSL.Create(Result);
  AIO.SSLOptions.Method := sslvTLSv1_2;
  AIO.SSLOptions.SSLVersions := [sslvTLSv1_1, sslvTLSv1_2];
  AIO.SSLOptions.Mode := sslmClient;
  AIO.SSLOptions.RootCertFile := ACa;
  AIO.SSLOptions.VerifyMode := [sslvrfPeer];
  AIO.SSLOptions.VerifyDepth := 9;
  Result.IOHandler := AIO;
  Result.ConnectTimeout := 5000;
  Result.ReadTimeout := 5000;
end;

function TTestTls.Get(const AUrl, ACa: string): string;
var
  H: TIdHTTP;
  IO: TIdSSLIOHandlerSocketOpenSSL;
begin
  H := Client(ACa, IO);
  try
    Result := H.Get(AUrl);
    LastHsts := H.Response.RawHeaders.Values['Strict-Transport-Security'];
  finally
    H.Free;
  end;
end;

procedure TTestTls.ServesHttpsAndKnowsItIsSecure;
begin
  if not StartTls then Exit;
  Check(FApp.Secure);
  CheckEquals('secure', Get('https://127.0.0.1:' + IntToStr(FPort) + '/hello', CertPath('localhost.pem')));
end;

procedure TTestTls.HstsOnlyWhenAsked;
begin
  if not StartTls(0) then Exit;
  Get('https://127.0.0.1:' + IntToStr(FPort) + '/hello', CertPath('localhost.pem'));
  CheckEquals('', LastHsts);
  FApp.Stop;
  StartTls(31536000);
  Get('https://127.0.0.1:' + IntToStr(FPort) + '/hello', CertPath('localhost.pem'));
  CheckEquals('max-age=31536000', LastHsts);
end;

procedure TTestTls.ClientThatDoesNotTrustTheCertificateIsRefused;
begin
  if not StartTls then Exit;
  try
    Get('https://127.0.0.1:' + IntToStr(FPort) + '/hello', CertPath('other.pem'));
    Fail('accepted a certificate it does not trust');
  except
    on E: EIdException do ;
    on E: Exception do
      if E is ETestFailure then raise;
  end;
end;

procedure TTestTls.PlainHttpToTheTlsPortDoesNotHurtTheServer;
var
  H: TIdHTTP;
begin
  if not StartTls then Exit;
  H := TIdHTTP.Create(nil);
  try
    H.ConnectTimeout := 3000;
    H.ReadTimeout := 3000;
    try
      H.Get('http://127.0.0.1:' + IntToStr(FPort) + '/hello');
      Fail('plain http answered on the TLS port');
    except
      on E: ETestFailure do raise;
      on E: Exception do ;
    end;
  finally
    H.Free;
  end;
  CheckEquals('secure', Get('https://127.0.0.1:' + IntToStr(FPort) + '/hello', CertPath('localhost.pem')));
end;

procedure TTestTls.MissingFilesAndDllsRaiseInsteadOfServingPlain;
begin
  try
    FApp.EnableTls(CertPath('nope.pem'), CertPath('localhost.pem'));
    Fail('missing cert');
  except
    on E: ETlsError do Check(Pos('certificate', E.Message) > 0, E.Message);
  end;
  try
    FApp.EnableTls(CertPath('localhost.pem'), CertPath('nope.pem'));
    Fail('missing key');
  except
    on E: ETlsError do Check(Pos('key', E.Message) > 0, E.Message);
  end;
  Check(not FApp.Secure, 'still plain');
end;

procedure TTestTls.ConfigEnablesTls;
var
  C: TCastaliaConfig;
  L: TStringList;
begin
  if FLib = '' then Exit;
  C := TCastaliaConfig.Create;
  L := TStringList.Create;
  try
    CheckFalse(EnableTlsFromConfig(FApp, C), 'no tls.cert: nothing to do');
    L.Add('tls.cert=' + CertPath('localhost.pem'));
    L.Add('tls.ssl_lib_path=' + FLib);
    L.Add('tls.hsts_max_age=600');
    C.LoadFromStrings(L);
    Check(EnableTlsFromConfig(FApp, C));
    Check(FApp.Secure);
    CheckEquals(600, FApp.HstsMaxAge);
  finally
    L.Free;
    C.Free;
  end;
end;

procedure TTestTls.PlainAppIsNotSecure;
begin
  Check(not FApp.Secure);
end;

initialization
  RegisterTest(TTestTls.Suite);

end.
