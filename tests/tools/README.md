# Test tools

## `mock_smtp.py`: a mock SMTP server

For testing mail code (`TIdSMTP`) without a real mail server. Python 3.8+, standard
library only. Nothing is relayed: messages are kept in memory (and optionally in `.eml`
files) and read back over an HTTP control port.

    python mock_smtp.py --port 2525 --control-port 2526
    python mock_smtp.py --port 0        # any free ports; the first stdout line says which:
                                        #   READY smtp=<port> control=<port>

Run `python -I test_mock_smtp.py` here (or `make test-tools` in `tests/`) for its own test
suite, which drives it with Python's `smtplib`.

What it speaks: `EHLO`/`HELO`, `AUTH PLAIN` and `AUTH LOGIN`, `MAIL FROM` (with `SIZE`),
`RCPT TO`, `DATA` (dot-unstuffing), `RSET`, `NOOP`, `VRFY`, `QUIT`. No TLS: `STARTTLS` is
answered `502`.

**Magic recipients** trigger failures with no setup, by the part before the `@`:

| Starts with | Result |
|---|---|
| `reject` | `RCPT` answered `550 5.1.1` (permanent) |
| `tempfail` | `RCPT` answered `451 4.2.1` (temporary) |
| `drop` | the connection is closed at that `RCPT` |
| `datafail` | message refused after `DATA` with `554` |
| `datatemp` | message refused after `DATA` with `451` |

**Options:** `--require-auth`, `--user NAME:PASSWORD` (repeatable; with none, any
credentials are accepted), `--no-auth` (do not offer `AUTH`), `--max-size BYTES`,
`--max-rcpt N`, `--greeting-delay SECONDS`, `--out DIR`, `--host`.

**Control port (JSON over HTTP):**

| Request | Does |
|---|---|
| `GET /health` | `{"ok": true}` |
| `GET /messages`, `GET /messages/last` | what was accepted: envelope (`mail_from`, `rcpt_to`, `auth_user`, `helo`), `raw`, decoded `headers`, `subject`, `text`, `html`, `attachments` |
| `DELETE /messages` | forget them |
| `GET /transcripts` | the `C:`/`S:` dialogue of every connection (passwords are not logged) |
| `POST /config` | change settings at run time, e.g. `{"fail_next": {"MAIL": "451 4.3.0 later"}}` answers the next `MAIL` with that line once (`"close"` drops the connection); also `require_auth`, `users`, `max_size`, `max_rcpt`, `offer_auth`, `greeting_delay` |
| `POST /reset` | back to the start-up settings, messages and transcripts cleared |
