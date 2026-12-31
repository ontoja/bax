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
NAME="Bax $VERSION"
TOOLS="build/tools"

if [[ -e "/Volumes/$NAME" ]]; then
    echo "Eject the disk \"$NAME\" first" >&2
    exit 1
fi

if [[ ! -x "$TOOLS/bin/dmgbuild" ]]; then
    python3 -m venv "$TOOLS"
    "$TOOLS/bin/pip" install --quiet --disable-pip-version-check dmgbuild==1.6.5
fi

rm -f "$DMG"
"$TOOLS/bin/dmgbuild" -s Scripts/installer.py -D app="$PWD/$APP" -D background="$PWD/Support/Installer/background.png" "$NAME" "$DMG"

echo "Built app/$DMG"
shasum -a 256 "$DMG"
