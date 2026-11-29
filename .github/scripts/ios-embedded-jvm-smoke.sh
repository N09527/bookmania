#!/bin/bash
# Tests the app's JVM shim (ios/Bookmania/Extensions/Runtime/bm_jvm.c) with the embedded runtime in the iOS
# simulator, without the app (ios/Tools/jvm-smoke/bm_jvm_smoke.c): the VM starts with the extension host, which
# answers host.hello. The outcome is written as an annotation. Skipped when the runtime's package is not in the cache.
set -euo pipefail
P=ios/Vendor/oneechan-runtime/build/embedded
if [ ! -f "$P/bookmania-jvm.xcconfig" ]; then
  echo "::warning title=Extension host smoke::skipped: the runtime's package is not in the cache"
  exit 0
fi
flags=$(sed -n 's/^JVM_LDFLAGS\[sdk=iphonesimulator\*\] = //p' "$P/jvm.xcconfig" | sed "s#\$(SRCROOT)#$PWD/ios#g")
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
mkdir -p build/smoke
# shellcheck disable=SC2086 # the link flags are a word list
xcrun --sdk iphonesimulator clang -target arm64-apple-ios26.0-simulator -isysroot "$sdk" -O1 -DBM_HAS_JVM=1 \
  -I ios/Bookmania/Extensions/Runtime ios/Tools/jvm-smoke/bm_jvm_smoke.c ios/Bookmania/Extensions/Runtime/bm_jvm.c \
  $flags -o build/smoke/bm_jvm_smoke > build/smoke/link.txt 2>&1 || true
if [ ! -x build/smoke/bm_jvm_smoke ]; then
  echo "::error title=Extension host smoke::the test did not link%0A$(tail -40 build/smoke/link.txt | cut -c1-300 | awk 'BEGIN{ORS="%0A"}{print}')"
  exit 1
fi
runtime=$(xcrun simctl list runtimes -j | python3 -I -c 'import json, sys
r = [x for x in json.load(sys.stdin)["runtimes"] if x["platform"] == "iOS" and x["isAvailable"]]
r.sort(key=lambda x: [int(n) for n in x["version"].split(".")])
print(r[-1]["identifier"])')
udid=$(xcrun simctl create bm-smoke "iPhone 17" "$runtime" 2>/dev/null || xcrun simctl create bm-smoke "iPhone 16" "$runtime")
xcrun simctl bootstatus "$udid" -b > /dev/null
log=build/smoke/log.txt
set +e
xcrun simctl spawn "$udid" "$PWD/build/smoke/bm_jvm_smoke" "$PWD/$P/jre" "$PWD/$P/host/oneechan-host.jar" \
  "$PWD/$P/jre/lib/oneechan-jvm.options" "$PWD/build/smoke/work" > "$log" 2>&1
status=$?
set -e
if [ "$status" -eq 0 ] && grep -q "BM_JVM SMOKE OK" "$log"; then
  summary=$(grep -E "^(included|host ready|hello answered|reply:)" "$log" | cut -c1-700 | awk 'BEGIN{ORS="%0A"}{print}')
  echo "::notice title=Extension host smoke::${summary}"
else
  echo "::error title=Extension host smoke (exit ${status})::$(grep -v '^option:' "$log" | tail -60 | cut -c1-300 | awk 'BEGIN{ORS="%0A"}{print}')"
  exit 1
fi
