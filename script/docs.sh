#!/usr/bin/env bash
# Generates the AltoFile DocC site for static hosting under /alto-file and
# prints how to preview it. Fails on any DocC warning.
set -euo pipefail
cd "$(dirname "$0")/.."

root=.build/docs
site="$root/alto-file"
rm -rf "$site"
mkdir -p "$root"

swift package --allow-writing-to-directory "$root" \
    generate-documentation --target AltoFile \
    --output-path "$site" \
    --transform-for-static-hosting \
    --hosting-base-path alto-file \
    --warnings-as-errors

echo
echo "Documentation site: $(pwd)/$site"
echo "Preview it with:"
echo "  python3 -m http.server --directory $(pwd)/$root 8000"
echo "then open http://localhost:8000/alto-file/documentation/altofile/"
