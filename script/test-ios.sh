#!/usr/bin/env bash
# Runs the test suite on an iOS Simulator. `swift test` covers macOS only;
# iOS differs in sandboxing, file providers and the temporary directory.
# Usage: script/test-ios.sh ["<simulator name>"]
set -euo pipefail
cd "$(dirname "$0")/.."

name="${1:-}"
if [ -z "$name" ]; then
    name=$(xcrun simctl list devices available | sed -n 's/^ *\(iPhone[^(]*\) (.*/\1/p' | head -1 | sed 's/ *$//')
fi
if [ -z "$name" ]; then
    echo "error: no available iPhone simulator" >&2
    exit 1
fi

xcodebuild test \
    -scheme AltoFile \
    -destination "platform=iOS Simulator,name=$name" \
    -derivedDataPath .build/xcode \
    -quiet
echo "iOS tests passed on $name"
