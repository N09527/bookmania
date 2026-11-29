#!/bin/bash
# Makes the test server's TLS certificate (server.py): a test CA (ca.pem) and a certificate for 127.0.0.1 signed by
# it (server.pem, server-key.pem), as iOS accepts them (RSA 2048, SHA-256, subjectAltName, serverAuth, 30 days).
# The iOS workflow adds ca.pem to the test simulator's trusted roots (simctl keychain add-root-cert); nothing else
# trusts it.
#   certs.sh OUT
set -euo pipefail
out="$1"
mkdir -p "$out"
cd "$out"
openssl req -x509 -newkey rsa:2048 -sha256 -days 30 -nodes -keyout ca-key.pem -out ca.pem \
  -subj "/CN=Bookmania test CA" -addext "basicConstraints=critical,CA:TRUE" \
  -addext "keyUsage=critical,keyCertSign,cRLSign" 2> /dev/null
openssl req -newkey rsa:2048 -sha256 -nodes -keyout server-key.pem -out server.csr -subj "/CN=127.0.0.1" 2> /dev/null
printf 'subjectAltName=IP:127.0.0.1,DNS:localhost\nextendedKeyUsage=serverAuth\nkeyUsage=critical,digitalSignature,keyEncipherment\nbasicConstraints=CA:FALSE\n' > server.ext
openssl x509 -req -in server.csr -CA ca.pem -CAkey ca-key.pem -CAcreateserial -days 30 -sha256 \
  -extfile server.ext -out server.pem 2> /dev/null
rm -f server.csr server.ext ca.srl
openssl verify -CAfile ca.pem server.pem
