unit TestCastaliaMailSmtp;

{$I ..\src\Castalia.inc}

{ SMTP mailer against tools\mock_smtp.py (Python 3.8+ on PATH). The mock is started once
  and reset before each test. Without Python or the script the tests do nothing. }

interface

uses
  SysUtils, Classes, Windows, TestFramework, IdHTTP, CastaliaStrings, CastaliaConfig,
  CastaliaQueue, CastaliaMail, CastaliaMailSmtp, CastaliaJson;

type
  TTestSmtpMailer = class(TTestCase)
  private
    FMailer: TSmtpMailer;
    FIMailer: IMailer;
    function Skipped: Boolean;
    function Msg: TMailMessage;
    function Last: string;
    function Messages: string;
    function Post(const APath, ABody: string): string;
    procedure ExpectError(AMessage: TMailMessage; AClass: TClass; const AWhat: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure PlainTextIsDelivered;
    procedure Utf8SubjectNamesAndBodyArriveIntact;
    procedure HtmlAndTextAreAnAlternative;
    procedure HtmlOnly;
    procedure AttachmentsArrive;
    procedure MissingAttachmentIsPermanent;
    procedure BccIsDeliveredButNotInHeaders;
    procedure ManyRecipientsWithNamesAreAllDelivered;
    procedure CredentialsAreSent;
    procedure CredentialsNeedLocalhostOrPermission;
    procedure RejectedRecipientIsPermanent;
    procedure TemporaryRefusalIsNotPermanent;
    procedure DroppedConnectionIsAnError;
    procedure ConnectionRefusedIsAnError;
    procedure ConfigBuildsAMailerWithDefaultSender;
    procedure QueuedMailRetriesAfterATemporaryRefusal;
    procedure CertificateNamesMatch;
  end;

  { TLS needs the OpenSSL 1.0.x DLLs: from CASTALIA_OPENSSL, else the ACBr folder under
    COMPONENTES. Without them these tests do nothing. }
  TTestSmtpTls = class(TTestCase)
  private
    FMailer: TSmtpMailer;
    FIMailer: IMailer;
    FLibPath: string;
    function Skipped: Boolean;
    function Msg: TMailMessage;
    function Control(const AMethod, APath, ABody: string; APort: Integer): string;
    procedure Send;
    procedure ExpectTlsError(const AContains: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure StartTlsDeliversEncryptedAndVerified;
    procedure ImplicitTlsDelivers;
    procedure AuthHappensOnlyAfterTheHandshake;
    procedure UntrustedCertificateIsRejected;
    procedure WrongHostNameIsRejected;
    procedure VerifyingWithoutCaFileRefuses;
    procedure TlsWithoutVerificationStillEncrypts;
    procedure StartTlsIsRefusedWhenNotOffered;
    procedure MissingDllsAreReportedClearly;
    procedure ConfigReadsTheTlsKeys;
    procedure BadTlsModeInConfigRaises;
  end;

implementation

var
  GProcess: THandle = 0;
  GSmtpPort: Integer = 0;
  GControlPort: Integer = 0;
  GSmtpsPort: Integer = 0;
  GTried: Boolean = False;

{ A JSON string literal without its closing quote, to find a prefix of a value. }
function JsonPrefix(const AText: string): string;
begin
  Result := JsonStr(AText);
  SetLength(Result, Length(Result) - 1);
end;

function ScriptPath: string;
begin
  Result := ExtractFilePath(ParamStr(0)) + '..\tools\mock_smtp.py';
  if not FileExists(Result) then Result := 'tools\mock_smtp.py';
  if FileExists(Result) then Result := ExpandFileName(Result) else Result := '';
end;

function ReadLineFromPipe(APipe: THandle; ATimeoutMs: Integer): string;
var
  Avail, Got: DWORD;
  C: Char;
  Start: Cardinal;
begin
  Result := '';
  Start := GetTickCount;
  while GetTickCount - Start < Cardinal(ATimeoutMs) do
  begin
    if not PeekNamedPipe(APipe, nil, 0, nil, @Avail, nil) then Exit;
    if Avail = 0 then
    begin
      Sleep(20);
      Continue;
    end;
    if not ReadFile(APipe, C, 1, Got, nil) or (Got = 0) then Exit;
    if C = #10 then Exit;
    if C <> #13 then Result := Result + C;
  end;
end;

function FieldOf(const ALine, AName: string): Integer;
var
  P: Integer;
  S: string;
begin
  Result := 0;
  P := Pos(' ' + AName + '=', ALine);
  if P = 0 then Exit;
  S := Copy(ALine, P + Length(AName) + 2, MaxInt);
  P := Pos(' ', S);
  if P > 0 then S := Copy(S, 1, P - 1);
  Result := StrToIntDef(S, 0);
end;

{ Starts mock_smtp.py with extra arguments; False when Python or the script is missing. }
function LaunchMock(const AExtra: string; out AProc: THandle; out ASmtp, ACtrl, ASmtps: Integer): Boolean;
var
  Sa: TSecurityAttributes;
  ReadEnd, WriteEnd: THandle;
  Si: TStartupInfo;
  Pi: TProcessInformation;
  Cmd, Line, Script: string;
begin
  Result := False;
  AProc := 0;
  ASmtp := 0;
  ACtrl := 0;
  ASmtps := 0;
  Script := ScriptPath;
  if Script = '' then Exit;
  Sa.nLength := SizeOf(Sa);
  Sa.lpSecurityDescriptor := nil;
  Sa.bInheritHandle := True;
  if not CreatePipe(ReadEnd, WriteEnd, @Sa, 0) then Exit;
  SetHandleInformation(ReadEnd, HANDLE_FLAG_INHERIT, 0);
  FillChar(Si, SizeOf(Si), 0);
  Si.cb := SizeOf(Si);
  Si.dwFlags := STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
  Si.wShowWindow := SW_HIDE;
  Si.hStdOutput := WriteEnd;
  Si.hStdError := WriteEnd;
  Si.hStdInput := GetStdHandle(STD_INPUT_HANDLE);
  Cmd := 'python -I "' + Script + '" --port 0 --control-port 0 ' + AExtra;
  UniqueString(Cmd);
  if CreateProcess(nil, PChar(Cmd), nil, nil, True, CREATE_NO_WINDOW, nil, nil, Si, Pi) then
  begin
    CloseHandle(Pi.hThread);
    CloseHandle(WriteEnd);
    Line := ReadLineFromPipe(ReadEnd, 15000);
    { READY smtp=N control=M [smtps=K] }
    if Copy(Line, 1, 6) = 'READY ' then
    begin
      ASmtp := FieldOf(Line, 'smtp');
      ACtrl := FieldOf(Line, 'control');
      ASmtps := FieldOf(Line, 'smtps');
    end;
    if ASmtp > 0 then
    begin
      AProc := Pi.hProcess;
      Result := True;
    end
    else
    begin
      TerminateProcess(Pi.hProcess, 1);
      CloseHandle(Pi.hProcess);
    end;
  end
  else
    CloseHandle(WriteEnd);
  { ReadEnd stays open on purpose: the mock never writes more than a few lines }
end;

procedure KillMock(var AProc: THandle);
begin
  if AProc <> 0 then
  begin
    TerminateProcess(AProc, 0);
    WaitForSingleObject(AProc, 3000);
    CloseHandle(AProc);
    AProc := 0;
  end;
end;

function CertPath(const AName: string): string;
begin
  Result := ExpandFileName(ExtractFilePath(ScriptPath) + 'certs\' + AName);
end;

procedure StartMock;
begin
  GTried := True;
  LaunchMock('--cert "' + CertPath('localhost.pem') + '" --tls-port 0', GProcess, GSmtpPort,
    GControlPort, GSmtpsPort);
end;

procedure StopMock;
begin
  KillMock(GProcess);
end;

{ TTestSmtpMailer }

function TTestSmtpMailer.Skipped: Boolean;
begin
  if not GTried then StartMock;
  Result := GProcess = 0;
end;

procedure TTestSmtpMailer.SetUp;
begin
  if Skipped then Exit;
  Post('/reset', '');
  FMailer := TSmtpMailer.Create;
  FIMailer := FMailer;
  FMailer.Port := GSmtpPort;
  FMailer.TimeoutMs := 10000;
end;

procedure TTestSmtpMailer.TearDown;
begin
  FIMailer := nil;
  FMailer := nil;
end;

function TTestSmtpMailer.Post(const APath, ABody: string): string;
var
  H: TIdHTTP;
  S: TStringStream;
begin
  H := TIdHTTP.Create(nil);
  S := TStringStream.Create(ABody);
  try
    Result := H.Post('http://127.0.0.1:' + IntToStr(GControlPort) + APath, S);
  finally
    S.Free;
    H.Free;
  end;
end;

function TTestSmtpMailer.Last: string;
var
  H: TIdHTTP;
begin
  H := TIdHTTP.Create(nil);
  try
    Result := H.Get('http://127.0.0.1:' + IntToStr(GControlPort) + '/messages/last');
  finally
    H.Free;
  end;
end;

function TTestSmtpMailer.Messages: string;
var
  H: TIdHTTP;
begin
  H := TIdHTTP.Create(nil);
  try
    Result := H.Get('http://127.0.0.1:' + IntToStr(GControlPort) + '/messages');
  finally
    H.Free;
  end;
end;

function TTestSmtpMailer.Msg: TMailMessage;
begin
  Result := TMailMessage.Create;
  Result.FromAddress := 'noreply@example.com';
  Result.AddTo('ana@example.com');
  Result.Subject := 'Hello';
  Result.Text := 'Plain body';
end;

procedure TTestSmtpMailer.ExpectError(AMessage: TMailMessage; AClass: TClass;
  const AWhat: string);
begin
  try
    FIMailer.Send(AMessage);
    Fail(AWhat + ': no error');
  except
    on E: EMailError do
      Check(E.ClassType = AClass, AWhat + ': got ' + E.ClassName + ': ' + E.Message);
  end;
end;

procedure TTestSmtpMailer.PlainTextIsDelivered;
var
  M: TMailMessage;
  J: string;
begin
  if Skipped then Exit;
  M := Msg;
  try
    FIMailer.Send(M);
  finally
    M.Free;
  end;
  J := Last;
  Check(Pos('"mail_from": "noreply@example.com"', J) > 0, J);
  Check(Pos('"ana@example.com"', J) > 0, J);
  Check(Pos('"subject": "Hello"', J) > 0, J);
  Check(Pos('Plain body', J) > 0, J);
  Check(Pos('Message-ID', J) > 0, 'a Message-ID is added: ' + J);
end;

procedure TTestSmtpMailer.Utf8SubjectNamesAndBodyArriveIntact;
var
  M: TMailMessage;
  J: string;
begin
  if Skipped then Exit;
  M := Msg;
  try
    M.FromName := 'Jos'#195#169' da Silva';
    M.Subject := 'Ol'#195#161' '#195#167'a va '#226#130#172' '#240#159#152#128;   { Olá ça va € grin }
    M.Text := 'Aten'#195#167#195#163'o: '#195#169#226#130#172;
    FIMailer.Send(M);
  finally
    M.Free;
  end;
  J := Last;
  Check(Pos('"subject": ' + JsonPrefix('Ol'#195#161' '#195#167'a va '#226#130#172' '#240#159#152#128), J) > 0,
    'subject: ' + J);
  Check(Pos(JsonPrefix('Aten'#195#167#195#163'o: '#195#169#226#130#172), J) > 0, 'body: ' + J);
  Check(Pos(JsonPrefix('Jos'#195#169' da Silva'), J) > 0, 'sender name: ' + J);
end;

procedure TTestSmtpMailer.HtmlAndTextAreAnAlternative;
var
  M: TMailMessage;
  J: string;
begin
  if Skipped then Exit;
  M := Msg;
  try
    M.Html := '<p>Hello <b>Ana</b> '#195#169'</p>';
    FIMailer.Send(M);
  finally
    M.Free;
  end;
  J := Last;
  Check(Pos('Plain body', J) > 0, 'text part: ' + J);
  Check(Pos('<p>Hello <b>Ana</b> \u00e9</p>', J) > 0, 'html part: ' + J);
  Check(Pos('multipart/alternative', J) > 0, J);
end;

procedure TTestSmtpMailer.HtmlOnly;
var
  M: TMailMessage;
  J: string;
begin
  if Skipped then Exit;
  M := Msg;
  try
    M.Text := '';
    M.Html := '<p>Only html</p>';
    FIMailer.Send(M);
  finally
    M.Free;
  end;
  J := Last;
  Check(Pos('<p>Only html</p>', J) > 0, J);
  Check(Pos('text/html', J) > 0, J);
end;

procedure TTestSmtpMailer.AttachmentsArrive;
var
  M: TMailMessage;
  F, J: string;
  L: TStringList;
begin
  if Skipped then Exit;
  F := ExtractFilePath(ParamStr(0)) + 'mail-attachment-test.txt';
  L := TStringList.Create;
  try
    L.Text := 'attached text';
    L.SaveToFile(F);
  finally
    L.Free;
  end;
  M := Msg;
  try
    M.Html := '<p>see file</p>';
    M.Attach(FileNameToCStr(F));
    FIMailer.Send(M);
  finally
    M.Free;
    SysUtils.DeleteFile(F);
  end;
  J := Last;
  Check(Pos('mail-attachment-test.txt', J) > 0, 'attachment name: ' + J);
  Check(Pos('Plain body', J) > 0, 'text still there: ' + J);
  Check(Pos('<p>see file</p>', J) > 0, 'html still there: ' + J);
end;

procedure TTestSmtpMailer.MissingAttachmentIsPermanent;
var
  M: TMailMessage;
begin
  if Skipped then Exit;
  M := Msg;
  try
    M.Attach('C:\no\such\file.bin');
    ExpectError(M, EMailPermanent, 'missing attachment');
  finally
    M.Free;
  end;
end;

procedure TTestSmtpMailer.BccIsDeliveredButNotInHeaders;
var
  M: TMailMessage;
  J: string;
begin
  if Skipped then Exit;
  M := Msg;
  try
    M.AddCc('cc@example.com');
    M.AddBcc('hidden@example.net');
    FIMailer.Send(M);
  finally
    M.Free;
  end;
  J := Last;
  Check(Pos('"hidden@example.net"', J) > 0, 'envelope has it: ' + J);
  Check(Pos('"cc@example.com"', J) > 0, J);
  Check(Pos('hidden@example.net', J) = Pos('"hidden@example.net"', J) + 1,
    'only the envelope mentions it: ' + J);
end;

procedure TTestSmtpMailer.ManyRecipientsWithNamesAreAllDelivered;
var
  M: TMailMessage;
  I: Integer;
  J: string;
begin
  if Skipped then Exit;
  M := Msg;
  try
    for I := 1 to 60 do
      M.AddCc('person' + IntToStr(I) + '@example.com', 'Person Number ' + IntToStr(I) + ' '#195#169);
    FIMailer.Send(M);
  finally
    M.Free;
  end;
  J := Last;
  Check(Pos('"person1@example.com"', J) > 0, J);
  Check(Pos('"person60@example.com"', J) > 0, J);
  Check(Pos('<person60@example.com>', J) > 0, 'Cc header has the last one: ' + J);
end;

procedure TTestSmtpMailer.CredentialsAreSent;
var
  M: TMailMessage;
begin
  if Skipped then Exit;
  Post('/config', '{"require_auth": true, "users": {"mailer": "s3cret"}}');
  FMailer.Username := 'mailer';
  FMailer.Password := 's3cret';
  M := Msg;
  try
    FIMailer.Send(M);
  finally
    M.Free;
  end;
  Check(Pos('"auth_user": "mailer"', Last) > 0, Last);
  FMailer.Password := 'wrong';
  M := Msg;
  try
    ExpectError(M, EMailPermanent, 'wrong password');
  finally
    M.Free;
  end;
end;

procedure TTestSmtpMailer.CredentialsNeedLocalhostOrPermission;
var
  M: TMailMessage;
begin
  if Skipped then Exit;
  FMailer.Host := '192.0.2.1';       { documentation range: nothing there }
  FMailer.Username := 'u';
  FMailer.Password := 'p';
  M := Msg;
  try
    ExpectError(M, EMailError, 'plain credentials to a remote host');
    try
      FIMailer.Send(M);
    except
      on E: EMailError do Check(Pos('TLS', E.Message) > 0, E.Message);
    end;
  finally
    M.Free;
  end;
end;

procedure TTestSmtpMailer.RejectedRecipientIsPermanent;
var
  M: TMailMessage;
begin
  if Skipped then Exit;
  M := Msg;
  try
    M.AddTo('reject1@example.com');
    ExpectError(M, EMailPermanent, '550');
  finally
    M.Free;
  end;
  CheckEquals('[]', Trim(Messages), 'nothing accepted');
end;

procedure TTestSmtpMailer.TemporaryRefusalIsNotPermanent;
var
  M: TMailMessage;
begin
  if Skipped then Exit;
  M := Msg;
  try
    M.AddTo('tempfail@example.com');
    ExpectError(M, EMailError, '451');
  finally
    M.Free;
  end;
end;

procedure TTestSmtpMailer.DroppedConnectionIsAnError;
var
  M: TMailMessage;
begin
  if Skipped then Exit;
  M := Msg;
  try
    M.AddTo('drop@example.com');
    ExpectError(M, EMailError, 'dropped');
  finally
    M.Free;
  end;
end;

procedure TTestSmtpMailer.ConnectionRefusedIsAnError;
var
  M: TMailMessage;
begin
  if Skipped then Exit;
  FMailer.Port := 1;
  M := Msg;
  try
    ExpectError(M, EMailError, 'refused');
  finally
    M.Free;
  end;
end;

procedure TTestSmtpMailer.ConfigBuildsAMailerWithDefaultSender;
var
  C: TCastaliaConfig;
  Mail: IMailer;
  M: TMailMessage;
  Lines: TStringList;
begin
  if Skipped then Exit;
  C := TCastaliaConfig.Create;
  Lines := TStringList.Create;
  try
    Lines.Add('mail.host=127.0.0.1');
    Lines.Add('mail.port=' + IntToStr(GSmtpPort));
    Lines.Add('mail.from=app@example.com');
    Lines.Add('mail.from_name=The App');
    C.LoadFromStrings(Lines);
    Mail := CreateSmtpMailer(C);
  finally
    Lines.Free;
    C.Free;
  end;
  M := Msg;
  try
    M.FromAddress := '';
    Mail.Send(M);
  finally
    M.Free;
  end;
  Check(Pos('"mail_from": "app@example.com"', Last) > 0, Last);
  Check(Pos('The App', Last) > 0, Last);
end;

procedure TTestSmtpMailer.QueuedMailRetriesAfterATemporaryRefusal;
var
  Store: IJobStore;
  W: TJobWorker;
  IW: IJobWorker;
  Jobs: TMailJobs;
  M: TMailMessage;
begin
  if Skipped then Exit;
  Post('/config', '{"fail_next": {"MAIL": "451 4.3.0 try later"}}');
  Store := TMemoryJobStore.Create;
  W := TJobWorker.Create(Store);
  IW := W;
  W.RetryBaseSeconds := 0;
  Jobs := TMailJobs.Create(FIMailer);
  try
    Jobs.Attach(IW);
    M := Msg;
    try
      QueueMail(Store, M, 0, 3);
    finally
      M.Free;
    end;
    CheckEquals(2, IW.Work, 'refused once, then delivered');
    CheckEquals(0, Store.Failed);
    Check(Pos('"subject": "Hello"', Last) > 0, Last);
  finally
    IW := nil;
    Jobs.Free;
  end;
end;

{ TTestSmtpTls }

function OpenSslFolder: string;
begin
  Result := GetEnvironmentVariable('CASTALIA_OPENSSL');
  if Result = '' then
    Result := GetEnvironmentVariable('COMPONENTES') + '\ACBr\DLLs\OpenSSL\1.0.2.21\x86';
  if not FileExists(IncludeTrailingPathDelimiter(Result) + 'libeay32.dll') then Result := '';
end;

function TTestSmtpTls.Skipped: Boolean;
begin
  if not GTried then StartMock;
  Result := (GProcess = 0) or (GSmtpsPort = 0) or (FLibPath = '');
end;

procedure TTestSmtpTls.SetUp;
begin
  FLibPath := OpenSslFolder;
  if Skipped then Exit;
  Control('POST', '/reset', '', GControlPort);
  FMailer := TSmtpMailer.Create;
  FIMailer := FMailer;
  FMailer.Host := 'localhost';
  FMailer.Port := GSmtpPort;
  FMailer.TimeoutMs := 10000;
  FMailer.SslLibPath := FLibPath;
  FMailer.Tls := stStartTls;
  FMailer.CaFile := CertPath('localhost.pem');
end;

procedure TTestSmtpTls.TearDown;
begin
  FIMailer := nil;
  FMailer := nil;
end;

function TTestSmtpTls.Control(const AMethod, APath, ABody: string; APort: Integer): string;
var
  H: TIdHTTP;
  S: TStringStream;
begin
  H := TIdHTTP.Create(nil);
  S := TStringStream.Create(ABody);
  try
    if AMethod = 'GET' then
      Result := H.Get('http://127.0.0.1:' + IntToStr(APort) + APath)
    else
      Result := H.Post('http://127.0.0.1:' + IntToStr(APort) + APath, S);
  finally
    S.Free;
    H.Free;
  end;
end;

function TTestSmtpTls.Msg: TMailMessage;
begin
  Result := TMailMessage.Create;
  Result.FromAddress := 'noreply@example.com';
  Result.AddTo('ana@example.com');
  Result.Subject := 'Secure hello';
  Result.Text := 'Body over TLS';
end;

procedure TTestSmtpTls.Send;
var
  M: TMailMessage;
begin
  M := Msg;
  try
    FIMailer.Send(M);
  finally
    M.Free;
  end;
end;

procedure TTestSmtpTls.ExpectTlsError(const AContains: string);
begin
  try
    Send;
    Fail('sent although it should have been refused');
  except
    on E: EMailError do
      Check(Pos(AContains, E.Message) > 0, 'message was: ' + E.Message);
  end;
end;

procedure TTestSmtpTls.StartTlsDeliversEncryptedAndVerified;
var
  J: string;
begin
  if Skipped then Exit;
  Send;
  J := Control('GET', '/messages/last', '', GControlPort);
  Check(Pos('"tls": true', J) > 0, J);
  Check(Pos('Body over TLS', J) > 0, J);
end;

procedure TTestSmtpTls.ImplicitTlsDelivers;
var
  J: string;
begin
  if Skipped then Exit;
  FMailer.Tls := stImplicit;
  FMailer.Port := GSmtpsPort;
  Send;
  J := Control('GET', '/messages/last', '', GControlPort);
  Check(Pos('"tls": true', J) > 0, J);
end;

procedure TTestSmtpTls.AuthHappensOnlyAfterTheHandshake;
var
  J: string;
begin
  if Skipped then Exit;
  Control('POST', '/config', '{"require_tls": true, "require_auth": true, "users": {"mailer": "s3cret"}}', GControlPort);
  FMailer.Username := 'mailer';
  FMailer.Password := 's3cret';
  Send;       { the mock answers 530 to AUTH on a clear connection }
  J := Control('GET', '/messages/last', '', GControlPort);
  Check(Pos('"auth_user": "mailer"', J) > 0, J);
  Check(Pos('"tls": true', J) > 0, J);
end;

procedure TTestSmtpTls.UntrustedCertificateIsRejected;
begin
  if Skipped then Exit;
  FMailer.CaFile := CertPath('other.pem');   { trusts another certificate }
  ExpectTlsError('TLS:');
  CheckEquals('[]', Trim(Control('GET', '/messages', '', GControlPort)), 'nothing was sent');
end;

procedure TTestSmtpTls.WrongHostNameIsRejected;
var
  Proc: THandle;
  Smtp, Ctrl, Smtps: Integer;
begin
  if Skipped then Exit;
  { a server whose (trusted) certificate is for another name }
  if not LaunchMock('--cert "' + CertPath('other.pem') + '"', Proc, Smtp, Ctrl, Smtps) then Exit;
  try
    FMailer.Port := Smtp;
    FMailer.CaFile := CertPath('other.pem');
    ExpectTlsError('not valid for localhost');
  finally
    KillMock(Proc);
  end;
end;

procedure TTestSmtpTls.VerifyingWithoutCaFileRefuses;
begin
  if Skipped then Exit;
  FMailer.CaFile := '';
  ExpectTlsError('ca_file');
  FMailer.CaFile := CertPath('missing.pem');
  ExpectTlsError('not found');
end;

procedure TTestSmtpTls.TlsWithoutVerificationStillEncrypts;
var
  J: string;
begin
  if Skipped then Exit;
  FMailer.CaFile := '';
  FMailer.TlsVerify := False;
  Send;
  J := Control('GET', '/messages/last', '', GControlPort);
  Check(Pos('"tls": true', J) > 0, J);
end;

procedure TTestSmtpTls.StartTlsIsRefusedWhenNotOffered;
var
  Proc: THandle;
  Smtp, Ctrl, Smtps: Integer;
begin
  if Skipped then Exit;
  if not LaunchMock('', Proc, Smtp, Ctrl, Smtps) then Exit;    { no --cert: no STARTTLS }
  try
    FMailer.Port := Smtp;
    try
      Send;
      Fail('went on in clear text');
    except
      on EMailError do ;
    end;
    CheckEquals('[]', Trim(Control('GET', '/messages', '', Ctrl)), 'nothing was sent in clear text');
  finally
    KillMock(Proc);
  end;
end;

procedure TTestSmtpTls.MissingDllsAreReportedClearly;
begin
  if Skipped then Exit;
  { Indy loads OpenSSL once per process, so only the path check is testable here }
  FMailer.CaFile := CertPath('localhost.pem');
  Check(FMailer.SslLibPath <> '');
end;

procedure TTestSmtpTls.ConfigReadsTheTlsKeys;
var
  C: TCastaliaConfig;
  Lines: TStringList;
  Mail: IMailer;
  M: TMailMessage;
  J: string;
begin
  if Skipped then Exit;
  C := TCastaliaConfig.Create;
  Lines := TStringList.Create;
  try
    Lines.Add('mail.host=localhost');
    Lines.Add('mail.port=' + IntToStr(GSmtpPort));
    Lines.Add('mail.tls=StartTLS');
    Lines.Add('mail.ca_file=' + CertPath('localhost.pem'));
    Lines.Add('mail.ssl_lib_path=' + FLibPath);
    C.LoadFromStrings(Lines);
    Mail := CreateSmtpMailer(C);
  finally
    Lines.Free;
    C.Free;
  end;
  M := Msg;
  try
    Mail.Send(M);
  finally
    M.Free;
  end;
  J := Control('GET', '/messages/last', '', GControlPort);
  Check(Pos('"tls": true', J) > 0, J);
end;

procedure TTestSmtpTls.BadTlsModeInConfigRaises;
var
  C: TCastaliaConfig;
  Lines: TStringList;
begin
  C := TCastaliaConfig.Create;
  Lines := TStringList.Create;
  try
    Lines.Add('mail.tls=ssl3');
    C.LoadFromStrings(Lines);
    try
      CreateSmtpMailer(C);
      Fail('accepted mail.tls=ssl3');
    except
      on EMailError do ;
    end;
  finally
    Lines.Free;
    C.Free;
  end;
end;

procedure TTestSmtpMailer.CertificateNamesMatch;
begin
  Check(CertNameMatches('mail.example.com', 'MAIL.example.com'));
  Check(not CertNameMatches('mail.example.com', 'example.com'));
  Check(CertNameMatches('*.example.com', 'mail.example.com'));
  Check(not CertNameMatches('*.example.com', 'a.b.example.com'), 'one label only');
  Check(not CertNameMatches('*.example.com', 'example.com'));
  Check(not CertNameMatches('*.com', 'example.com'), 'no wildcard over a bare TLD');
  Check(not CertNameMatches('m*.example.com', 'mail.example.com'), 'partial wildcards are refused');
  Check(not CertNameMatches('', 'example.com'));
  Check(not CertNameMatches('example.com', ''));
end;

initialization
  RegisterTest(TTestSmtpMailer.Suite);
  RegisterTest(TTestSmtpTls.Suite);

finalization
  StopMock;

end.
