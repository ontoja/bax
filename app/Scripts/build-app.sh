#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

(cd .. && cargo build --release) &
ENGINE=$!
swift build -c release
wait "$ENGINE"

APP="build/Bax.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Bax" "$APP/Contents/MacOS/Bax"
cp "$(cd .. && cargo metadata --no-deps --format-version 1 | python3 -c 'import json,sys; print(json.load(sys.stdin)["target_directory"])')/release/bax" "$APP/Contents/Helpers/bax"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

IDENTITY="${BAX_IDENTITY:-$(security find-identity -v -p codesigning | awk 'NR==1 && /[0-9A-F]{40}/ {print $2}')}"
codesign --force --sign "${IDENTITY:--}" "$APP/Contents/Helpers/bax"
codesign --force --sign "${IDENTITY:--}" "$APP"

echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
    rm -rf "/Applications/Bax.app"
    cp -R "$APP" "/Applications/Bax.app"
    echo "Installed /Applications/Bax.app"
fi
