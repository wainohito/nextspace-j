#!/usr/bin/python3
# Sample mails for testing the Mail app: writes them into the test Maildir
# (/var/tmp/mailtest/Maildir/new) and the DKIM test key into
# /var/tmp/mailtest/dkim-keys.txt ("selector._domainkey.domain TXT-value").
import base64, email.utils, os, sys, time
import dkim
from email.mime.text import MIMEText
from email.mime.multipart import MIMEMultipart
from email.mime.application import MIMEApplication
from email.header import Header
import subprocess

T = "/var/tmp/mailtest"
NEW = os.path.join(T, "Maildir", "new")
TO = "test@localhost"
n = 0


def deliver(msg_bytes):
    global n
    n += 1
    name = "%d.M%dP%d.sample" % (int(time.time()), n, os.getpid())
    with open(os.path.join(NEW, name), "wb") as f:
        f.write(msg_bytes)


def date(days_ago):
    return email.utils.formatdate(time.time() - days_ago * 86400, localtime=True)


def headers(m, frm, subject, days_ago, auth=None):
    m["From"] = frm
    m["To"] = TO
    m["Subject"] = subject
    m["Date"] = date(days_ago)
    m["Message-ID"] = email.utils.make_msgid(domain="sample.test")
    if auth:
        # as the receiving server writes it (top of the message), with the
        # Received: line of that server (Mail uses the results only then)
        m["Authentication-Results"] = auth
        m["Received"] = "from sender.invalid by %s with ESMTP; %s" % (auth.split(";")[0].strip(), date(days_ago))


# DKIM key (kept between runs)
keyfile = os.path.join(T, "dkim.key")
if not os.path.exists(keyfile):
    subprocess.run(["openssl", "genrsa", "-traditional", "-out", keyfile, "2048"],
                   check=True, capture_output=True)
with open(keyfile, "rb") as f:
    keypem = f.read()
pub = subprocess.run(["openssl", "rsa", "-in", keyfile, "-pubout", "-outform", "DER"],
                     check=True, capture_output=True).stdout
with open(os.path.join(T, "dkim-keys.txt"), "w") as f:
    f.write("sel1._domainkey.example.test v=DKIM1; k=rsa; p=%s\n" % base64.b64encode(pub).decode())


def signed(m, domain="example.test"):
    raw = m.as_bytes().replace(b"\n", b"\r\n").replace(b"\r\r\n", b"\r\n")
    sig = dkim.sign(raw, b"sel1", domain.encode(), keypem,
                    canonicalize=(b"relaxed", b"relaxed"),
                    include_headers=[b"from", b"to", b"subject", b"date", b"message-id"])
    return sig + raw


# 1. Japanese, ISO-2022-JP (the usual old Japanese mail)
m = MIMEText("山田です。\n\n来週の打ち合わせは火曜日の 14 時からでお願いします。\n会議室は 3 階です。\n\nよろしくお願いします。\n", "plain", "iso-2022-jp")
headers(m, "%s <taro@example.jp>" % Header("山田 太郎", "iso-2022-jp").encode(),
        Header("打ち合わせの日程", "iso-2022-jp").encode(), 6,
        "localhost; dkim=none; spf=pass smtp.mailfrom=example.jp")
deliver(m.as_bytes())

# 2. DKIM signed, verifies
m = MIMEText("今月のお知らせです。\n\n・年末年始の営業日\n・新しいサービスのご案内\n\n詳しくは https://www.example.test/news をご覧ください。\n", "plain", "utf-8")
headers(m, "%s <news@example.test>" % Header("Example お知らせ", "utf-8").encode(),
        "12月のお知らせ", 5)
deliver(signed(m))

# 3. DKIM signed, then changed on the way (the signature fails)
m = MIMEText("お支払い先の口座が変わりました。\n\n新しい口座: 〇〇銀行 本店 普通 1234567\n", "plain", "utf-8")
headers(m, "%s <billing@example.test>" % Header("経理部", "utf-8").encode(),
        "【重要】振込先変更のお知らせ", 4)
raw = signed(m)
raw = raw.replace(base64.b64encode("1234567".encode())[:4], b"XXXX") if False else raw
# change the body after signing
body_at = raw.index(b"\r\n\r\n") + 4
raw = raw[:body_at] + base64.encodebytes("お支払い先の口座が変わりました。\n\n新しい口座: △△銀行 海外支店 7654321\n".encode()).replace(b"\n", b"\r\n")
deliver(raw)

# 4. HTML newsletter (remote image, style, script, table, links)
m = MIMEMultipart("alternative")
headers(m, "Shop News <news@shop.example>", "Winter sale: up to 50% off", 3,
        "localhost; dkim=pass header.d=shop.example; spf=pass smtp.mailfrom=shop.example; dmarc=pass header.from=shop.example")
m.attach(MIMEText("Winter sale\n\nUp to 50% off until December 31.\nhttps://shop.example/sale\n", "plain", "utf-8"))
m.attach(MIMEText("""<html><head><style>body{font-family:sans-serif} .x{color:red}</style>
<script>alert('x')</script></head><body>
<img src="https://tracker.shop.example/open.gif?u=12345" width="1" height="1">
<h1>Winter sale</h1>
<p>Up to <b>50% off</b> until December 31.</p>
<table><tr><td>Coats</td><td>&yen;9,800</td></tr><tr><td>Boots</td><td>&yen;7,500</td></tr></table>
<ul><li>Free shipping</li><li>30 day returns</li></ul>
<p><a href="https://shop.example/sale?utm=mail">Shop now</a> &middot;
<a href="https://shop.example/unsubscribe">Unsubscribe</a></p>
<img src="https://cdn.shop.example/banner.jpg" alt="Sale banner">
</body></html>""", "html", "utf-8"))
deliver(m.as_bytes())

# 5. Phishing (lookalike sender, link to an IP address, urgent words, failed checks)
m = MIMEMultipart("alternative")
headers(m, '"Amazon.co.jp <account-update@amazon.co.jp>" <support@amaz0n-secure.xyz>',
        "【緊急】お客様のアカウントは停止されました", 2,
        "mx.example.net; dkim=fail header.d=amaz0n-secure.xyz; spf=softfail smtp.mailfrom=amaz0n-secure.xyz; dmarc=fail header.from=amaz0n-secure.xyz")
m["Reply-To"] = "verify-team@mail-check.example"
m.attach(MIMEText("""<html><body><p>Amazon.co.jp をご利用いただきありがとうございます。</p>
<p>お客様のアカウントで不審なログインが検出されたため、<b>アカウントを一時停止しました</b>。
24時間以内に以下のリンクからご本人確認を行わない場合、アカウントは永久に削除されます。</p>
<p><a href="http://198.51.100.7/amazon/login.php">https://www.amazon.co.jp/ap/signin</a></p>
<p>クレジットカード情報とパスワードの再入力が必要です。</p>
<p><a href="https://bit.ly/3xYzAbC">お問い合わせ</a></p></body></html>""", "html", "utf-8"))
deliver(m.as_bytes())

# 6. Lookalike domain in punycode (Cyrillic "а" in "аpple")
m = MIMEText("Your Apple ID was used to sign in on a new device.\n\nIf this wasn't you, verify your account now:\nhttps://xn--pple-43d.com/verify\n\nApple Support\n", "plain", "utf-8")
headers(m, "Apple Support <no-reply@xn--pple-43d.com>", "Your Apple ID has been locked", 1)
deliver(m.as_bytes())

# 7. Attachments (a PDF, and a program pretending to be a PDF)
m = MIMEMultipart("mixed")
headers(m, "%s <keiri@example.co.jp>" % Header("佐藤 花子", "utf-8").encode(),
        Header("請求書の送付", "utf-8").encode(), 1)
m.attach(MIMEText("佐藤です。\n12 月分の請求書をお送りします。ご確認ください。\n", "plain", "utf-8"))
pdf = MIMEApplication(b"%PDF-1.4\n% sample\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n", "pdf")
pdf.add_header("Content-Disposition", "attachment", filename=("utf-8", "", "請求書_12月.pdf"))
m.attach(pdf)
exe = MIMEApplication(b"MZ\x90\x00sample", "octet-stream")
exe.add_header("Content-Disposition", "attachment", filename=("utf-8", "", "明細.pdf.exe"))
m.attach(exe)
deliver(m.as_bytes())

# 8. Plain English mail to reply to
m = MIMEText("Hi,\n\nAre we still on for lunch on Friday?\nThe new place near the station opens at 11:30.\n\nKen\n", "plain", "utf-8")
headers(m, "Ken Ito <ken@friends.example>", "Lunch on Friday?", 0)
m["Cc"] = "Mika <mika@friends.example>"
deliver(m.as_bytes())

print("delivered", n)
