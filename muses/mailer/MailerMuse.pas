unit MailerMuse;

{$I Castalia.inc}

{ The Mailer muse (docs/muses.md, docs/mail.md).

  Register: puts an IMailer in the container, built from the mail.* settings
  (CastaliaMailSmtp: mail.host, mail.port, mail.tls, mail.from, ...), so a handler can
  ask for it:

      Req.Scope.Require(IMailer, Mailer);
      Mailer.Send(Message);

  Boot: when the app has a Worker (CastaliaQueue), registers the "castalia.mail" job on
  it, so QueueMail(Store, Message) is delivered in the background with the worker's
  retries. Create it with a mailer of your own (a TMemoryMailer in tests, another
  transport) to skip the SMTP one. }

interface

uses
  CastaliaStrings, CastaliaContainer, CastaliaMail, CastaliaMailSmtp, CastaliaMuse;

type
  TMailerMuse = class(TCastaliaMuse)
  private
    FMailer: IMailer;
    FJobs: TMailJobs;
  public
    { AMailer nil = an SMTP mailer made from the configuration. }
    constructor Create(const AMailer: IMailer = nil);
    destructor Destroy; override;
    function Name: TCString; override;
    procedure Register(AContext: TMuseContext); override;
    procedure Boot(AContext: TMuseContext); override;
    property Mailer: IMailer read FMailer;
  end;

implementation

constructor TMailerMuse.Create(const AMailer: IMailer);
begin
  inherited Create;
  FMailer := AMailer;
end;

destructor TMailerMuse.Destroy;
begin
  FJobs.Free;
  inherited Destroy;
end;

function TMailerMuse.Name: TCString;
begin
  Result := 'mailer';
end;

procedure TMailerMuse.Register(AContext: TMuseContext);
begin
  if FMailer = nil then FMailer := CreateSmtpMailer(AContext.Config);
  AContext.App.Container.AddInstance(IMailer, FMailer);
end;

procedure TMailerMuse.Boot(AContext: TMuseContext);
begin
  if AContext.App.Worker <> nil then
  begin
    FJobs := TMailJobs.Create(FMailer);
    FJobs.Attach(AContext.App.Worker);
  end;
end;

end.
