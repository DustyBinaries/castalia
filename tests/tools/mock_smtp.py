#!/usr/bin/env python
"""A mock SMTP server for testing Castalia's mail code (TIdSMTP) without a real mail server.

Standard library only (Python 3.8+). Nothing is ever relayed: every accepted message is
kept in memory, and can be read back over a small HTTP control port.

    python mock_smtp.py --port 2525 --control-port 2526
    python mock_smtp.py --port 0                       # OS picks both ports; read them from the READY line

On start it prints one line to stdout and flushes it:   READY smtp=<port> control=<port>

SMTP side (plain text; STARTTLS answers 502 unless --cert is given)
    EHLO/HELO, AUTH PLAIN, AUTH LOGIN, MAIL FROM, RCPT TO, DATA (dot-unstuffing), RSET,
    NOOP, VRFY, QUIT. Several messages per connection are fine.

Magic recipients (the local part, before the @, decides; no setup needed):
    reject*     RCPT answers 550 5.1.1 (permanent)
    tempfail*   RCPT answers 451 4.2.1 (temporary)
    drop*       the server closes the connection when it sees this RCPT
    datafail*   the message is refused after DATA with 554 5.6.0 (permanent)
    datatemp*   the message is refused after DATA with 451 4.3.0 (temporary)

Options: --require-auth (MAIL needs a successful AUTH), --user NAME:PASSWORD (repeatable;
with none, any credentials are accepted), --no-auth (do not offer AUTH), --max-size BYTES,
--max-rcpt N, --greeting-delay SECONDS, --host (default 127.0.0.1), --out DIR (also write
each message as DIR/<id>.eml).
TLS: --cert FILE (PEM with certificate and key; tests/tools/certs/localhost.pem is a
self-signed one for CN/SAN localhost and 127.0.0.1) offers STARTTLS; --tls-port N adds a
second listener that is TLS from the first byte (implicit, "smtps"; needs --cert; 0 = any
free port, announced as smtps=N at the end of the READY line); --require-tls refuses AUTH
and MAIL until the session is encrypted (530). A message records "tls": true/false.

HTTP control port (JSON):
    GET    /health            -> {"ok": true}
    GET    /messages          -> every accepted message (see below)
    GET    /messages/last     -> the newest one, 404 when there is none
    DELETE /messages          -> forget the messages
    GET    /transcripts       -> one list of "C: ..." / "S: ..." lines per connection
    POST   /config            -> change settings at run time, e.g.
                                 {"require_auth": true, "users": {"bob": "secret"},
                                  "max_size": 1000, "fail_next": {"MAIL": "451 4.3.0 later"}}
                                 fail_next answers the next command of that verb (once per
                                 entry) with the given reply line instead of handling it;
                                 "close" as the reply drops the connection instead.
    POST   /reset             -> messages, transcripts and settings back to the start-up values

A message is {"id", "received", "helo", "auth_user", "mail_from", "rcpt_to": [...],
"size", "raw" (the DATA text, latin-1 decoded so any bytes survive), "headers":
[[name, value], ...] (decoded), "subject", "text" (first text/plain part), "html",
"attachments": [filenames]}.
"""

import argparse
import base64
import copy
import email
import email.policy
import json
import os
import re
import socketserver
import ssl
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

MAX_LINE = 4096


class State:
    """Everything shared between connections, behind one lock."""

    def __init__(self, options):
        self.lock = threading.Lock()
        self.defaults = dict(options)
        self.config = dict(options)
        self.messages = []
        self.transcripts = []
        self.counter = 0

    def cfg(self, key):
        with self.lock:
            return copy.deepcopy(self.config.get(key))

    def update(self, changes):
        with self.lock:
            for key, value in changes.items():
                if key not in self.defaults:
                    raise KeyError("unknown setting: %s" % key)
                if key == "fail_next":
                    value = {str(k).upper(): v for k, v in value.items()}
                self.config[key] = value

    def reset(self):
        with self.lock:
            self.config = copy.deepcopy(self.defaults)
            self.messages = []
            self.transcripts = []

    def take_failure(self, verb):
        """The one-shot reply configured for this verb, if any (and forget it)."""
        with self.lock:
            return self.config.get("fail_next", {}).pop(verb, None)

    def check_login(self, user, password):
        users = self.cfg("users")
        if not users:
            return True
        return users.get(user) == password

    def next_id(self):
        with self.lock:
            self.counter += 1
            return "%06d" % self.counter


def parse_message(raw_bytes):
    """Headers, subject and bodies of a message, decoded; never raises."""
    info = {"headers": [], "subject": "", "text": "", "html": "", "attachments": []}
    try:
        msg = email.message_from_bytes(raw_bytes, policy=email.policy.default)
        info["headers"] = [[k, str(v)] for k, v in msg.items()]
        info["subject"] = str(msg.get("Subject", ""))
        text = msg.get_body(preferencelist=("plain",))
        html = msg.get_body(preferencelist=("html",))
        if text is not None:
            info["text"] = text.get_content()
        if html is not None:
            info["html"] = html.get_content()
        info["attachments"] = [p.get_filename() or "" for p in msg.iter_attachments()]
    except Exception as exc:  # a test sending garbage must still be recorded
        info["parse_error"] = "%s: %s" % (type(exc).__name__, exc)
    return info


class SmtpHandler(socketserver.StreamRequestHandler):
    server_state = None  # set by MockSmtp
    implicit_tls = False  # the listener that is encrypted from the first byte
    tls = False

    def setup(self):
        if self.implicit_tls:
            self.request = self.server_state.ssl_context.wrap_socket(self.request, server_side=True)
            self.tls = True
        super().setup()

    # -- plumbing ----------------------------------------------------------------

    def finish(self):
        try:
            super().finish()
        finally:
            self.connection.close()   # after STARTTLS this is the ssl socket, not the one the server tracks

    def log(self, who, text):
        self.transcript.append("%s: %s" % (who, text))

    def send(self, line):
        self.log("S", line)
        self.wfile.write((line + "\r\n").encode("latin-1", "replace"))
        self.wfile.flush()

    def readline(self):
        data = self.rfile.readline(MAX_LINE + 2)
        if not data:
            return None
        return data.decode("latin-1").rstrip("\r\n")

    def reset_transaction(self):
        self.mail_from = None
        self.rcpts = []
        self.max_size_declared = None

    # -- session -----------------------------------------------------------------

    def handle(self):
        st = self.server_state
        self.transcript = []
        with st.lock:
            st.transcripts.append(self.transcript)
        self.helo = None
        self.auth_user = None
        self.reset_transaction()
        try:
            delay = st.cfg("greeting_delay") or 0
            if delay:
                time.sleep(delay)
            self.send("220 mock-smtp ESMTP ready")
            while True:
                line = self.readline()
                if line is None:
                    break
                self.log("C", line)
                if not self.command(line):
                    break
        except (ConnectionError, OSError):
            pass

    def command(self, line):
        """Handles one command line; False ends the connection."""
        st = self.server_state
        verb, _, rest = line.partition(" ")
        verb = verb.upper()
        rest = rest.strip()

        forced = st.take_failure(verb)
        if forced is not None:
            if forced == "close":
                return False
            self.send(forced)
            return True

        if verb in ("EHLO", "HELO"):
            if not rest:
                self.send("501 5.5.4 Syntax: %s hostname" % verb)
                return True
            self.helo = rest
            self.reset_transaction()
            if verb == "HELO":
                self.send("250 mock-smtp")
                return True
            lines = ["mock-smtp greets %s" % rest, "8BITMIME", "PIPELINING"]
            if st.ssl_context is not None and not self.tls:
                lines.append("STARTTLS")
            max_size = st.cfg("max_size")
            lines.append("SIZE %d" % max_size if max_size else "SIZE")
            if st.cfg("offer_auth"):
                lines.append("AUTH PLAIN LOGIN")
            lines.append("HELP")
            for i, text in enumerate(lines):
                self.send("250%s%s" % ("-" if i < len(lines) - 1 else " ", text))
        elif verb == "AUTH":
            self.do_auth(rest)
        elif verb == "MAIL":
            self.do_mail(rest)
        elif verb == "RCPT":
            return self.do_rcpt(rest)
        elif verb == "DATA":
            self.do_data()
        elif verb == "RSET":
            self.reset_transaction()
            self.send("250 2.0.0 OK")
        elif verb == "NOOP":
            self.send("250 2.0.0 OK")
        elif verb == "VRFY":
            self.send("252 2.5.2 Cannot VRFY user, but will accept message")
        elif verb == "STARTTLS":
            return self.do_starttls()
        elif verb == "QUIT":
            self.send("221 2.0.0 Bye")
            return False
        else:
            self.send("500 5.5.2 Command not recognized")
        return True

    # -- commands ----------------------------------------------------------------

    def tls_missing(self):
        if self.server_state.cfg("require_tls") and not self.tls:
            self.send("530 5.7.0 Must issue a STARTTLS command first")
            return True
        return False

    def do_starttls(self):
        st = self.server_state
        if st.ssl_context is None:
            self.send("502 5.5.1 STARTTLS is not available: start the mock with --cert")
            return True
        if self.tls:
            self.send("503 5.5.1 TLS is already active")
            return True
        self.send("220 2.0.0 Ready to start TLS")
        try:
            self.request = st.ssl_context.wrap_socket(self.connection, server_side=True)
        except (ssl.SSLError, OSError):
            self.log("S", "(TLS handshake failed)")
            return False
        self.connection = self.request
        self.rfile = self.connection.makefile("rb", -1)
        self.wfile = self.connection.makefile("wb", 0)
        self.tls = True
        # RFC 3207: forget everything learnt before the handshake
        self.helo = None
        self.auth_user = None
        self.reset_transaction()
        self.log("S", "(TLS started)")
        return True

    def do_auth(self, rest):
        st = self.server_state
        if self.helo is None:
            return self.send("503 5.5.1 Say EHLO first")
        if self.tls_missing():
            return
        if not st.cfg("offer_auth"):
            return self.send("502 5.5.1 AUTH not offered")
        if self.auth_user is not None:
            return self.send("503 5.5.1 Already authenticated")
        parts = rest.split()
        mech = parts[0].upper() if parts else ""
        try:
            if mech == "PLAIN":
                blob = parts[1] if len(parts) > 1 else self.challenge("")
                if blob is None:
                    return self.send("501 5.7.0 Authentication cancelled")
                fields = base64.b64decode(blob, validate=True).decode("utf-8").split("\0")
                if len(fields) != 3:
                    return self.send("501 5.5.2 Malformed PLAIN response")
                user, password = fields[1], fields[2]
            elif mech == "LOGIN":
                first = parts[1] if len(parts) > 1 else self.challenge("VXNlcm5hbWU6")
                if first is None:
                    return self.send("501 5.7.0 Authentication cancelled")
                user = base64.b64decode(first, validate=True).decode("utf-8")
                second = self.challenge("UGFzc3dvcmQ6")
                if second is None:
                    return self.send("501 5.7.0 Authentication cancelled")
                password = base64.b64decode(second, validate=True).decode("utf-8")
            else:
                return self.send("504 5.5.4 Unrecognized authentication type")
        except ValueError:
            return self.send("501 5.5.2 Cannot decode the response")
        if st.check_login(user, password):
            self.auth_user = user
            self.send("235 2.7.0 Authentication successful")
        else:
            self.send("535 5.7.8 Authentication credentials invalid")

    def challenge(self, text):
        """Sends a 334 and returns the client's reply, or None when it sent '*'."""
        self.send("334 %s" % text)
        reply = self.readline()
        if reply is None:
            raise ConnectionError("closed during AUTH")
        self.log("C", reply if reply == "*" else "<base64 hidden>")
        return None if reply == "*" else reply

    def do_mail(self, rest):
        st = self.server_state
        if self.helo is None:
            return self.send("503 5.5.1 Say EHLO first")
        if self.tls_missing():
            return
        if st.cfg("require_auth") and self.auth_user is None:
            return self.send("530 5.7.0 Authentication required")
        if self.mail_from is not None:
            return self.send("503 5.5.1 Nested MAIL command")
        m = re.match(r"FROM:\s*<([^>]*)>(.*)$", rest, re.I)
        if not m:
            return self.send("501 5.5.4 Syntax: MAIL FROM:<address>")
        size = re.search(r"\bSIZE=(\d+)", m.group(2), re.I)
        max_size = st.cfg("max_size")
        if size and max_size and int(size.group(1)) > max_size:
            return self.send("552 5.3.4 Message size exceeds the limit")
        self.mail_from = m.group(1)
        self.send("250 2.1.0 Sender OK")

    def do_rcpt(self, rest):
        st = self.server_state
        if self.mail_from is None:
            self.send("503 5.5.1 Need MAIL before RCPT")
            return True
        m = re.match(r"TO:\s*<([^>]*)>", rest, re.I)
        if not m or not m.group(1):
            self.send("501 5.1.3 Syntax: RCPT TO:<address>")
            return True
        addr = m.group(1)
        local = addr.split("@")[0].lower()
        if local.startswith("drop"):
            return False
        if local.startswith("reject"):
            self.send("550 5.1.1 Mailbox unavailable")
        elif local.startswith("tempfail"):
            self.send("451 4.2.1 Mailbox temporarily unavailable")
        elif len(self.rcpts) >= (st.cfg("max_rcpt") or 100):
            self.send("452 4.5.3 Too many recipients")
        else:
            self.rcpts.append(addr)
            self.send("250 2.1.5 Recipient OK")
        return True

    def do_data(self):
        st = self.server_state
        if self.mail_from is None or not self.rcpts:
            return self.send("503 5.5.1 Need MAIL and RCPT before DATA")
        self.send("354 End data with <CR><LF>.<CR><LF>")
        lines, size, too_big = [], 0, False
        max_size = st.cfg("max_size")
        while True:
            line = self.readline()
            if line is None:
                raise ConnectionError("closed during DATA")
            if line == ".":
                break
            if line.startswith("."):
                line = line[1:]
            size += len(line) + 2
            if max_size and size > max_size:
                too_big = True  # keep reading to the dot, then refuse
            elif not too_big:
                lines.append(line)
        self.log("C", "<%d bytes of message data>" % size)
        locals_ = [a.split("@")[0].lower() for a in self.rcpts]
        mail_from, rcpts = self.mail_from, self.rcpts
        self.reset_transaction()
        if too_big:
            return self.send("552 5.3.4 Message size exceeds the limit")
        if any(x.startswith("datafail") for x in locals_):
            return self.send("554 5.6.0 Message refused")
        if any(x.startswith("datatemp") for x in locals_):
            return self.send("451 4.3.0 Message temporarily refused")
        raw = ("\r\n".join(lines) + "\r\n").encode("latin-1")
        msg_id = st.next_id()
        record = {
            "id": msg_id,
            "received": time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime()) + "Z",
            "helo": self.helo,
            "auth_user": self.auth_user,
            "tls": self.tls,
            "mail_from": mail_from,
            "rcpt_to": rcpts,
            "size": len(raw),
            "raw": raw.decode("latin-1"),
        }
        record.update(parse_message(raw))
        out = st.cfg("out")
        if out:
            os.makedirs(out, exist_ok=True)
            with open(os.path.join(out, msg_id + ".eml"), "wb") as f:
                f.write(raw)
        with st.lock:
            st.messages.append(record)
        self.send("250 2.0.0 OK queued as %s" % msg_id)


class ThreadedSmtp(socketserver.ThreadingMixIn, socketserver.TCPServer):
    allow_reuse_address = True
    daemon_threads = True

    def handle_error(self, request, client_address):
        pass  # a client that drops or fails the handshake is not news


class QuietHTTPServer(HTTPServer):
    """HTTPServer without the getfqdn() lookup in server_bind, which takes about a second
    on Windows."""

    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name = self.server_address[0]
        self.server_port = self.server_address[1]


class ControlHandler(BaseHTTPRequestHandler):
    state = None

    def log_message(self, *args):  # keep test output quiet
        pass

    def reply(self, status, body=None):
        data = b"" if body is None else json.dumps(body).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def read_json(self):
        n = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(n) or b"{}")

    def do_GET(self):
        st = self.state
        path = self.path.split("?")[0].rstrip("/")
        if path == "/health":
            self.reply(200, {"ok": True})
        elif path == "/messages":
            with st.lock:
                self.reply(200, list(st.messages))
        elif path == "/messages/last":
            with st.lock:
                last = st.messages[-1] if st.messages else None
            self.reply(200, last) if last else self.reply(404, {"error": "no messages"})
        elif path == "/transcripts":
            with st.lock:
                self.reply(200, [list(t) for t in st.transcripts])
        else:
            self.reply(404, {"error": "not found"})

    def do_DELETE(self):
        if self.path.split("?")[0].rstrip("/") == "/messages":
            with self.state.lock:
                self.state.messages = []
            self.reply(204)
        else:
            self.reply(404, {"error": "not found"})

    def do_POST(self):
        path = self.path.split("?")[0].rstrip("/")
        try:
            if path == "/config":
                self.state.update(self.read_json())
                self.reply(200, {"ok": True})
            elif path == "/reset":
                self.state.reset()
                self.reply(200, {"ok": True})
            else:
                self.reply(404, {"error": "not found"})
        except (KeyError, ValueError) as exc:
            self.reply(400, {"error": str(exc)})


class MockSmtp:
    """The server as an object, for in-process use (see test_mock_smtp.py)."""

    def __init__(self, host="127.0.0.1", port=0, control_port=0, require_auth=False,
                 users=None, offer_auth=True, max_size=0, max_rcpt=100,
                 greeting_delay=0, out=None, cert=None, tls_port=None, require_tls=False):
        options = {"require_auth": require_auth, "users": users or {}, "offer_auth": offer_auth,
                   "max_size": max_size, "max_rcpt": max_rcpt, "greeting_delay": greeting_delay,
                   "out": out, "fail_next": {}, "require_tls": require_tls}
        self.state = State(options)
        self.state.ssl_context = None
        if cert:
            ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            ctx.load_cert_chain(cert)
            self.state.ssl_context = ctx
        elif tls_port is not None:
            raise ValueError("tls_port needs a cert")
        handler = type("Handler", (SmtpHandler,), {"server_state": self.state})
        control = type("Control", (ControlHandler,), {"state": self.state})
        self._smtp = ThreadedSmtp((host, port), handler)
        self._http = QuietHTTPServer((host, control_port), control)
        self.host = host
        self._smtps = None
        self.smtps_port = None
        if tls_port is not None:
            tls_handler = type("TlsHandler", (handler,), {"implicit_tls": True})
            self._smtps = ThreadedSmtp((host, tls_port), tls_handler)
            self.smtps_port = self._smtps.server_address[1]
        self.smtp_port = self._smtp.server_address[1]
        self.control_port = self._http.server_address[1]
        self._threads = []

    def _servers(self):
        return [s for s in (self._smtp, self._smtps, self._http) if s is not None]

    def start(self):
        for server in self._servers():
            t = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.02},
                                 daemon=True)
            t.start()
            self._threads.append(t)
        return self

    def stop(self):
        for server in self._servers():
            server.shutdown()
            server.server_close()

    @property
    def messages(self):
        with self.state.lock:
            return list(self.state.messages)


def main(argv=None):
    p = argparse.ArgumentParser(description="Mock SMTP server for tests (nothing is relayed).")
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=2525, help="SMTP port (0 = any free port)")
    p.add_argument("--control-port", type=int, default=None,
                   help="HTTP control port (default: SMTP port + 1, or any free port with --port 0)")
    p.add_argument("--require-auth", action="store_true")
    p.add_argument("--no-auth", action="store_true", help="do not offer AUTH")
    p.add_argument("--user", action="append", default=[], metavar="NAME:PASSWORD")
    p.add_argument("--max-size", type=int, default=0, metavar="BYTES")
    p.add_argument("--max-rcpt", type=int, default=100)
    p.add_argument("--greeting-delay", type=float, default=0, metavar="SECONDS")
    p.add_argument("--out", help="also write each message to DIR/<id>.eml")
    p.add_argument("--cert", metavar="PEM", help="certificate and key in one PEM file: offers STARTTLS")
    p.add_argument("--tls-port", type=int, default=None, metavar="PORT",
                   help="also listen with TLS from the first byte (needs --cert; 0 = any free port)")
    p.add_argument("--require-tls", action="store_true", help="530 for AUTH/MAIL before TLS")
    a = p.parse_args(argv)
    if a.tls_port is not None and not a.cert:
        p.error("--tls-port needs --cert")

    users = {}
    for item in a.user:
        name, sep, password = item.partition(":")
        if not sep:
            p.error("--user wants NAME:PASSWORD")
        users[name] = password
    control = a.control_port
    if control is None:
        control = 0 if a.port == 0 else a.port + 1
    server = MockSmtp(a.host, a.port, control, a.require_auth, users, not a.no_auth,
                      a.max_size, a.max_rcpt, a.greeting_delay, a.out, a.cert, a.tls_port,
                      a.require_tls).start()
    ready = "READY smtp=%d control=%d" % (server.smtp_port, server.control_port)
    if server.smtps_port is not None:
        ready += " smtps=%d" % server.smtps_port
    print(ready, flush=True)
    try:
        while True:
            time.sleep(3600)
    except KeyboardInterrupt:
        pass
    finally:
        server.stop()
    return 0


if __name__ == "__main__":
    sys.exit(main())
