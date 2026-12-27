#!/usr/bin/env bash
# Runs the test suite with code coverage, then prints the llvm-cov report of
# the sources (tests and dependencies left out) and the total line coverage.
# Works on macOS (Xcode toolchain) and on Linux (llvm-cov from the toolchain).
set -euo pipefail
cd "$(dirname "$0")/.."

swift test --enable-code-coverage >/dev/null

codecov_json="$(swift test --show-codecov-path)"
codecov_dir="$(dirname "$codecov_json")"
profdata="$codecov_dir/default.profdata"
products="$(dirname "$codecov_dir")"

bundle="$(find "$products" -maxdepth 1 -name '*.xctest' | head -n 1)"
if [ -z "$bundle" ]; then
    echo "error: no .xctest bundle in $products" >&2
    exit 1
fi
if [ -d "$bundle" ]; then
    # macOS: a bundle; the executable is named after it.
    binary="$bundle/Contents/MacOS/$(basename "$bundle" .xctest)"
else
    # Linux: the test product is a single executable.
    binary="$bundle"
fi

if command -v xcrun >/dev/null 2>&1; then
    llvm_cov=(xcrun llvm-cov)
else
    llvm_cov=(llvm-cov)
fi

report="$("${llvm_cov[@]}" report "$binary" \
    -instr-profile="$profdata" \
    -ignore-filename-regex='Tests|\.build')"

echo "$report"
echo
echo "$report" | awk '/^TOTAL/ { print "Total line coverage: " $10 }'
