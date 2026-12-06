"""Self-test of mock_smtp.py, using Python's own smtplib as an independent client.

    python -I test_mock_smtp.py        (from tests/tools)
"""

import json
import os
import smtplib
import ssl
import subprocess
import sys
import tempfile
import unittest
import urllib.error
import urllib.request
from email.message import EmailMessage

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mock_smtp  # noqa: E402


def make_message(subject="Hello", body="Body text", to="bob@example.com", sender="alice@example.com"):
    m = EmailMessage()
    m["From"], m["To"], m["Subject"] = sender, to, subject
    m.set_content(body)
    return m


class Base(unittest.TestCase):
    server_args = {}

    def setUp(self):
        self.server = mock_smtp.MockSmtp(**self.server_args).start()

    def tearDown(self):
        self.server.stop()

    def client(self):
        c = smtplib.SMTP(self.server.host, self.server.smtp_port, local_hostname="tester.local",
                          timeout=5)
        self.addCleanup(lambda: c.close())
        return c

    def control(self, method, path, body=None):
        url = "http://%s:%d%s" % (self.server.host, self.server.control_port, path)
        data = None if body is None else json.dumps(body).encode()
        req = urllib.request.Request(url, data=data, method=method)
        try:
            with urllib.request.urlopen(req, timeout=5) as r:
                raw = r.read()
                return r.status, (json.loads(raw) if raw else None)
        except urllib.error.HTTPError as e:
            raw = e.read()
            return e.code, (json.loads(raw) if raw else None)


class DeliveryTests(Base):
    def test_message_is_recorded_with_envelope_and_parsed_fields(self):
        m = make_message("Welcome", "Hi Bob")
        m.add_alternative("<p>Hi <b>Bob</b></p>", subtype="html")
        m.add_attachment(b"data", maintype="application", subtype="octet-stream", filename="a.bin")
        with self.client() as c:
            c.ehlo("tester.local")
            c.send_message(m, to_addrs=["bob@example.com", "carol@example.com"])
        (rec,) = self.server.messages
        self.assertEqual(rec["mail_from"], "alice@example.com")
        self.assertEqual(rec["rcpt_to"], ["bob@example.com", "carol@example.com"])
        self.assertEqual(rec["helo"], "tester.local")
        self.assertEqual(rec["subject"], "Welcome")
        self.assertEqual(rec["text"].strip(), "Hi Bob")
        self.assertIn("<b>Bob</b>", rec["html"])
        self.assertEqual(rec["attachments"], ["a.bin"])
        self.assertIsNone(rec["auth_user"])

    def test_utf8_subject_and_body_survive(self):
        m = make_message("Olá, ação", "Corpo com acentuação: çãõ")
        with self.client() as c:
            c.send_message(m)
        rec = self.server.messages[0]
        self.assertEqual(rec["subject"], "Olá, ação")
        self.assertIn("çãõ", rec["text"])

    def test_dot_stuffing_is_undone(self):
        m = make_message(body="line one\n.hidden dot\n..two dots\nlast")
        with self.client() as c:
            c.send_message(m)
        text = self.server.messages[0]["text"].replace("\r\n", "\n")
        self.assertIn("\n.hidden dot\n", text)
        self.assertIn("\n..two dots\n", text)

    def test_several_messages_on_one_connection_and_rset(self):
        with self.client() as c:
            c.send_message(make_message("one"))
            c.mail("a@example.com")
            c.rcpt("b@example.com")
            self.assertEqual(c.rset()[0], 250)
            c.send_message(make_message("two"))
        self.assertEqual([m["subject"] for m in self.server.messages], ["one", "two"])

    def test_protocol_order_is_enforced(self):
        with self.client() as c:
            self.assertEqual(c.docmd("RCPT TO:<x@y.z>")[0], 503)
            self.assertEqual(c.docmd("DATA")[0], 503)
            self.assertEqual(c.docmd("BOGUS")[0], 500)
            self.assertEqual(c.docmd("STARTTLS")[0], 502)
            self.assertEqual(c.docmd("MAIL FROM:<a@b.c>")[0], 503)   # no EHLO yet
            c.ehlo()
            self.assertEqual(c.docmd("MAIL FROM a@b.c")[0], 501)


class MagicRecipientTests(Base):
    def test_reject_is_a_permanent_recipient_refusal(self):
        with self.client() as c:
            with self.assertRaises(smtplib.SMTPRecipientsRefused) as cm:
                c.send_message(make_message(), to_addrs=["reject-me@example.com"])
            self.assertEqual(cm.exception.recipients["reject-me@example.com"][0], 550)
        self.assertEqual(self.server.messages, [])

    def test_tempfail_is_a_temporary_recipient_refusal(self):
        with self.client() as c:
            with self.assertRaises(smtplib.SMTPRecipientsRefused) as cm:
                c.send_message(make_message(), to_addrs=["tempfail@example.com"])
            self.assertEqual(cm.exception.recipients["tempfail@example.com"][0], 451)

    def test_one_bad_recipient_does_not_stop_the_good_one(self):
        with self.client() as c:
            refused = c.send_message(make_message(), to_addrs=["ok@example.com", "reject@example.com"])
        self.assertEqual(list(refused), ["reject@example.com"])
        self.assertEqual(self.server.messages[0]["rcpt_to"], ["ok@example.com"])

    def test_drop_closes_the_connection(self):
        with self.client() as c:
            with self.assertRaises(smtplib.SMTPServerDisconnected):
                c.send_message(make_message(), to_addrs=["drop@example.com"])

    def test_datafail_and_datatemp_refuse_after_data(self):
        for rcpt, code in (("datafail@example.com", 554), ("datatemp@example.com", 451)):
            with self.client() as c:
                with self.assertRaises(smtplib.SMTPDataError) as cm:
                    c.send_message(make_message(), to_addrs=[rcpt])
                self.assertEqual(cm.exception.smtp_code, code)
        self.assertEqual(self.server.messages, [])


class AuthTests(Base):
    server_args = {"require_auth": True, "users": {"bob": "secret"}}

    def test_mail_needs_auth(self):
        with self.client() as c:
            c.ehlo()
            with self.assertRaises(smtplib.SMTPSenderRefused) as cm:
                c.send_message(make_message())
            self.assertEqual(cm.exception.smtp_code, 530)

    def test_plain_and_login_both_work(self):
        for name, fn in (("PLAIN", "auth_plain"), ("LOGIN", "auth_login")):
            with self.client() as c:
                c.ehlo()
                c.user, c.password = "bob", "secret"
                self.assertIn("auth", c.esmtp_features)
                self.assertEqual(c.auth(name, getattr(c, fn), initial_response_ok=True)[0], 235)
                c.send_message(make_message(name))
        self.assertEqual([m["auth_user"] for m in self.server.messages], ["bob", "bob"])

    def test_wrong_password_is_535_and_leaves_you_unauthenticated(self):
        with self.client() as c:
            with self.assertRaises(smtplib.SMTPAuthenticationError) as cm:
                c.login("bob", "wrong")
            self.assertEqual(cm.exception.smtp_code, 535)
            with self.assertRaises(smtplib.SMTPSenderRefused):
                c.send_message(make_message())

    def test_password_is_not_written_to_the_transcript(self):
        with self.client() as c:
            c.login("bob", "secret")
        text = json.dumps(self.control("GET", "/transcripts")[1])
        self.assertNotIn("c2VjcmV0", text)       # base64("secret")
        self.assertNotIn("secret", text)


class NoAuthOfferedTests(Base):
    server_args = {"offer_auth": False}

    def test_auth_is_not_advertised(self):
        with self.client() as c:
            c.ehlo()
            self.assertNotIn("auth", c.esmtp_features)
            self.assertEqual(c.docmd("AUTH PLAIN AGJvYgBzZWNyZXQ=")[0], 502)


class LimitTests(Base):
    server_args = {"max_size": 2000, "max_rcpt": 2}

    def test_smtplib_declared_size_is_refused_at_mail(self):
        with self.client() as c:
            with self.assertRaises(smtplib.SMTPSenderRefused) as cm:
                c.send_message(make_message(body="x" * 5000))
            self.assertEqual(cm.exception.smtp_code, 552)

    def test_declared_size_over_the_limit_is_refused_at_mail(self):
        with self.client() as c:
            c.ehlo()
            self.assertEqual(c.docmd("MAIL FROM:<a@b.c> SIZE=5000")[0], 552)

    def test_actual_size_over_the_limit_is_refused_after_data(self):
        with self.client() as c:
            c.ehlo()
            c.esmtp_features.pop("size")       # smtplib would declare SIZE=, refused at MAIL
            with self.assertRaises(smtplib.SMTPDataError) as cm:
                c.send_message(make_message(body="x" * 5000))
            self.assertEqual(cm.exception.smtp_code, 552)
        self.assertEqual(self.server.messages, [])

    def test_too_many_recipients(self):
        with self.client() as c:
            refused = c.send_message(make_message(), to_addrs=["a@x.y", "b@x.y", "c@x.y"])
        self.assertEqual(list(refused), ["c@x.y"])


class ControlTests(Base):
    def test_messages_last_delete_and_health(self):
        self.assertEqual(self.control("GET", "/health"), (200, {"ok": True}))
        self.assertEqual(self.control("GET", "/messages/last")[0], 404)
        with self.client() as c:
            c.send_message(make_message("first"))
            c.send_message(make_message("second"))
        self.assertEqual(len(self.control("GET", "/messages")[1]), 2)
        self.assertEqual(self.control("GET", "/messages/last")[1]["subject"], "second")
        self.assertEqual(self.control("DELETE", "/messages")[0], 204)
        self.assertEqual(self.control("GET", "/messages")[1], [])

    def test_transcript_shows_the_dialogue(self):
        with self.client() as c:
            c.ehlo("me")
            c.send_message(make_message())
        (t,) = self.control("GET", "/transcripts")[1]
        self.assertEqual(t[0], "S: 220 mock-smtp ESMTP ready")
        sent = [line.upper() for line in t if line.startswith("C: ")]
        self.assertIn("C: EHLO ME", sent)
        self.assertTrue(any(line.startswith("C: MAIL FROM:") for line in sent))
        self.assertIn("C: QUIT", sent)

    def test_fail_next_answers_once_then_recovers(self):
        self.assertEqual(self.control("POST", "/config",
                                      {"fail_next": {"mail": "451 4.3.0 try later"}})[0], 200)
        with self.client() as c:
            with self.assertRaises(smtplib.SMTPSenderRefused) as cm:
                c.send_message(make_message())
            self.assertEqual(cm.exception.smtp_code, 451)
            c.rset()
            c.send_message(make_message())              # the failure was one-shot
        self.assertEqual(len(self.server.messages), 1)

    def test_fail_next_close_drops_the_connection(self):
        self.control("POST", "/config", {"fail_next": {"DATA": "close"}})
        with self.client() as c:
            with self.assertRaises(smtplib.SMTPServerDisconnected):
                c.send_message(make_message())

    def test_config_and_reset(self):
        self.assertEqual(self.control("POST", "/config", {"nonsense": 1})[0], 400)
        self.control("POST", "/config", {"require_auth": True})
        with self.client() as c:
            with self.assertRaises(smtplib.SMTPSenderRefused):
                c.send_message(make_message())
        self.control("POST", "/reset")
        with self.client() as c:
            c.send_message(make_message())
        self.assertEqual(len(self.server.messages), 1)


class OutDirTests(unittest.TestCase):
    def test_messages_are_also_written_as_eml_files(self):
        with tempfile.TemporaryDirectory() as d:
            server = mock_smtp.MockSmtp(out=d).start()
            try:
                with smtplib.SMTP(server.host, server.smtp_port, local_hostname="tester.local", timeout=5) as c:
                    c.send_message(make_message("on disk"))
                names = os.listdir(d)
                self.assertEqual(names, ["000001.eml"])
                with open(os.path.join(d, names[0]), "rb") as f:
                    self.assertIn(b"Subject: on disk", f.read())
            finally:
                server.stop()


CERT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "certs", "localhost.pem")


def client_context():
    ctx = ssl.create_default_context(cafile=CERT)   # trusts the test certificate, checks the name
    return ctx


class TlsTests(Base):
    server_args = {"cert": CERT, "tls_port": 0}

    def test_starttls_upgrades_and_the_message_is_marked(self):
        with self.client() as c:
            c.ehlo("tester.local")
            self.assertIn("starttls", c.esmtp_features)
            c.starttls(context=client_context())
            c.ehlo("tester.local")
            self.assertNotIn("starttls", c.esmtp_features)
            c.send_message(make_message("secure"))
        (rec,) = self.server.messages
        self.assertTrue(rec["tls"])

    def test_plain_session_is_marked_not_tls(self):
        with self.client() as c:
            c.send_message(make_message("plain"))
        self.assertFalse(self.server.messages[0]["tls"])

    def test_starttls_twice_is_refused(self):
        with self.client() as c:
            c.ehlo("tester.local")
            c.starttls(context=client_context())
            self.assertEqual(c.docmd("STARTTLS")[0], 503)

    def test_session_state_is_forgotten_after_starttls(self):
        with self.client() as c:
            c.ehlo("tester.local")
            c.starttls(context=client_context())
            self.assertEqual(c.docmd("MAIL FROM:<a@example.com>")[0], 503)   # EHLO again first

    def test_implicit_tls_port(self):
        with smtplib.SMTP_SSL(self.server.host, self.server.smtps_port, local_hostname="tester.local",
                              context=client_context(), timeout=5) as c:
            c.send_message(make_message("smtps"))
        self.assertTrue(self.server.messages[0]["tls"])

    def test_implicit_port_drops_a_plain_client(self):
        with self.assertRaises((smtplib.SMTPServerDisconnected, ConnectionError, OSError)):
            with smtplib.SMTP(self.server.host, self.server.smtps_port, local_hostname="tester.local",
                              timeout=1) as c:
                c.noop()

    def test_client_that_does_not_trust_the_certificate_fails(self):
        with self.client() as c:
            c.ehlo("tester.local")
            with self.assertRaises(ssl.SSLError):
                c.starttls(context=ssl.create_default_context())

    def test_require_tls_refuses_auth_and_mail_until_encrypted(self):
        self.control("POST", "/config", {"require_tls": True})
        with self.client() as c:
            c.ehlo("tester.local")
            self.assertEqual(c.docmd("MAIL FROM:<a@example.com>")[0], 530)
            self.assertEqual(c.docmd("AUTH PLAIN AGJvYgBzZWNyZXQ=")[0], 530)
            c.starttls(context=client_context())
            c.ehlo("tester.local")
            c.send_message(make_message("now fine"))
        self.assertEqual(len(self.server.messages), 1)

    def test_auth_works_inside_tls(self):
        self.control("POST", "/config", {"require_tls": True})
        with self.client() as c:
            c.ehlo("tester.local")
            c.starttls(context=client_context())
            c.ehlo("tester.local")
            c.login("bob", "secret")
            c.send_message(make_message("with auth"))
        self.assertEqual(self.server.messages[0]["auth_user"], "bob")


class NoCertTests(Base):
    def test_tls_port_without_cert_is_an_error(self):
        with self.assertRaises(ValueError):
            mock_smtp.MockSmtp(tls_port=0)

    def test_starttls_is_not_offered_without_a_cert(self):
        with self.client() as c:
            c.ehlo("tester.local")
            self.assertNotIn("starttls", c.esmtp_features)


class CommandLineTests(unittest.TestCase):
    def test_ready_line_and_serving(self):
        script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "mock_smtp.py")
        proc = subprocess.Popen([sys.executable, "-I", script, "--port", "0"],
                                stdout=subprocess.PIPE, text=True)
        try:
            line = proc.stdout.readline().strip()
            self.assertRegex(line, r"^READY smtp=\d+ control=\d+$")
            smtp_port = int(line.split()[1].split("=")[1])
            with smtplib.SMTP("127.0.0.1", smtp_port, local_hostname="tester.local", timeout=5) as c:
                self.assertEqual(c.noop()[0], 250)
        finally:
            proc.terminate()
            proc.wait(timeout=5)
            proc.stdout.close()


class TlsCommandLineTest(unittest.TestCase):
    def test_ready_line_has_the_tls_port(self):
        script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "mock_smtp.py")
        proc = subprocess.Popen([sys.executable, "-I", script, "--port", "0", "--cert", CERT,
                                 "--tls-port", "0"], stdout=subprocess.PIPE, text=True)
        try:
            line = proc.stdout.readline().strip()
            self.assertRegex(line, r"^READY smtp=\d+ control=\d+ smtps=\d+$")
        finally:
            proc.terminate()
            proc.wait(timeout=5)
            proc.stdout.close()


if __name__ == "__main__":
    unittest.main(verbosity=1)
