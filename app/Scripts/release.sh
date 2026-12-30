#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(cd .. && pwd -P)"

export BAX_IDENTITY="-"
export RUSTFLAGS="--remap-path-prefix=$HOME/.cargo=/cargo --remap-path-prefix=$ROOT=/bax"
Scripts/build-app.sh

APP="build/Bax.app"
python3 ../scripts/licenses.py "$APP/Contents/Resources/Licenses.txt"
strip -S "$APP/Contents/MacOS/Bax"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"

if grep -rqaF -e "$HOME/" -e "$ROOT/" "$APP"; then
    echo "The app contains paths from this Mac" >&2
    exit 1
fi

VERSION="$(plutil -extract CFBundleShortVersionString raw Support/Info.plist)"
DMG="build/Bax-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/Bax.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname "Bax" -srcfolder "$STAGE" -format ULFO "$DMG"

echo "Built app/$DMG"
shasum -a 256 "$DMG"
