unit CastaliaMail;

{$I Castalia.inc}

{ Mail (ROADMAP phase 6, see docs/mail.md). This unit has no network code: the message,
  its validation, the IMailer contract, an in-memory mailer for tests and the glue to
  the job queue. The SMTP mailer (Indy) is in CastaliaMailSmtp.

      M := TMailMessage.Create;
      try
        M.FromAddress := 'noreply@example.com';
        M.AddTo('ana@example.com', 'Ana');
        M.Subject := 'Welcome';
        M.Text := 'Hello Ana';
        M.Html := '<p>Hello <b>Ana</b></p>';       // optional: text + html = alternative
        M.Attach('C:\files\terms.pdf');             // optional
        Mailer.Send(M);                              // now, on this thread
        QueueMail(Store, M);                         // or: later, by a TJobWorker
      finally
        M.Free;
      end;

  Everything that ends up in a header (addresses, names, subject) is checked here, so a
  CR/LF can never start a new header. Addresses are plain ASCII "local@domain" (no
  quoted locals, no IDN). Names and bodies are TCString (UTF-8).

  Failures: EMailError = this mailer cannot do it as asked (bad message, no server);
  EMailPermanent = the server refused for good (5xx), retrying is pointless. The queue
  glue (TMailJobs) turns EMailPermanent and bad payloads into EJobFatal (job kept as
  failed at once) and lets every other error retry with the worker's backoff. }

interface

uses
  SysUtils, Classes, Contnrs, SyncObjs, CastaliaStrings, CastaliaJson, CastaliaQueue;

const
  MailJobName = 'castalia.mail';
  MaxMailRecipients = 100;
  MaxMailAttachments = 20;
  MaxMailSubjectBytes = 900;
  MaxMailNameBytes = 200;

type
  EMailError = class(Exception);
  EMailPermanent = class(EMailError);

  TMailMessage = class
  private
    FFromAddress: TCString;
    FFromName: TCString;
    FReplyTo: TCString;
    FSubject: TCString;
    FText: TCString;
    FHtml: TCString;
    FTo, FCc, FBcc: TStringList;       { items: address + #9 + name }
    FAttach: TStringList;              { file names, UTF-8 }
    procedure SetFromAddress(const AValue: TCString);
    procedure SetFromName(const AValue: TCString);
    procedure SetReplyTo(const AValue: TCString);
    procedure SetSubject(const AValue: TCString);
    procedure AddTo_(AList: TStringList; const AAddress, AName: TCString);
    function Total: Integer;
    function GetAttachmentCount: Integer;
    function GetAttachment(AIndex: Integer): TCString;
  public
    constructor Create;
    destructor Destroy; override;
    procedure AddTo(const AAddress: TCString; const AName: TCString = '');
    procedure AddCc(const AAddress: TCString; const AName: TCString = '');
    procedure AddBcc(const AAddress: TCString; const AName: TCString = '');
    { A file read when the message is sent; its base name is the attachment name. }
    procedure Attach(const AFileName: TCString);
    { Items hold "address" + #9 + "name": use MailItemAddress / MailItemName. }
    property ToList: TStringList read FTo;
    property CcList: TStringList read FCc;
    property BccList: TStringList read FBcc;
    property AttachmentCount: Integer read GetAttachmentCount;
    property Attachment[AIndex: Integer]: TCString read GetAttachment;
    { Raises EMailError when it could not be sent as it is. A queued message may leave
      the sender out when the mailer has a DefaultFrom: ARequireSender = False. }
    procedure Validate(ARequireSender: Boolean = True);
    function Copy: TMailMessage;
    { Flat JSON, the queue payload. FromPayload raises EMailError on anything it cannot read. }
    function ToPayload: TCString;
    class function FromPayload(const APayload: TCString): TMailMessage;
    property FromAddress: TCString read FFromAddress write SetFromAddress;
    property FromName: TCString read FFromName write SetFromName;
    property ReplyTo: TCString read FReplyTo write SetReplyTo;
    property Subject: TCString read FSubject write SetSubject;
    property Text: TCString read FText write FText;
    property Html: TCString read FHtml write FHtml;
  end;

  IMailer = interface
    ['{4E7A2C90-1B35-4F68-A0D4-6B93E15C28F7}']
    { Sends AMessage (not kept). Safe to call from several threads. }
    procedure Send(AMessage: TMailMessage);
  end;

  { Base for mailers: applies the default sender to a copy, validates it, and calls
    DoSend with that copy (which the base frees). }
  TMailerBase = class(TInterfacedObject, IMailer)
  private
    FDefaultFrom: TCString;
    FDefaultFromName: TCString;
  protected
    procedure DoSend(AMessage: TMailMessage); virtual; abstract;
  public
    procedure Send(AMessage: TMailMessage);
    { Used when a message has no FromAddress. }
    property DefaultFrom: TCString read FDefaultFrom write FDefaultFrom;
    property DefaultFromName: TCString read FDefaultFromName write FDefaultFromName;
  end;

  { Keeps what it was given, for tests and for development without a server.
    FailNext makes the next ACount sends raise. }
  TMemoryMailer = class(TMailerBase)
  private
    FLock: TCriticalSection;
    FSent: TObjectList;
    FFailCount: Integer;
    FFailPermanent: Boolean;
    FFailText: TCString;
    function GetCount: Integer;
  protected
    procedure DoSend(AMessage: TMailMessage); override;
  public
    constructor Create;
    destructor Destroy; override;
    procedure FailNext(ACount: Integer; APermanent: Boolean; const AText: TCString);
    { A copy the caller owns; nil when AIndex is out of range. }
    function Sent(AIndex: Integer): TMailMessage;
    procedure Clear;
    property Count: Integer read GetCount;
  end;

  { The "castalia.mail" job: Handle sends the message in the job's payload. }
  TMailJobs = class
  private
    FMailer: IMailer;
  public
    constructor Create(const AMailer: IMailer);
    { Registers MailJobName on AWorker. This object must outlive the worker. }
    procedure Attach(const AWorker: IJobWorker);
    procedure Handle(AJob: TJob);
  end;

{ Validates AMessage and pushes it as a job; returns the job id. }
function QueueMail(const AStore: IJobStore; AMessage: TMailMessage;
  ADelaySeconds: Integer = 0; AMaxAttempts: Integer = 0): Int64;

function ValidMailAddress(const AAddress: string): Boolean;
{ RFC 2047 for a header value: ASCII text is returned as is, anything else becomes
  "=?UTF-8?B?...?=" words (each at most 75 characters, cut between UTF-8 characters,
  joined by a space). Indy would treat the bytes as the system code page and convert
  them again, so the SMTP mailer hands it the finished ASCII. }
function EncodeHeaderText(const AText: TCString): string;
function Base64Encode(const AData: AnsiString): string;
{ A header mailbox: "addr", "Name <addr>", with the name quoted or RFC 2047 encoded as its
  characters require. }
function FormatMailbox(const AAddress, AName: TCString): string;
{ Mailboxes of a list of "address#9name" items, joined by ", " (the header writer folds). }
function FormatMailboxList(AItems: TStrings): string;
function MailItemAddress(const AItem: string): string;
function MailItemName(const AItem: string): string;

implementation

const
  ItemSep = #9;
  ListSep = #1;

function HasControl(const S: string): Boolean;
var
  I: Integer;
begin
  Result := True;
  for I := 1 to Length(S) do
    if (S[I] < ' ') or (S[I] = #127) then Exit;
  Result := False;
end;

function ValidMailAddress(const AAddress: string): Boolean;
const
  LocalExtra = '!#$%&''*+/=?^_`{|}~.-';
var
  P, I, Start: Integer;
  Local, Domain: string;
  C: Char;
begin
  Result := False;
  if (Length(AAddress) < 3) or (Length(AAddress) > 254) then Exit;
  P := Pos('@', AAddress);
  if (P < 2) or (P = Length(AAddress)) then Exit;
  Local := Copy(AAddress, 1, P - 1);
  Domain := Copy(AAddress, P + 1, MaxInt);
  if (Pos('@', Domain) > 0) or (Length(Local) > 64) then Exit;
  if (Local[1] = '.') or (Local[Length(Local)] = '.') or (Pos('..', Local) > 0) then Exit;
  for I := 1 to Length(Local) do
  begin
    C := Local[I];
    if not (C in ['a'..'z', 'A'..'Z', '0'..'9']) and (Pos(C, LocalExtra) = 0) then Exit;
  end;
  { domain: dot separated labels of letters, digits and inner hyphens }
  if (Length(Domain) > 253) or (Domain[1] = '.') or (Domain[Length(Domain)] = '.') then Exit;
  Start := 1;
  for I := 1 to Length(Domain) + 1 do
    if (I > Length(Domain)) or (Domain[I] = '.') then
    begin
      if (I = Start) or (I - Start > 63) then Exit;
      if (Domain[Start] = '-') or (Domain[I - 1] = '-') then Exit;
      Start := I + 1;
    end
    else if not (Domain[I] in ['a'..'z', 'A'..'Z', '0'..'9', '-']) then Exit;
  Result := True;
end;

function Base64Encode(const AData: AnsiString): string;
const
  Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
var
  I, N: Integer;
  V: Cardinal;
begin
  Result := '';
  I := 1;
  while I <= Length(AData) do
  begin
    N := Length(AData) - I + 1;
    if N > 3 then N := 3;
    V := Cardinal(Byte(AData[I])) shl 16;
    if N > 1 then V := V or (Cardinal(Byte(AData[I + 1])) shl 8);
    if N > 2 then V := V or Byte(AData[I + 2]);
    Result := Result + Alphabet[(V shr 18) and 63 + 1] + Alphabet[(V shr 12) and 63 + 1];
    if N > 1 then Result := Result + Alphabet[(V shr 6) and 63 + 1] else Result := Result + '=';
    if N > 2 then Result := Result + Alphabet[V and 63 + 1] else Result := Result + '=';
    Inc(I, 3);
  end;
end;

function EncodeHeaderText(const AText: TCString): string;
const
  Chunk = 42;     { raw bytes per word: 4/3 * 42 = 56 + 12 of framing < 75 }
var
  I, Len: Integer;
  Plain: Boolean;
begin
  Plain := True;
  for I := 1 to Length(AText) do
    if (AText[I] < ' ') or (AText[I] > #126) then Plain := False;
  if Plain then
  begin
    Result := AText;
    Exit;
  end;
  Result := '';
  I := 1;
  while I <= Length(AText) do
  begin
    Len := Chunk;
    if I + Len - 1 >= Length(AText) then
      Len := Length(AText) - I + 1
    else
      while (Len > 1) and (Byte(AText[I + Len]) in [$80..$BF]) do Dec(Len);
    if Result <> '' then Result := Result + ' ';
    Result := Result + '=?UTF-8?B?' + Base64Encode(System.Copy(AText, I, Len)) + '?=';
    Inc(I, Len);
  end;
end;

function FormatMailbox(const AAddress, AName: TCString): string;
const
  Atext = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!#$%&''*+-/=?^_`{|}~ ';
var
  I: Integer;
  Plain, Ascii: Boolean;
begin
  if AName = '' then
  begin
    Result := AAddress;
    Exit;
  end;
  Plain := True;
  Ascii := True;
  for I := 1 to Length(AName) do
  begin
    if (AName[I] < ' ') or (AName[I] > #126) then Ascii := False;
    if Pos(AName[I], Atext) = 0 then Plain := False;
  end;
  if not Ascii then
    Result := EncodeHeaderText(AName)
  else if Plain then
    Result := AName
  else
  begin
    Result := '';
    for I := 1 to Length(AName) do
    begin
      if (AName[I] = '"') or (AName[I] = '\') then Result := Result + '\';
      Result := Result + AName[I];
    end;
    Result := '"' + Result + '"';
  end;
  Result := Result + ' <' + AAddress + '>';
end;

function FormatMailboxList(AItems: TStrings): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to AItems.Count - 1 do
  begin
    if I > 0 then Result := Result + ', ';
    Result := Result + FormatMailbox(MailItemAddress(AItems[I]), MailItemName(AItems[I]));
  end;
end;

function MailItemAddress(const AItem: string): string;
var
  P: Integer;
begin
  P := Pos(ItemSep, AItem);
  if P = 0 then Result := AItem else Result := Copy(AItem, 1, P - 1);
end;

function MailItemName(const AItem: string): string;
var
  P: Integer;
begin
  P := Pos(ItemSep, AItem);
  if P = 0 then Result := '' else Result := Copy(AItem, P + 1, MaxInt);
end;

procedure CheckName(const AName: TCString);
begin
  if Length(AName) > MaxMailNameBytes then
    raise EMailError.CreateFmt('Name is longer than %d bytes', [MaxMailNameBytes]);
  if HasControl(AName) then
    raise EMailError.Create('Name holds a control character');
end;

procedure CheckAddress(const AAddress: TCString);
begin
  if not ValidMailAddress(AAddress) then
    raise EMailError.Create('Bad e-mail address "' + Copy(AAddress, 1, 80) + '"');
end;

{ TMailMessage }

constructor TMailMessage.Create;
begin
  inherited Create;
  FTo := TStringList.Create;
  FCc := TStringList.Create;
  FBcc := TStringList.Create;
  FAttach := TStringList.Create;
end;

destructor TMailMessage.Destroy;
begin
  FAttach.Free;
  FBcc.Free;
  FCc.Free;
  FTo.Free;
  inherited Destroy;
end;

procedure TMailMessage.SetFromAddress(const AValue: TCString);
begin
  if AValue <> '' then CheckAddress(AValue);
  FFromAddress := AValue;
end;

procedure TMailMessage.SetFromName(const AValue: TCString);
begin
  CheckName(AValue);
  FFromName := AValue;
end;

procedure TMailMessage.SetReplyTo(const AValue: TCString);
begin
  if AValue <> '' then CheckAddress(AValue);
  FReplyTo := AValue;
end;

procedure TMailMessage.SetSubject(const AValue: TCString);
begin
  if Length(AValue) > MaxMailSubjectBytes then
    raise EMailError.CreateFmt('Subject is longer than %d bytes', [MaxMailSubjectBytes]);
  if HasControl(AValue) then
    raise EMailError.Create('Subject holds a control character (line break?)');
  FSubject := AValue;
end;

function TMailMessage.Total: Integer;
begin
  Result := FTo.Count + FCc.Count + FBcc.Count;
end;

procedure TMailMessage.AddTo_(AList: TStringList; const AAddress, AName: TCString);
begin
  CheckAddress(AAddress);
  CheckName(AName);
  if Total >= MaxMailRecipients then
    raise EMailError.CreateFmt('More than %d recipients', [MaxMailRecipients]);
  AList.Add(AAddress + ItemSep + AName);
end;

procedure TMailMessage.AddTo(const AAddress, AName: TCString);
begin
  AddTo_(FTo, AAddress, AName);
end;

procedure TMailMessage.AddCc(const AAddress, AName: TCString);
begin
  AddTo_(FCc, AAddress, AName);
end;

procedure TMailMessage.AddBcc(const AAddress, AName: TCString);
begin
  AddTo_(FBcc, AAddress, AName);
end;

procedure TMailMessage.Attach(const AFileName: TCString);
begin
  if AFileName = '' then raise EMailError.Create('Attachment file name is empty');
  if HasControl(AFileName) or (Pos('|', AFileName) > 0) then
    raise EMailError.Create('Attachment file name holds a control character or "|"');
  if FAttach.Count >= MaxMailAttachments then
    raise EMailError.CreateFmt('More than %d attachments', [MaxMailAttachments]);
  FAttach.Add(AFileName);
end;

function TMailMessage.GetAttachmentCount: Integer;
begin
  Result := FAttach.Count;
end;

function TMailMessage.GetAttachment(AIndex: Integer): TCString;
begin
  Result := FAttach[AIndex];
end;

procedure TMailMessage.Validate(ARequireSender: Boolean);
begin
  if ARequireSender and (FFromAddress = '') then raise EMailError.Create('The message has no sender');
  if Total = 0 then raise EMailError.Create('The message has no recipient');
  if FTo.Count + FCc.Count = 0 then
    raise EMailError.Create('The message needs a To or Cc recipient');
  if (FText = '') and (FHtml = '') then
    raise EMailError.Create('The message has no body');
end;

function TMailMessage.Copy: TMailMessage;
begin
  Result := TMailMessage.Create;
  try
    Result.FFromAddress := FFromAddress;
    Result.FFromName := FFromName;
    Result.FReplyTo := FReplyTo;
    Result.FSubject := FSubject;
    Result.FText := FText;
    Result.FHtml := FHtml;
    Result.FTo.Assign(FTo);
    Result.FCc.Assign(FCc);
    Result.FBcc.Assign(FBcc);
    Result.FAttach.Assign(FAttach);
  except
    Result.Free;
    raise;
  end;
end;

function JoinList(AList: TStringList; ASep: Char): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to AList.Count - 1 do
  begin
    if I > 0 then Result := Result + ASep;
    Result := Result + AList[I];
  end;
end;

function TMailMessage.ToPayload: TCString;
  procedure Put(const AKey, AValue: string);
  begin
    if AValue = '' then Exit;
    if Result <> '{' then Result := Result + ',';
    Result := Result + '"' + AKey + '":' + JsonStr(AValue);
  end;
begin
  Validate(False);
  Result := '{';
  Put('from', FFromAddress);
  Put('from_name', FFromName);
  Put('reply_to', FReplyTo);
  Put('to', JoinList(FTo, ListSep));
  Put('cc', JoinList(FCc, ListSep));
  Put('bcc', JoinList(FBcc, ListSep));
  Put('subject', FSubject);
  Put('text', FText);
  Put('html', FHtml);
  Put('attach', JoinList(FAttach, '|'));
  Result := Result + '}';
end;

class function TMailMessage.FromPayload(const APayload: TCString): TMailMessage;
  procedure Split(const AValue: string; ASep: Char; AList: TStringList);
  var
    Start, I: Integer;
  begin
    AList.Clear;
    if AValue = '' then Exit;
    Start := 1;
    for I := 1 to Length(AValue) + 1 do
      if (I > Length(AValue)) or (AValue[I] = ASep) then
      begin
        AList.Add(System.Copy(AValue, Start, I - Start));
        Start := I + 1;
      end;
  end;
var
  L, Items: TStringList;
  I: Integer;
begin
  L := TStringList.Create;
  Items := TStringList.Create;
  Result := TMailMessage.Create;
  try
    try
      if not JsonParseFlat(APayload, L) then
        raise EMailError.Create('The mail payload is not a flat JSON object');
      Result.FromAddress := L.Values['from'];
      Result.FromName := L.Values['from_name'];
      Result.ReplyTo := L.Values['reply_to'];
      Result.Subject := L.Values['subject'];
      Result.Text := L.Values['text'];
      Result.Html := L.Values['html'];
      Split(L.Values['to'], ListSep, Items);
      for I := 0 to Items.Count - 1 do
        Result.AddTo(MailItemAddress(Items[I]), MailItemName(Items[I]));
      Split(L.Values['cc'], ListSep, Items);
      for I := 0 to Items.Count - 1 do
        Result.AddCc(MailItemAddress(Items[I]), MailItemName(Items[I]));
      Split(L.Values['bcc'], ListSep, Items);
      for I := 0 to Items.Count - 1 do
        Result.AddBcc(MailItemAddress(Items[I]), MailItemName(Items[I]));
      Split(L.Values['attach'], '|', Items);
      for I := 0 to Items.Count - 1 do
        Result.Attach(Items[I]);
      Result.Validate(False);
    except
      Result.Free;
      raise;
    end;
  finally
    Items.Free;
    L.Free;
  end;
end;

{ TMailerBase }

procedure TMailerBase.Send(AMessage: TMailMessage);
var
  M: TMailMessage;
begin
  if AMessage = nil then raise EMailError.Create('No message');
  M := AMessage.Copy;
  try
    if M.FromAddress = '' then
    begin
      M.FromAddress := FDefaultFrom;
      if M.FromName = '' then M.FromName := FDefaultFromName;
    end;
    M.Validate;
    DoSend(M);
  finally
    M.Free;
  end;
end;

{ TMemoryMailer }

constructor TMemoryMailer.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FSent := TObjectList.Create(True);
end;

destructor TMemoryMailer.Destroy;
begin
  FSent.Free;
  FLock.Free;
  inherited Destroy;
end;

procedure TMemoryMailer.FailNext(ACount: Integer; APermanent: Boolean; const AText: TCString);
begin
  FLock.Enter;
  try
    FFailCount := ACount;
    FFailPermanent := APermanent;
    FFailText := AText;
  finally
    FLock.Leave;
  end;
end;

procedure TMemoryMailer.DoSend(AMessage: TMailMessage);
var
  Fail, Perm: Boolean;
  Text: TCString;
begin
  FLock.Enter;
  try
    Fail := FFailCount > 0;
    Perm := FFailPermanent;
    Text := FFailText;
    if Fail then
      Dec(FFailCount)
    else
      FSent.Add(AMessage.Copy);
  finally
    FLock.Leave;
  end;
  if Fail then
    if Perm then raise EMailPermanent.Create(Text)
    else raise EMailError.Create(Text);
end;

function TMemoryMailer.GetCount: Integer;
begin
  FLock.Enter;
  try
    Result := FSent.Count;
  finally
    FLock.Leave;
  end;
end;

function TMemoryMailer.Sent(AIndex: Integer): TMailMessage;
begin
  Result := nil;
  FLock.Enter;
  try
    if (AIndex >= 0) and (AIndex < FSent.Count) then
      Result := TMailMessage(FSent[AIndex]).Copy;
  finally
    FLock.Leave;
  end;
end;

procedure TMemoryMailer.Clear;
begin
  FLock.Enter;
  try
    FSent.Clear;
  finally
    FLock.Leave;
  end;
end;

{ TMailJobs }

constructor TMailJobs.Create(const AMailer: IMailer);
begin
  inherited Create;
  if AMailer = nil then raise EMailError.Create('TMailJobs needs a mailer');
  FMailer := AMailer;
end;

procedure TMailJobs.Attach(const AWorker: IJobWorker);
begin
  AWorker.Handle(MailJobName, Handle);
end;

procedure TMailJobs.Handle(AJob: TJob);
var
  M: TMailMessage;
begin
  try
    M := TMailMessage.FromPayload(AJob.Payload);
  except
    on E: EMailError do raise EJobFatal.Create('Unreadable mail job: ' + E.Message);
  end;
  try
    try
      FMailer.Send(M);
    except
      on E: EMailPermanent do raise EJobFatal.Create(E.Message);
    end;
  finally
    M.Free;
  end;
end;

function QueueMail(const AStore: IJobStore; AMessage: TMailMessage;
  ADelaySeconds, AMaxAttempts: Integer): Int64;
begin
  if AMessage = nil then raise EMailError.Create('No message');
  Result := AStore.Push(MailJobName, AMessage.ToPayload, ADelaySeconds, AMaxAttempts);
end;

end.
