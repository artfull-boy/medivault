#!/bin/sh
# One-shot: creates a private lab CA + TLS certificates in the "certs" volume (skipped if present).
#   /certs/ca.crt                     public CA cert: clients (pgAdmin, browser) verify servers with it
#   /certs/pg/server.crt|key          Postgres (main + test server), owner postgres (999), key 0600
#   /certs/server.cert|key            pgAdmin HTTPS, owner pgadmin (5050), key 0600
# The CA private key never touches the volume and is deleted at the end, so no further
# certificate can ever be signed by this CA. Regenerate: docker volume rm medivault_certs
set -eu
D=/certs
[ -s "$D/ca.crt" ] && { echo "[certs] already present, skipping"; exit 0; }
T=$(mktemp -d)
key() { openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$1" 2>/dev/null; }

key "$T/ca.key"
openssl req -x509 -new -key "$T/ca.key" -sha256 -days 3650 -subj "/CN=MediVault Lab CA" -out "$T/ca.crt"

issue() { # out_dir cert_name key_name owner_uid common_name subject_alt_names
  mkdir -p "$1"
  key "$1/$3"
  openssl req -new -key "$1/$3" -subj "/CN=$5" -out "$T/req.csr"
  printf 'subjectAltName=%s\nextendedKeyUsage=serverAuth\nkeyUsage=critical,digitalSignature\nbasicConstraints=critical,CA:FALSE\n' "$6" > "$T/ext"
  openssl x509 -req -in "$T/req.csr" -CA "$T/ca.crt" -CAkey "$T/ca.key" -set_serial "0x$(openssl rand -hex 16)" \
    -sha256 -days 825 -extfile "$T/ext" -out "$1/$2"
  chown "$4:$4" "$1/$2" "$1/$3"; chmod 644 "$1/$2"; chmod 600 "$1/$3"
}
issue "$D/pg" server.crt server.key 999 medivault-db \
  "DNS:medivault-db,DNS:medivault_postgres,DNS:medivault-test,DNS:medivault_test,DNS:localhost"
issue "$D" server.cert server.key 5050 localhost "DNS:localhost,IP:127.0.0.1"

chmod 755 "$D" "$D/pg"
mv "$T/ca.crt" "$D/ca.crt" && chmod 644 "$D/ca.crt"   # written last: its presence means "all done"
rm -rf "$T"
echo "[certs] CA + Postgres + pgAdmin certificates created; CA private key destroyed"
