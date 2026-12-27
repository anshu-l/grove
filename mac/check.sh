#!/bin/bash
# Runs every check. No XCTest needed.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"; cd "$ROOT"
. support/flags.sh
swift build "${FLAGS[@]}" --product GroveCheck 2>&1 | grep -E "error|warning: unused|Compiling|complete" | tail -20
"$ROOT/.build/debug/GroveCheck" "$ROOT/../core/fixtures"
