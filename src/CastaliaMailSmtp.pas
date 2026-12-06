unit CastaliaMailSmtp;

{$I Castalia.inc}

{ SMTP mailer on Indy's TIdSMTP (see docs/mail.md). One connection per message, opened
  and closed inside Send, so a mailer is safe to share between threads and a queue
  worker. Needs Indy 10 on the search path (not pulled in by CastaliaMail).

      Mailer := TSmtpMailer.Create;            // hold it in an IMailer
      TSmtpMailer(...)  or  CreateSmtpMailer(Config)

  Settings (CreateSmtpMailer / AddSmtpMailer read them once):
      mail.host           default 127.0.0.1
      mail.port           default 25
      mail.user, mail.password   AUTH PLAIN/LOGIN when a user is set
      mail.from, mail.from_name  the DefaultFrom used by messages without a sender
      mail.timeout_ms     connect and read timeout, default 15000
      mail.helo           name for EHLO, default "localhost"
      mail.allow_plain_auth      see below

      mail.tls            none (default) | starttls (port 587) | implicit (port 465)
      mail.tls_verify     default true: check the server certificate
      mail.ca_file        PEM file with the trusted CA certificates (needed to verify)
      mail.ssl_lib_path   folder with libeay32.dll and ssleay32.dll (OpenSSL 1.0.x)

  TLS uses Indy's OpenSSL handler, so it needs the 32-bit OpenSSL 1.0.x DLLs (TLS 1.1 and
  1.2 are enabled, older protocols are not); their folder is process-wide (it is passed to
  Indy once). "starttls" refuses to go on when the server does not offer it, and
  credentials are sent only after the handshake. Verification checks the chain against
  ca_file and the host name (alternative names, else the CN; "*." wildcards match one
  label). There is no system certificate store on Delphi 7: without ca_file a verifying
  mailer refuses to connect, and tls_verify=false (encryption without identity, open to a
  man in the middle) must be asked for.

  Without TLS a mailer with a user name refuses to connect to anything but the local
  machine unless AllowPlainAuth is set, because the password would cross the network in
  clear text. Use that for a relay on a trusted network.

  Errors: a 5xx reply from the server raises EMailPermanent (the queue then stops
  retrying), anything else (refused connection, timeout, 4xx) raises EMailError and a
  queued job is retried. If the server refuses one recipient the whole message is
  refused. }

interface

uses
  SysUtils, Classes, CastaliaStrings, CastaliaConfig, CastaliaContainer, CastaliaMail;

const
  DefaultSmtpPort = 25;
  DefaultSmtpTimeoutMs = 15000;

type
  TSmtpTls = (stNone, stStartTls, stImplicit);

  TSmtpMailer = class(TMailerBase)
  private
    FHost: string;
    FPort: Integer;
    FUsername: string;
    FPassword: string;
    FTimeoutMs: Integer;
    FHeloName: string;
    FAllowPlainAuth: Boolean;
    FTls: TSmtpTls;
    FTlsVerify: Boolean;
    FCaFile: string;
    FSslLibPath: string;
  protected
    procedure DoSend(AMessage: TMailMessage); override;
  public
    constructor Create;
    property Host: string read FHost write FHost;
    property Port: Integer read FPort write FPort;
    property Username: string read FUsername write FUsername;
    property Password: string read FPassword write FPassword;
    property TimeoutMs: Integer read FTimeoutMs write FTimeoutMs;
    property HeloName: string read FHeloName write FHeloName;
    property AllowPlainAuth: Boolean read FAllowPlainAuth write FAllowPlainAuth;
    property Tls: TSmtpTls read FTls write FTls;
    { Default True. False encrypts without checking who answers. }
    property TlsVerify: Boolean read FTlsVerify write FTlsVerify;
    { PEM file of trusted CA certificates (a self-signed server certificate can be its own). }
    property CaFile: string read FCaFile write FCaFile;
    { Folder of libeay32.dll/ssleay32.dll; empty = the usual DLL search. }
    property SslLibPath: string read FSslLibPath write FSslLibPath;
  end;

{ Does a certificate name match the host? Case-insensitive; "*.example.com" stands for
  exactly one label. }
function CertNameMatches(const APattern, AHost: string): Boolean;

function CreateSmtpMailer(AConfig: TCastaliaConfig): IMailer;
{ Registers CreateSmtpMailer's result as the container's IMailer singleton. }
procedure AddSmtpMailer(AContainer: TCastaliaContainer; AConfig: TCastaliaConfig);

implementation

uses
  IdSMTP, IdMessage, IdText, IdAttachmentFile, IdEMailAddress, IdReplyRFC, IdException,
  IdMessageCoderMIME, IdGlobal, IdSSLOpenSSL, IdSSLOpenSSLHeaders, IdExplicitTLSClientServerBase;

const
  MailCharset = 'utf-8';

constructor TSmtpMailer.Create;
begin
  inherited Create;
  FHost := '127.0.0.1';
  FPort := DefaultSmtpPort;
  FTimeoutMs := DefaultSmtpTimeoutMs;
  FHeloName := 'localhost';
  FTlsVerify := True;
end;

function CertNameMatches(const APattern, AHost: string): Boolean;
var
  P, H: string;
  Dot: Integer;
begin
  P := LowerCase(Trim(APattern));
  H := LowerCase(Trim(AHost));
  Result := False;
  if (P = '') or (H = '') then Exit;
  if Copy(P, 1, 2) = '*.' then
  begin
    Dot := Pos('.', H);
    if Dot < 2 then Exit;
    Result := (Pos('*', Copy(P, 3, MaxInt)) = 0) and (Copy(H, Dot + 1, MaxInt) = Copy(P, 3, MaxInt))
      and (Pos('.', Copy(P, 3, MaxInt)) > 0);
  end
  else
    Result := (Pos('*', P) = 0) and (P = H);
end;

function LooksLikeIp(const AHost: string): Boolean;
var
  I: Integer;
begin
  Result := AHost <> '';
  for I := 1 to Length(AHost) do
    if not (AHost[I] in ['0'..'9', '.', ':', 'a'..'f', 'A'..'F']) then Result := False;
end;

type
  { Checks the server's certificate in Indy's verify callback and remembers why not. }
  TTlsVerifier = class
  public
    Host: string;
    Reason: string;
    function Verify(Certificate: TIdX509; AOk: Boolean; ADepth, AError: Integer): Boolean;
    function HostMatches(Certificate: TIdX509): Boolean;
  end;

function VerifyErrorText(AError: Integer): string;
begin
  case AError of
    9: Result := 'certificate is not valid yet';
    10: Result := 'certificate has expired';
    18: Result := 'self-signed certificate that is not in ca_file';
    19: Result := 'self-signed certificate in the chain that is not in ca_file';
    20, 21: Result := 'issuer not found in ca_file';
  else
    Result := 'certificate verify error ' + IntToStr(AError);
  end;
end;

function TTlsVerifier.HostMatches(Certificate: TIdX509): Boolean;
var
  Info: TStrings;
  I, P, E: Integer;
  Line, Item, Subject: string;
  IsIp, AnyName: Boolean;
begin
  Result := False;
  AnyName := False;
  IsIp := LooksLikeIp(Host);
  Info := Certificate.DisplayInfo;
  for I := 0 to Info.Count - 2 do
    if Pos('Subject Alternative Name', Info[I]) > 0 then
    begin
      Line := Info[I + 1] + ',';
      while Line <> '' do
      begin
        E := Pos(',', Line);
        Item := Trim(Copy(Line, 1, E - 1));
        Delete(Line, 1, E);
        if (Copy(Item, 1, 4) = 'DNS:') and not IsIp then
        begin
          AnyName := True;
          if CertNameMatches(Copy(Item, 5, MaxInt), Host) then Result := True;
        end
        else if (Copy(Item, 1, 11) = 'IP Address:') and IsIp then
        begin
          AnyName := True;
          if SameText(Trim(Copy(Item, 12, MaxInt)), Host) then Result := True;
        end;
      end;
    end;
  if AnyName then Exit;
  { no usable alternative name: the common name (RFC 2818 fallback) }
  Subject := Certificate.Subject.OneLine;
  P := Pos('/CN=', Subject);
  if P > 0 then
  begin
    Item := Copy(Subject, P + 4, MaxInt);
    E := Pos('/', Item);
    if E > 0 then Item := Copy(Item, 1, E - 1);
    Result := (not IsIp) and CertNameMatches(Item, Host);
  end;
end;

function TTlsVerifier.Verify(Certificate: TIdX509; AOk: Boolean; ADepth, AError: Integer): Boolean;
begin
  Result := AOk;
  if not AOk then
  begin
    if Reason = '' then Reason := VerifyErrorText(AError);
    Exit;
  end;
  if ADepth = 0 then
  begin
    Result := HostMatches(Certificate);
    if not Result and (Reason = '') then
      Reason := 'certificate is not valid for ' + Host;
  end;
end;

procedure SetupTls(ASmtp: TIdSMTP; AMailer: TSmtpMailer; AVerifier: TTlsVerifier);
var
  IO: TIdSSLIOHandlerSocketOpenSSL;
begin
  if AMailer.SslLibPath <> '' then IdOpenSSLSetLibPath(AMailer.SslLibPath);
  if not LoadOpenSSLLibrary then
    raise EMailError.Create('TLS needs the OpenSSL 1.0.x DLLs (libeay32.dll, ssleay32.dll)' +
      ' next to the program or in mail.ssl_lib_path');
  if AMailer.TlsVerify and (AMailer.CaFile = '') then
    raise EMailError.Create('TLS verification needs mail.ca_file (PEM of trusted CAs); ' +
      'set mail.tls_verify=false to encrypt without checking the server');
  if AMailer.TlsVerify and not FileExists(AMailer.CaFile) then
    raise EMailError.Create('mail.ca_file not found: ' + AMailer.CaFile);
  IO := TIdSSLIOHandlerSocketOpenSSL.Create(ASmtp);
  IO.SSLOptions.Method := sslvTLSv1_2;
  IO.SSLOptions.SSLVersions := [sslvTLSv1_1, sslvTLSv1_2];
  IO.SSLOptions.Mode := sslmClient;
  if AMailer.TlsVerify then
  begin
    IO.SSLOptions.RootCertFile := AMailer.CaFile;
    IO.SSLOptions.VerifyMode := [sslvrfPeer];
    IO.SSLOptions.VerifyDepth := 9;
    AVerifier.Host := AMailer.Host;
    IO.OnVerifyPeer := AVerifier.Verify;
  end
  else
    IO.SSLOptions.VerifyMode := [];
  ASmtp.IOHandler := IO;
  case AMailer.Tls of
    stImplicit: ASmtp.UseTLS := utUseImplicitTLS;
    stStartTls: ASmtp.UseTLS := utUseRequireTLS;
  end;
end;

function IsLocalHost(const AHost: string): Boolean;
var
  H: string;
begin
  H := LowerCase(AHost);
  Result := (H = 'localhost') or (H = '127.0.0.1') or (H = '::1');
end;

function NewMessageId(const AFromAddress: string): string;
var
  G: TGUID;
  Domain: string;
begin
  CreateGUID(G);
  Domain := Copy(AFromAddress, Pos('@', AFromAddress) + 1, MaxInt);
  Result := '<' + Copy(GUIDToString(G), 2, 36) + '@' + Domain + '>';
end;

procedure AddEnvelope(AList: TIdEMailAddressList; ASource: TStringList);
var
  I: Integer;
begin
  for I := 0 to ASource.Count - 1 do
    AList.Add.Address := MailItemAddress(ASource[I]);
end;

procedure SetPart(APart: TIdText; const AType: string; const ABody: TCString;
  AParent: Integer);
begin
  APart.ContentType := AType;
  APart.CharSet := MailCharset;
  APart.ContentTransfer := 'quoted-printable';
  APart.ParentPart := AParent;
  APart.Body.Text := ABody;
end;

procedure BuildBody(AMsg: TIdMessage; ASource: TMailMessage);
var
  Alt: TIdText;
  Both: Boolean;
  I, AltIndex: Integer;
  Att: TIdAttachmentFile;
  FileName: string;
begin
  Both := (ASource.Text <> '') and (ASource.Html <> '');
  AMsg.CharSet := MailCharset;
  if ASource.AttachmentCount > 0 then
  begin
    AMsg.ContentType := 'multipart/mixed';
    AltIndex := -1;
    if Both then
    begin
      Alt := TIdText.Create(AMsg.MessageParts, nil);
      Alt.ContentType := 'multipart/alternative';
      AltIndex := Alt.Index;
    end;
    if ASource.Text <> '' then
      SetPart(TIdText.Create(AMsg.MessageParts, nil), 'text/plain', ASource.Text, AltIndex);
    if ASource.Html <> '' then
      SetPart(TIdText.Create(AMsg.MessageParts, nil), 'text/html', ASource.Html, AltIndex);
    for I := 0 to ASource.AttachmentCount - 1 do
    begin
      FileName := CStrToFileName(ASource.Attachment[I]);
      if not FileExists(FileName) then
        raise EMailPermanent.Create('Attachment not found: ' + ExtractFileName(FileName));
      Att := TIdAttachmentFile.Create(AMsg.MessageParts, FileName);
      Att.ParentPart := -1;
    end;
  end
  else if Both then
  begin
    AMsg.ContentType := 'multipart/alternative';
    SetPart(TIdText.Create(AMsg.MessageParts, nil), 'text/plain', ASource.Text, -1);
    SetPart(TIdText.Create(AMsg.MessageParts, nil), 'text/html', ASource.Html, -1);
  end
  else if ASource.Html <> '' then
  begin
    AMsg.ContentType := 'text/html';
    AMsg.ContentTransferEncoding := 'quoted-printable';
    AMsg.Body.Text := ASource.Html;
  end
  else
  begin
    AMsg.ContentType := 'text/plain';
    AMsg.ContentTransferEncoding := 'quoted-printable';
    AMsg.Body.Text := ASource.Text;
  end;
end;

procedure TSmtpMailer.DoSend(AMessage: TMailMessage);
var
  Smtp: TIdSMTP;
  Msg: TIdMessage;
  Envelope: TIdEMailAddressList;
  Verifier: TTlsVerifier;
begin
  if (FUsername <> '') and (FTls = stNone) and not FAllowPlainAuth and not IsLocalHost(FHost) then
    raise EMailError.Create('Refusing to send credentials to ' + FHost +
      ' without TLS: set mail.tls, or AllowPlainAuth on a trusted network');
  Verifier := TTlsVerifier.Create;
  Smtp := TIdSMTP.Create(nil);
  try
    if FTls <> stNone then SetupTls(Smtp, Self, Verifier);
    Msg := TIdMessage.Create(nil);
    try
      { Indy converts header text from the system code page, which mangles UTF-8, so the
        address and subject headers are written here (RFC 2047) as extra headers and
        Indy's own are left empty. The envelope is given to Send separately. }
      Msg.ExtraHeaders.Values['From'] := FormatMailbox(AMessage.FromAddress, AMessage.FromName);
      if AMessage.ReplyTo <> '' then
        Msg.ExtraHeaders.Values['Reply-To'] := AMessage.ReplyTo;
      Msg.ExtraHeaders.Values['To'] := FormatMailboxList(AMessage.ToList);
      if AMessage.CcList.Count > 0 then
        Msg.ExtraHeaders.Values['Cc'] := FormatMailboxList(AMessage.CcList);
      if AMessage.Subject <> '' then
        Msg.ExtraHeaders.Values['Subject'] := EncodeHeaderText(AMessage.Subject);
      Msg.MsgId := NewMessageId(AMessage.FromAddress);
      Msg.UseNowForDate := True;
      BuildBody(Msg, AMessage);

      Smtp.Host := FHost;
      Smtp.Port := FPort;
      Smtp.ConnectTimeout := FTimeoutMs;
      Smtp.ReadTimeout := FTimeoutMs;
      Smtp.HeloName := FHeloName;
      if FUsername <> '' then
      begin
        Smtp.Username := FUsername;
        Smtp.Password := FPassword;
        Smtp.AuthType := satDefault;
      end
      else
        Smtp.AuthType := satNone;
      try
        Smtp.Connect;
        try
          Envelope := TIdEMailAddressList.Create(nil);
          try
            AddEnvelope(Envelope, AMessage.ToList);
            AddEnvelope(Envelope, AMessage.CcList);
            AddEnvelope(Envelope, AMessage.BccList);
            Smtp.Send(Msg, Envelope, AMessage.FromAddress);
          finally
            Envelope.Free;
          end;
        finally
          try
            Smtp.Disconnect;
          except
          end;
        end;
      except
        on E: EMailError do raise;
        on E: EIdReplyRFCError do
          if (E.ErrorCode >= 500) and (E.ErrorCode <= 599) then
            raise EMailPermanent.Create(E.Message)
          else
            raise EMailError.Create(E.Message);
        on E: Exception do
          if Verifier.Reason <> '' then
            raise EMailError.Create('TLS: ' + Verifier.Reason)
          else
            raise EMailError.Create(E.ClassName + ': ' + E.Message);
      end;
    finally
      Msg.Free;
    end;
  finally
    Smtp.Free;
    Verifier.Free;
  end;
end;

function CreateSmtpMailer(AConfig: TCastaliaConfig): IMailer;
var
  M: TSmtpMailer;
  Mode: string;
begin
  M := TSmtpMailer.Create;
  Result := M;
  M.Host := AConfig.Get('mail.host', M.Host);
  M.Port := AConfig.GetInt('mail.port', M.Port);
  M.Username := AConfig.Get('mail.user', '');
  M.Password := AConfig.Get('mail.password', '');
  M.TimeoutMs := AConfig.GetInt('mail.timeout_ms', M.TimeoutMs);
  M.HeloName := AConfig.Get('mail.helo', M.HeloName);
  M.AllowPlainAuth := AConfig.GetBool('mail.allow_plain_auth', False);
  Mode := LowerCase(AConfig.Get('mail.tls', 'none'));
  if Mode = 'none' then M.Tls := stNone
  else if Mode = 'starttls' then M.Tls := stStartTls
  else if Mode = 'implicit' then M.Tls := stImplicit
  else raise EMailError.Create('mail.tls must be none, starttls or implicit, not "' + Mode + '"');
  M.TlsVerify := AConfig.GetBool('mail.tls_verify', True);
  M.CaFile := AConfig.Get('mail.ca_file', '');
  M.SslLibPath := AConfig.Get('mail.ssl_lib_path', '');
  M.DefaultFrom := AConfig.Get('mail.from', '');
  M.DefaultFromName := AConfig.Get('mail.from_name', '');
end;

procedure AddSmtpMailer(AContainer: TCastaliaContainer; AConfig: TCastaliaConfig);
begin
  AContainer.AddInstance(IMailer, CreateSmtpMailer(AConfig));
end;

end.
