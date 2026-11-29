#!/bin/bash
# Builds Bookmania's test extension and its test repo (docs/extensions-and-sync/design.md, E-2 to E-4): a Tachiyomi
# extension that reads fixed test data from the local test server (server.py), packaged as a JVM jar with a text
# AndroidManifest.xml and signed with a key made for this build, and the repo's index (Mihon's store format, JSON).
#   build.sh HOST_JAR OUT
#     HOST_JAR  the extension host's jar (the runtime's package: host/oneechan-host.jar), to compile against
#     OUT       the folder to write: test.jar, index.json, signer.txt (the SHA-256 of the signing certificate)
# Needs a JDK (javac, jar, keytool, jarsigner). The repo's signing key is not the extension's, so the extension has
# to be trusted by hand, as a person would.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
host_jar="$1"
out="$2"
rm -rf "$out"
mkdir -p "$out/classes"
javac -nowarn --release 11 -cp "$host_jar" -d "$out/classes" \
  "$here/src/io/github/n09527/bookmania/testsource/BookmaniaTestSource.java"
cp "$here/AndroidManifest.xml" "$out/classes/"
(cd "$out/classes" && jar --create --file ../test.jar .)
keytool -genkeypair -keystore "$out/test.p12" -storetype PKCS12 -storepass bookmania-test -alias test \
  -keyalg RSA -keysize 2048 -validity 30 -dname "CN=Bookmania test extension" > /dev/null 2>&1
jarsigner -keystore "$out/test.p12" -storepass bookmania-test "$out/test.jar" test > /dev/null
keytool -exportcert -keystore "$out/test.p12" -storepass bookmania-test -alias test 2> /dev/null \
  | shasum -a 256 2> /dev/null | cut -d' ' -f1 > "$out/signer.txt" \
  || keytool -exportcert -keystore "$out/test.p12" -storepass bookmania-test -alias test | sha256sum | cut -d' ' -f1 > "$out/signer.txt"
base="https://127.0.0.1:8443"
cat > "$out/index.json" <<JSON
{
  "name": "Bookmania test repo",
  "badgeLabel": "Test",
  "signingKey": "0000000000000000000000000000000000000000000000000000000000000000",
  "contact": {"website": "$base/"},
  "extensionList": {"extensions": [{
    "name": "Bookmania Test",
    "packageName": "io.github.n09527.bookmania.testsource",
    "resources": {"apkUrl": "$base/test.apk", "iconUrl": "$base/icon.png", "jarUrl": "$base/test.jar"},
    "extensionLib": "1.4",
    "versionCode": 1,
    "versionName": "1.4.1",
    "contentWarning": "SAFE",
    "sources": [{"id": 1, "name": "Bookmania Test", "language": "en", "homeUrl": "$base/"}]
  }]}
}
JSON
rm -rf "$out/classes"
echo "test.jar $(wc -c < "$out/test.jar") bytes, signer $(cat "$out/signer.txt")"
