#!/bin/bash
# The cache key of the embedded JVM's package, which .github/workflows/ios-jvm.yml builds and saves and the app's
# workflows restore: the runtime's commit (the submodule's), the Xcode version and a build number (BUILD_VERSION:
# raise it to build the package again with the same runtime and Xcode).
set -euo pipefail
BUILD_VERSION=1
runtime=$(git ls-tree HEAD ios/Vendor/oneechan-runtime | awk '{print $3}')
# awk reads all of xcodebuild's output: with head, xcodebuild can be killed writing its second line (SIGPIPE).
xcode=$(xcodebuild -version | awk 'NR == 1 { gsub(/ /, ""); print }')
[ -n "$runtime" ] && [ -n "$xcode" ] || { echo "no runtime commit or Xcode version" >&2; exit 1; }
echo "ios-jvm-${BUILD_VERSION}-${runtime}-${xcode}"
