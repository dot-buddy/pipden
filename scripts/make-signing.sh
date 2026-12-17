#!/bin/bash
# Creates, once, a signing certificate for this Mac only. Ad-hoc signatures change with every build, so macOS asks for Full Disk Access and notifications again.
# Leaves the login keychain and trust settings alone: it lives in its own keychain and scripts/sign.sh signs with it.
# With SIGNING_P12 (base64) and SIGNING_P12_PASSWORD it takes that certificate instead of creating one. That is how releases get the same signature every time.
set -euo pipefail
DIR="$HOME/.local/share/pipden-sign"
[ -e "$DIR/pipden.keychain-db" ] && { echo "already exists: $DIR"; exit 0; }
umask 077
mkdir -p "$DIR"
PW=$(/usr/bin/openssl rand -hex 24)
printf %s "$PW" > "$DIR/password"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
if [ -n "${SIGNING_P12:-}" ]; then
  printf %s "$SIGNING_P12" | /usr/bin/base64 -D >"$T/i.p12"
  P12PW="$SIGNING_P12_PASSWORD"
else
P12PW="$PW"
cat > "$T/c.cnf" <<'E'
[req]
distinguished_name=dn
x509_extensions=v3
prompt=no
[dn]
CN=pipden local signing
[v3]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
E
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$T/c.cnf" -keyout "$T/k.pem" -out "$T/c.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$T/k.pem" -in "$T/c.pem" -out "$T/i.p12" -passout "pass:$PW"
fi
K="$DIR/pipden.keychain-db"
security create-keychain -p "$PW" "$K"
security set-keychain-settings "$K"
security import "$T/i.p12" -k "$K" -P "$P12PW" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PW" "$K" >/dev/null
echo "created: $K"
