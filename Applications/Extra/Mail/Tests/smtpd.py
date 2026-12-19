#!/usr/bin/python3
# Test SMTP server for the Mail app: 127.0.0.1:10587 (STARTTLS required
# before AUTH) and 127.0.0.1:10465 (TLS from the start). AUTH PLAIN/LOGIN
# with test@localhost / testpass. Each message is kept in
# /var/tmp/mailtest/sent/ and, when sent to test@localhost, delivered to
# the test Maildir too.
import os, ssl, time, asyncio
from aiosmtpd.controller import Controller
from aiosmtpd.smtp import AuthResult, LoginPassword

T = "/var/tmp/mailtest"
os.makedirs(os.path.join(T, "sent"), exist_ok=True)
n = 0


class Handler:
    async def handle_DATA(self, server, session, envelope):
        global n
        n += 1
        name = "%d.S%d.smtp" % (int(time.time()), n)
        data = envelope.original_content or envelope.content
        if isinstance(data, str):
            data = data.encode()
        head = ("X-Test-Envelope: from=%s to=%s auth=%s\r\n" %
                (envelope.mail_from, ",".join(envelope.rcpt_tos),
                 session.authenticated)).encode()
        with open(os.path.join(T, "sent", name), "wb") as f:
            f.write(head + data)
        if "test@localhost" in envelope.rcpt_tos:
            with open(os.path.join(T, "Maildir", "new", name), "wb") as f:
                f.write(data)
        return "250 OK"


def authenticator(server, session, envelope, mechanism, auth_data):
    ok = (isinstance(auth_data, LoginPassword) and
          auth_data.login == b"test@localhost" and auth_data.password == b"testpass")
    return AuthResult(success=ok)


ctx = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
ctx.load_cert_chain(os.path.join(T, "server.pem"), os.path.join(T, "server.key"))

starttls = Controller(Handler(), hostname="127.0.0.1", port=10587,
                      tls_context=ctx, require_starttls=True,
                      authenticator=authenticator, auth_required=True,
                      server_hostname="localhost")
implicit = Controller(Handler(), hostname="127.0.0.1", port=10465,
                      ssl_context=ctx, authenticator=authenticator,
                      auth_required=True, auth_require_tls=False,
                      server_hostname="localhost")
starttls.start()
implicit.start()
print("smtp test server on 10587 (STARTTLS) and 10465 (TLS)", flush=True)
try:
    while True:
        time.sleep(3600)
finally:
    starttls.stop()
    implicit.stop()
