import dkim, sys, os
T="/var/tmp/mailtest"; out=T+"/dkimvar"; os.makedirs(out, exist_ok=True)
key=open(T+"/dkim.key","rb").read()
base=b"From: A <a@example.test>\r\nTo: b@localhost\r\nSubject:  Folded\r\n   subject  line \r\nDate: Sat, 19 Dec 2026 10:00:00 +0900\r\n\r\nHello  world \r\n\r\nsecond\tline\r\n\r\n\r\n"
for c in [(b"simple",b"simple"),(b"relaxed",b"simple"),(b"simple",b"relaxed"),(b"relaxed",b"relaxed")]:
    sig=dkim.sign(base,b"sel1",b"example.test",key,canonicalize=c,include_headers=[b"from",b"to",b"subject",b"date",b"cc"])
    name="%s-%s"%(c[0].decode(),c[1].decode())
    open(out+"/"+name,"wb").write(sig+base)
    # LF-only copy (as in a Maildir file)
    open(out+"/"+name+"-lf","wb").write((sig+base).replace(b"\r\n",b"\n"))
    keys=dict(l.split(" ",1) for l in open(T+"/dkim-keys.txt").read().splitlines())
    print(name, dkim.verify(sig+base, dnsfunc=lambda n,timeout=5: keys.get(n.decode().rstrip("."),"").encode()))
# a header added after signing (a second Subject: from the bottom up rule)
sig=dkim.sign(base,b"sel1",b"example.test",key,canonicalize=(b"relaxed",b"relaxed"),include_headers=[b"from",b"subject"])
open(out+"/added-subject","wb").write(sig+base.replace(b"Date:",b"Subject: changed\r\nDate:"))
try:
    import nacl.signing
    sk=nacl.signing.SigningKey.generate()
    import base64
    edkey=base64.b64encode(bytes(sk))
    sig=dkim.sign(base,b"ed1",b"example.test",edkey,signature_algorithm=b"ed25519-sha256",canonicalize=(b"relaxed",b"relaxed"))
    open(out+"/ed25519","wb").write(sig+base)
    with open(T+"/dkim-keys.txt","a") as f:
        f.write("ed1._domainkey.example.test v=DKIM1; k=ed25519; p=%s\n"%base64.b64encode(bytes(sk.verify_key)).decode())
except Exception as e:
    print("no ed25519:", e)
