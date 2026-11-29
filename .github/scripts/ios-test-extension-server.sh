#!/bin/bash
# Builds Bookmania's test extension against the runtime's host jar and starts its local HTTPS test server
# (ios/Tools/test-extension), for the UI tests of the extension screens (ExtensionsUITests). Writes BM_UI_ROOT_CERT
# (the test CA, which ios-ui-test.sh adds to the simulator's trusted roots) and BM_UI_SERVER_LOG to $GITHUB_ENV.
# Skipped when the runtime's package is not in the cache. Needs a JDK.
set -euo pipefail
P=ios/Vendor/oneechan-runtime/build/embedded
if [ ! -f "$P/host/oneechan-host.jar" ]; then
  echo "::warning title=Test extension::skipped: the runtime's package is not in the cache"
  exit 0
fi
out="$PWD/build/testext"
ios/Tools/test-extension/build.sh "$P/host/oneechan-host.jar" "$out/repo"
ios/Tools/test-extension/certs.sh "$out/tls"
nohup python3 -I ios/Tools/test-extension/server.py "$out/repo" "$out/tls/server.pem" "$out/tls/server-key.pem" 8443 \
  > "$out/server.log" 2>&1 &
for _ in $(seq 1 30); do
  if curl -sf --cacert "$out/tls/ca.pem" https://127.0.0.1:8443/index.json > /dev/null; then
    echo "BM_UI_ROOT_CERT=$out/tls/ca.pem" >> "$GITHUB_ENV"
    echo "BM_UI_SERVER_LOG=$out/server.log" >> "$GITHUB_ENV"
    echo "::notice title=Test extension::$(cat "$out/repo/signer.txt" | cut -c1-16)… signer; server on https://127.0.0.1:8443"
    exit 0
  fi
  sleep 1
done
echo "::error title=Test extension::the test server did not start%0A$(tail -20 "$out/server.log" | awk 'BEGIN{ORS="%0A"}{print}')"
exit 1
