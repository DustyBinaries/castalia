# Mail

`CastaliaMail` (no network code) and `CastaliaMailSmtp` (Indy `TIdSMTP`).

```pascal
M := TMailMessage.Create;
try
  M.FromAddress := 'noreply@example.com';
  M.FromName := 'Castalia';
  M.AddTo('ana@example.com', 'Ana');       // AddCc, AddBcc too
  M.Subject := 'Welcome';
  M.Text := 'Hello Ana';
  M.Html := '<p>Hello <b>Ana</b></p>';     // text + html = multipart/alternative
  M.Attach('C:\files\terms.pdf');          // read when the message is sent
  Mailer.Send(M);                           // now, on this thread
  QueueMail(Store, M);                      // or later, by a job worker
finally
  M.Free;
end;
```

## Mailers

`IMailer.Send(Message)` is the whole contract and is safe to call from several threads.

- `TSmtpMailer` opens one connection per message and closes it, so it can be shared with a
  queue worker. `CreateSmtpMailer(Config)` / `AddSmtpMailer(Container, Config)` read:

  | key | default |
  |---|---|
  | `mail.host` / `mail.port` | `127.0.0.1` / `25` |
  | `mail.user` / `mail.password` | none (AUTH only when a user is set) |
  | `mail.from` / `mail.from_name` | the sender for messages that have none |
  | `mail.timeout_ms` | `15000` |
  | `mail.helo` | `localhost` |
  | `mail.allow_plain_auth` | `false` |
  | `mail.tls` | `none`, `starttls` (port 587) or `implicit` (port 465) |
  | `mail.tls_verify` | `true` |
  | `mail.ca_file` | PEM file of trusted CA certificates |
  | `mail.ssl_lib_path` | folder with the OpenSSL DLLs |

- `TMemoryMailer` keeps copies (`Count`, `Sent(i)`) and `FailNext(count, permanent, text)`
  makes the next sends fail: for tests and for development without a server.

## Safety

Addresses are checked (plain ASCII `local@domain`, no quoted locals, no IDN), names and
the subject may not hold control characters, and there are limits (100 recipients, 20
attachments), so a CR/LF can never start a new header. A `Bcc` is in the SMTP envelope
only, never in the headers.

Without TLS, a mailer with a user name refuses to talk to any host but the local machine
unless `AllowPlainAuth` is set, because the password would cross the network in clear
text. Use that only for a relay on a trusted network.

## TLS

`mail.tls=starttls` upgrades the connection (and stops if the server does not offer it, so
there is no silent fallback to clear text); `implicit` is TLS from the first byte. The
password is sent only after the handshake. It uses Indy's OpenSSL handler, so it needs the
32-bit **OpenSSL 1.0.x** DLLs (`libeay32.dll`, `ssleay32.dll`) next to the program or in
`mail.ssl_lib_path` (the ACBr bundle has them in `DLLs\OpenSSL\1.0.2.21\x86`; Indy 10 on
Delphi 7 cannot use OpenSSL 1.1 or 3). TLS 1.1 and 1.2 are enabled, older protocols are
not. The folder is handed to Indy once per process.

The server certificate is verified by default: the chain against `mail.ca_file`, and the
host name against the certificate's DNS/IP alternative names (the CN only when there are
none; `*.` wildcards cover one label). Delphi 7 has no system certificate store, so a
verifying mailer **refuses to connect without `mail.ca_file`**; point it at a CA bundle
(for example the one curl ships) or at the server's own certificate for a private relay.
`mail.tls_verify=false` still encrypts but accepts any server, so a man in the middle
works: say so when you use it. A failed check raises `EMailError` with `TLS:` and the
reason (not valid for the host, issuer not in `ca_file`, expired, ...), which a queued job
retries.

## Encoding

Bodies go out as UTF-8 quoted-printable. Subject and names are written as RFC 2047
`=?UTF-8?B?...?=` words by `EncodeHeaderText` and passed to Indy as extra headers: Indy
converts header text from the system code page, which mangles UTF-8 (a euro sign came
out as a comma). `FormatMailbox` quotes a name when it needs it.

## Errors and the queue

- `EMailError`: could not be sent as asked (bad message, refused connection, timeout, a 4xx
  reply). A queued job is retried with the worker's backoff.
- `EMailPermanent` (an `EMailError`): the server refused for good (any 5xx, including a bad
  password) or an attachment file is missing. If the server refuses one recipient the
  whole message is refused.

`QueueMail(Store, Message, DelaySeconds, MaxAttempts)` pushes a `castalia.mail` job whose
payload is the message as flat JSON (attachments by path). Register the handler on the
worker; the `TMailJobs` object must outlive it:

```pascal
Jobs := TMailJobs.Create(Mailer);
Jobs.Attach(App.Worker);
```

`TMailJobs.Handle` turns `EMailPermanent` and an unreadable payload into `EJobFatal`
(`CastaliaQueue`): the job is kept as failed at once instead of being retried. A handler of
yours can raise `EJobFatal` for the same reason.

## Testing

`tests/tools/mock_smtp.py` is a mock SMTP server (see `tests/tools/README.md`); the SMTP
tests in `tests/TestCastaliaMailSmtp.pas` start it on free ports, send real messages and
read them back over its control port. Without Python on PATH those tests do nothing.

## Not built

TLS client certificates, OpenSSL 1.1/3, inline images, custom headers, a Magister `mail:test`
command, a Glass Bead mail view helper, and a per-recipient result (one refusal fails the
message).
