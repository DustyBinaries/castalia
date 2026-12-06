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

  No TLS yet: a mailer with a user name refuses to connect to anything but the local
  machine unless AllowPlainAuth is set, because the password would cross the network in
  clear text. Use it for a relay on a trusted network.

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
  TSmtpMailer = class(TMailerBase)
  private
    FHost: string;
    FPort: Integer;
    FUsername: string;
    FPassword: string;
    FTimeoutMs: Integer;
    FHeloName: string;
    FAllowPlainAuth: Boolean;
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
  end;

function CreateSmtpMailer(AConfig: TCastaliaConfig): IMailer;
{ Registers CreateSmtpMailer's result as the container's IMailer singleton. }
procedure AddSmtpMailer(AContainer: TCastaliaContainer; AConfig: TCastaliaConfig);

implementation

uses
  IdSMTP, IdMessage, IdText, IdAttachmentFile, IdEMailAddress, IdReplyRFC, IdException,
  IdMessageCoderMIME, IdGlobal;

const
  MailCharset = 'utf-8';

constructor TSmtpMailer.Create;
begin
  inherited Create;
  FHost := '127.0.0.1';
  FPort := DefaultSmtpPort;
  FTimeoutMs := DefaultSmtpTimeoutMs;
  FHeloName := 'localhost';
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
begin
  if (FUsername <> '') and not FAllowPlainAuth and not IsLocalHost(FHost) then
    raise EMailError.Create('Refusing to send credentials to ' + FHost +
      ' without TLS (not supported yet): set AllowPlainAuth on a trusted network');
  Smtp := TIdSMTP.Create(nil);
  try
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
        on E: EIdReplyRFCError do
          if (E.ErrorCode >= 500) and (E.ErrorCode <= 599) then
            raise EMailPermanent.Create(E.Message)
          else
            raise EMailError.Create(E.Message);
        on E: EMailError do raise;
        on E: Exception do raise EMailError.Create(E.ClassName + ': ' + E.Message);
      end;
    finally
      Msg.Free;
    end;
  finally
    Smtp.Free;
  end;
end;

function CreateSmtpMailer(AConfig: TCastaliaConfig): IMailer;
var
  M: TSmtpMailer;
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
  M.DefaultFrom := AConfig.Get('mail.from', '');
  M.DefaultFromName := AConfig.Get('mail.from_name', '');
end;

procedure AddSmtpMailer(AContainer: TCastaliaContainer; AConfig: TCastaliaConfig);
begin
  AContainer.AddInstance(IMailer, CreateSmtpMailer(AConfig));
end;

end.
