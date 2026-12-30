#!/bin/bash
set -uo pipefail
cd "$(dirname "$0")/.."

LOGS="$(mktemp -d)"
trap 'rm -f "$LOGS"/*.log; rmdir "$LOGS"' EXIT

cargo fmt --check || exit 1
cargo build || exit 1

cargo test > "$LOGS/engine.log" 2>&1 &
ENGINE=$!
swift test --package-path app > "$LOGS/app.log" 2>&1 &
APP=$!

FAILED=0
wait "$ENGINE" || { cat "$LOGS/engine.log"; FAILED=1; }
wait "$APP" || { cat "$LOGS/app.log"; FAILED=1; }
grep -h "^test result" "$LOGS/engine.log"
grep -h "Test run with" "$LOGS/app.log" | tail -1
exit "$FAILED"
