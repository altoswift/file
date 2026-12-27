#!/usr/bin/env bash
# Regenerate the tracked Markdown files after changing the README, DocC or
# public API. With --check, validate coverage without writing either file.
set -euo pipefail
cd "$(dirname "$0")/.."

log=$(swift package dump-symbol-graph --minimum-access-level public 2>&1) || {
    echo "$log" >&2
    exit 1
}
dir=$(echo "$log" | sed -n 's/^Files written to //p' | tail -1)
if [ -z "$dir" ] || [ ! -f "$dir/AltoFile.symbols.json" ]; then
    echo "$log" >&2
    echo "Missing AltoFile symbol graph in SwiftPM output" >&2
    exit 1
fi

python3 script/llms.py "$dir/AltoFile.symbols.json" . "$@"
