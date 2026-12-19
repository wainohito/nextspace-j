#!/bin/sh
# Test mail server for the Mail app: dovecot IMAPS on 127.0.0.1:10993 and
# an SMTP server (aiosmtpd) on 10587 (STARTTLS) / 10465 (TLS), as you (no root).
# Needs dovecot-imapd (its system service may stay off), python3-aiosmtpd,
# python3-dkim. Stop: kill the dovecot master and smtpd.py.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
ME=$(id -un)
GROUP=$(id -gn)
T=/var/tmp/mailtest
mkdir -p $T/run $T/state $T/home $T/Maildir/cur $T/Maildir/new $T/Maildir/tmp
cd $T
if [ ! -f ca.pem ]; then
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=NSJ Mail Test CA" \
    -keyout ca.key -out ca.pem 2>/dev/null
  openssl req -newkey rsa:2048 -nodes -subj "/CN=localhost" -keyout server.key -out server.csr 2>/dev/null
  printf "subjectAltName=DNS:localhost\n" > san.ext
  openssl x509 -req -in server.csr -CA ca.pem -CAkey ca.key -CAcreateserial -days 3650 \
    -extfile san.ext -out server.pem 2>/dev/null
fi
echo 'test@localhost:{PLAIN}testpass::::::' > passwd
cat > dovecot.conf <<CONF
dovecot_config_version = 2.4.0
dovecot_storage_version = 2.4.0
base_dir = $T/run
state_dir = $T/state
log_path = $T/dovecot.log
protocols = imap
listen = 127.0.0.1
default_internal_user = $ME
default_internal_group = $GROUP
default_login_user = $ME
mail_driver = maildir
mail_path = $T/Maildir
mail_home = $T/home
ssl = required
ssl_server_cert_file = $T/server.pem
ssl_server_key_file = $T/server.key
auth_mechanisms = plain login
service imap-login {
  inet_listener imap {
    port = 0
  }
  inet_listener imaps {
    port = 10993
    ssl = yes
  }
}
service anvil {
  chroot =
}
service imap-login {
  chroot =
}
passdb passwd-file {
  passwd_file_path = $T/passwd
}
userdb static {
  fields {
    uid = $ME
    gid = $GROUP
    home = $T/home
  }
}
CONF
/usr/sbin/dovecot -c $T/dovecot.conf
nohup python3 "$HERE/smtpd.py" > $T/smtpd.log 2>&1 < /dev/null &
python3 "$HERE/mksamples.py"
echo "IMAPS 127.0.0.1:10993, SMTP 10587 (STARTTLS) / 10465 (TLS): test@localhost / testpass"
echo "Trust the test CA with: export SSL_CERT_FILE=$T/ca.pem"
