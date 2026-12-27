#!/usr/bin/env bash
# Check the same public declarations used to generate the Markdown reference.
set -euo pipefail
exec "$(dirname "$0")/llms.sh" --check
