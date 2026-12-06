unit TestCastaliaMail;

{$I ..\src\Castalia.inc}

interface

uses
  SysUtils, Classes, Contnrs, TestFramework, CastaliaStrings, CastaliaQueue, CastaliaMail;

type
  TTestMailMessage = class(TTestCase)
  private
    function Make: TMailMessage;
  published
    procedure AddressValidation;
    procedure HeaderInjectionIsRefused;
    procedure ValidateNeedsRecipientAndBody;
    procedure PayloadRoundTripKeepsEverything;
    procedure PayloadWithoutSenderIsAllowedForQueueing;
    procedure BadPayloadRaises;
    procedure LimitsAreEnforced;
    procedure CopyIsIndependent;
    procedure Base64MatchesTheRfcVectors;
    procedure HeaderTextIsEncodedOnlyWhenNeeded;
    procedure MailboxesAreQuotedOrEncoded;
  end;

  TTestMailer = class(TTestCase)
  private
    FMailer: TMemoryMailer;
    FIMailer: IMailer;
    FStore: IJobStore;
    FWorker: TJobWorker;
    FIWorker: IJobWorker;
    FJobs: TMailJobs;
    function Msg: TMailMessage;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure MemoryMailerKeepsCopies;
    procedure DefaultSenderFillsAnEmptyOne;
    procedure NoSenderAtAllFails;
    procedure QueuedMailIsSentByTheWorker;
    procedure TemporaryFailureRetriesThenSucceeds;
    procedure PermanentFailureIsBuriedAtOnce;
    procedure UnreadablePayloadIsBuriedAtOnce;
  end;

implementation

{ TTestMailMessage }

function TTestMailMessage.Make: TMailMessage;
begin
  Result := TMailMessage.Create;
  Result.FromAddress := 'noreply@example.com';
  Result.FromName := 'Castalia';
  Result.AddTo('ana@example.com', 'Ana, the "first"');
  Result.AddCc('bob@example.org');
  Result.AddBcc('hidden@example.net', 'Hidden');
  Result.ReplyTo := 'help@example.com';
  Result.Subject := 'Ol'#195#161' mundo';          { UTF-8 }
  Result.Text := 'line 1'#13#10'line 2 '#195#169;
  Result.Html := '<p>Hi "you" \ <b>there</b></p>';
  Result.Attach('C:\files\a.pdf');
  Result.Attach('C:\files\b c.txt');
end;

procedure TTestMailMessage.AddressValidation;
begin
  Check(ValidMailAddress('a@b.co'));
  Check(ValidMailAddress('first.last+tag@sub.example.com'));
  Check(ValidMailAddress('user@localhost'));
  Check(ValidMailAddress('x_y-z@a-b.example'));
  Check(not ValidMailAddress(''));
  Check(not ValidMailAddress('plain'));
  Check(not ValidMailAddress('@example.com'));
  Check(not ValidMailAddress('a@'));
  Check(not ValidMailAddress('a@@b.com'));
  Check(not ValidMailAddress('a b@example.com'));
  Check(not ValidMailAddress('a@exa mple.com'));
  Check(not ValidMailAddress('.a@example.com'));
  Check(not ValidMailAddress('a.@example.com'));
  Check(not ValidMailAddress('a..b@example.com'));
  Check(not ValidMailAddress('a@example..com'));
  Check(not ValidMailAddress('a@-example.com'));
  Check(not ValidMailAddress('a@example.com.'));
  Check(not ValidMailAddress('<a@example.com>'));
  Check(not ValidMailAddress('a,b@example.com'));
  Check(not ValidMailAddress('"a"@example.com'));
  Check(not ValidMailAddress('a@example.com'#13#10'Bcc: x@y.com'));
  Check(not ValidMailAddress('caf'#195#169'@example.com'));
  Check(not ValidMailAddress(StringOfChar('a', 65) + '@example.com'));
end;

procedure TTestMailMessage.HeaderInjectionIsRefused;
var
  M: TMailMessage;
begin
  M := TMailMessage.Create;
  try
    try
      M.Subject := 'hi'#13#10'Bcc: evil@example.com';
      Fail('subject with CRLF');
    except
      on EMailError do ;
    end;
    try
      M.FromName := 'Eve'#10'X: y';
      Fail('name with LF');
    except
      on EMailError do ;
    end;
    try
      M.AddTo('a@example.com', 'Bob'#13'Bcc: x@y.com');
      Fail('recipient name with CR');
    except
      on EMailError do ;
    end;
    try
      M.AddTo('a@example.com'#13#10'Bcc: x@y.com');
      Fail('address with CRLF');
    except
      on EMailError do ;
    end;
    try
      M.FromAddress := 'nope';
      Fail('bad sender');
    except
      on EMailError do ;
    end;
    try
      M.Attach('a'#13#10'b.txt');
      Fail('attachment with CRLF');
    except
      on EMailError do ;
    end;
    CheckEquals(0, M.ToList.Count, 'nothing half-added');
    CheckEquals('', M.Subject);
  finally
    M.Free;
  end;
end;

procedure TTestMailMessage.ValidateNeedsRecipientAndBody;
var
  M: TMailMessage;
begin
  M := TMailMessage.Create;
  try
    try
      M.Validate;
      Fail('empty');
    except
      on EMailError do ;
    end;
    M.FromAddress := 'a@example.com';
    M.Text := 'x';
    try
      M.Validate;
      Fail('no recipient');
    except
      on EMailError do ;
    end;
    M.AddBcc('b@example.com');
    try
      M.Validate;
      Fail('bcc only');
    except
      on EMailError do ;
    end;
    M.AddTo('c@example.com');
    M.Validate;
    M.Text := '';
    try
      M.Validate;
      Fail('no body');
    except
      on EMailError do ;
    end;
    M.Html := '<p>x</p>';
    M.Validate;
  finally
    M.Free;
  end;
end;

procedure TTestMailMessage.PayloadRoundTripKeepsEverything;
var
  A, B: TMailMessage;
begin
  A := Make;
  try
    B := TMailMessage.FromPayload(A.ToPayload);
    try
      CheckEquals(A.FromAddress, B.FromAddress);
      CheckEquals(A.FromName, B.FromName);
      CheckEquals(A.ReplyTo, B.ReplyTo);
      CheckEquals(A.Subject, B.Subject);
      CheckEquals(A.Text, B.Text, 'text with CRLF and UTF-8');
      CheckEquals(A.Html, B.Html, 'quotes and backslash');
      CheckEquals(1, B.ToList.Count);
      CheckEquals('ana@example.com', MailItemAddress(B.ToList[0]));
      CheckEquals('Ana, the "first"', MailItemName(B.ToList[0]));
      CheckEquals('bob@example.org', MailItemAddress(B.CcList[0]));
      CheckEquals('', MailItemName(B.CcList[0]));
      CheckEquals('hidden@example.net', MailItemAddress(B.BccList[0]));
      CheckEquals(2, B.AttachmentCount);
      CheckEquals('C:\files\a.pdf', B.Attachment[0]);
      CheckEquals('C:\files\b c.txt', B.Attachment[1]);
    finally
      B.Free;
    end;
  finally
    A.Free;
  end;
end;

procedure TTestMailMessage.PayloadWithoutSenderIsAllowedForQueueing;
var
  M, B: TMailMessage;
begin
  M := TMailMessage.Create;
  try
    M.AddTo('a@example.com');
    M.Text := 'x';
    B := TMailMessage.FromPayload(M.ToPayload);
    try
      CheckEquals('', B.FromAddress);
    finally
      B.Free;
    end;
  finally
    M.Free;
  end;
end;

procedure TTestMailMessage.BadPayloadRaises;
  procedure Bad(const APayload: string);
  var
    M: TMailMessage;
  begin
    try
      M := TMailMessage.FromPayload(APayload);
      M.Free;
      Fail('accepted: ' + APayload);
    except
      on EMailError do ;
    end;
  end;
begin
  Bad('');
  Bad('not json');
  Bad('{}');
  Bad('{"to":"nope","text":"x"}');
  Bad('{"to":"a@example.com"}');
  Bad('{"to":"a@example.com","text":"x","subject":"a\r\nb"}');
end;

procedure TTestMailMessage.LimitsAreEnforced;
var
  M: TMailMessage;
  I: Integer;
begin
  M := TMailMessage.Create;
  try
    for I := 1 to MaxMailRecipients do
      M.AddTo('u' + IntToStr(I) + '@example.com');
    try
      M.AddCc('one.more@example.com');
      Fail('recipient limit');
    except
      on EMailError do ;
    end;
    for I := 1 to MaxMailAttachments do
      M.Attach('f' + IntToStr(I) + '.txt');
    try
      M.Attach('one.more.txt');
      Fail('attachment limit');
    except
      on EMailError do ;
    end;
    try
      M.Subject := StringOfChar('x', MaxMailSubjectBytes + 1);
      Fail('subject limit');
    except
      on EMailError do ;
    end;
  finally
    M.Free;
  end;
end;

procedure TTestMailMessage.CopyIsIndependent;
var
  A, B: TMailMessage;
begin
  A := Make;
  try
    B := A.Copy;
    try
      B.AddTo('extra@example.com');
      B.Subject := 'changed';
      CheckEquals(1, A.ToList.Count);
      CheckEquals(2, B.ToList.Count);
      CheckEquals('Ol'#195#161' mundo', A.Subject);
    finally
      B.Free;
    end;
  finally
    A.Free;
  end;
end;

procedure TTestMailMessage.Base64MatchesTheRfcVectors;
begin
  CheckEquals('', Base64Encode(''));
  CheckEquals('Zg==', Base64Encode('f'));
  CheckEquals('Zm8=', Base64Encode('fo'));
  CheckEquals('Zm9v', Base64Encode('foo'));
  CheckEquals('Zm9vYg==', Base64Encode('foob'));
  CheckEquals('Zm9vYmE=', Base64Encode('fooba'));
  CheckEquals('Zm9vYmFy', Base64Encode('foobar'));
  CheckEquals('/+8A', Base64Encode(#255#239#0));
end;

procedure TTestMailMessage.HeaderTextIsEncodedOnlyWhenNeeded;
var
  S, Word: string;
  P: Integer;
begin
  CheckEquals('Hello world', EncodeHeaderText('Hello world'));
  CheckEquals('', EncodeHeaderText(''));
  CheckEquals('=?UTF-8?B?T2zDoQ==?=', EncodeHeaderText('Ol'#195#161));
  { long text: every word stays under 75 characters and none splits a character }
  S := EncodeHeaderText(StringOfChar(#195, 1) + StringOfChar(#169, 1) + StringOfChar('a', 100) +
    StringOfChar(#226, 1) + #130#172 + StringOfChar('b', 60));
  while S <> '' do
  begin
    P := Pos(' ', S);
    if P = 0 then P := Length(S) + 1;
    Word := Copy(S, 1, P - 1);
    Check(Length(Word) <= 75, 'word too long: ' + Word);
    Check(Copy(Word, 1, 10) = '=?UTF-8?B?', Word);
    Delete(S, 1, P);
  end;
end;

procedure TTestMailMessage.MailboxesAreQuotedOrEncoded;
var
  L: TStringList;
  BS: string;
begin
  BS := Chr(92);
  CheckEquals('a@example.com', FormatMailbox('a@example.com', ''));
  CheckEquals('Ana Silva <a@example.com>', FormatMailbox('a@example.com', 'Ana Silva'));
  CheckEquals('"Silva, Ana" <a@example.com>', FormatMailbox('a@example.com', 'Silva, Ana'));
  CheckEquals('"The ' + BS + '"boss' + BS + '" ' + BS + BS + ' x" <a@example.com>',
    FormatMailbox('a@example.com', 'The "boss" ' + BS + ' x'));
  CheckEquals('=?UTF-8?B?Sm9zw6k=?= <a@example.com>', FormatMailbox('a@example.com', 'Jos'#195#169));
  L := TStringList.Create;
  try
    L.Add('a@example.com'#9'Ana');
    L.Add('b@example.org');
    CheckEquals('Ana <a@example.com>, b@example.org', FormatMailboxList(L));
  finally
    L.Free;
  end;
end;

{ TTestMailer }

procedure TTestMailer.SetUp;
begin
  FMailer := TMemoryMailer.Create;
  FIMailer := FMailer;
  FStore := TMemoryJobStore.Create;
  FWorker := TJobWorker.Create(FStore);
  FIWorker := FWorker;
  FWorker.RetryBaseSeconds := 0;
  FJobs := TMailJobs.Create(FIMailer);
  FJobs.Attach(FIWorker);
end;

procedure TTestMailer.TearDown;
begin
  FIWorker := nil;
  FWorker := nil;
  FStore := nil;
  FreeAndNil(FJobs);
  FIMailer := nil;
  FMailer := nil;
end;

function TTestMailer.Msg: TMailMessage;
begin
  Result := TMailMessage.Create;
  Result.FromAddress := 'noreply@example.com';
  Result.AddTo('ana@example.com');
  Result.Subject := 'Hello';
  Result.Text := 'Body';
end;

procedure TTestMailer.MemoryMailerKeepsCopies;
var
  M, S: TMailMessage;
begin
  M := Msg;
  try
    FIMailer.Send(M);
    M.Subject := 'changed after sending';
  finally
    M.Free;
  end;
  CheckEquals(1, FMailer.Count);
  S := FMailer.Sent(0);
  try
    CheckEquals('Hello', S.Subject);
  finally
    S.Free;
  end;
  CheckNull(FMailer.Sent(5));
  FMailer.Clear;
  CheckEquals(0, FMailer.Count);
end;

procedure TTestMailer.DefaultSenderFillsAnEmptyOne;
var
  M, S: TMailMessage;
begin
  FMailer.DefaultFrom := 'default@example.com';
  FMailer.DefaultFromName := 'Default';
  M := Msg;
  try
    M.FromAddress := '';
    FIMailer.Send(M);
    CheckEquals('', M.FromAddress, 'the caller''s message is untouched');
  finally
    M.Free;
  end;
  S := FMailer.Sent(0);
  try
    CheckEquals('default@example.com', S.FromAddress);
    CheckEquals('Default', S.FromName);
  finally
    S.Free;
  end;
end;

procedure TTestMailer.NoSenderAtAllFails;
var
  M: TMailMessage;
begin
  M := Msg;
  try
    M.FromAddress := '';
    try
      FIMailer.Send(M);
      Fail('sent without sender');
    except
      on EMailError do ;
    end;
  finally
    M.Free;
  end;
  CheckEquals(0, FMailer.Count);
end;

procedure TTestMailer.QueuedMailIsSentByTheWorker;
var
  M, S: TMailMessage;
begin
  M := Msg;
  try
    QueueMail(FStore, M);
  finally
    M.Free;
  end;
  CheckEquals(1, FStore.Waiting);
  CheckEquals(0, FMailer.Count, 'nothing sent before the worker runs');
  CheckEquals(1, FIWorker.Work);
  CheckEquals(1, FMailer.Count);
  S := FMailer.Sent(0);
  try
    CheckEquals('ana@example.com', MailItemAddress(S.ToList[0]));
  finally
    S.Free;
  end;
  CheckEquals(0, FStore.Failed);
end;

procedure TTestMailer.TemporaryFailureRetriesThenSucceeds;
var
  M: TMailMessage;
begin
  FMailer.FailNext(2, False, 'connection refused');
  M := Msg;
  try
    QueueMail(FStore, M, 0, 5);
  finally
    M.Free;
  end;
  CheckEquals(3, FIWorker.Work, 'two failures, then the send');
  CheckEquals(1, FMailer.Count);
  CheckEquals(0, FStore.Failed);
end;

procedure TTestMailer.PermanentFailureIsBuriedAtOnce;
var
  M: TMailMessage;
  L: TObjectList;
begin
  FMailer.FailNext(1, True, '550 no such user');
  M := Msg;
  try
    QueueMail(FStore, M, 0, 5);
  finally
    M.Free;
  end;
  CheckEquals(1, FIWorker.Work, 'no retry');
  CheckEquals(0, FMailer.Count);
  CheckEquals(1, FStore.Failed);
  L := FStore.FailedJobs;
  try
    CheckEquals('EJobFatal: 550 no such user', TJob(L[0]).LastError);
  finally
    L.Free;
  end;
end;

procedure TTestMailer.UnreadablePayloadIsBuriedAtOnce;
begin
  FStore.Push(MailJobName, '{"to":"nobody"}', 0, 5);
  CheckEquals(1, FIWorker.Work);
  CheckEquals(1, FStore.Failed);
end;

initialization
  RegisterTest(TTestMailMessage.Suite);
  RegisterTest(TTestMailer.Suite);

end.
