#!/bin/zsh
# Wraps a notarized Quickly.app in a disk image with a drag-to-Applications
# background, signs the image, has Apple notarize it and staples it.
# Usage: scripts/dmg.sh path/to/Quickly.app  (prints the dmg path last)
#
# scripts/dmg/build.py makes the image with `diskutil image` and lays out
# the Finder window by writing its .DS_Store directly, without scripting
# Finder. The two Python packages that writes with (ds_store, mac_alias)
# live in a venv under vendor/ (gitignored) that this script creates.
set -euo pipefail
cd "$(dirname "$0")/.."
APP=${1:?path to Quickly.app}
[[ -d "$APP" ]] || { echo "No app at $APP" >&2; exit 1; }

VENV=vendor/dmg-python
if ! "$VENV/bin/python" -c "import ds_store, mac_alias" 2>/dev/null; then
    echo "Installing ds_store and mac_alias into $VENV" >&2
    python3 -m venv "$VENV"
    "$VENV/bin/pip" -q --disable-pip-version-check install ds_store mac_alias
fi

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$APP/Contents/Info.plist")
OUT="$(dirname "$APP")/../Quickly-$VERSION-$BUILD.dmg"
OUT=$(python3 -c "import os,sys; print(os.path.normpath(sys.argv[1]))" "$OUT")
rm -f "$OUT"

python3 scripts/dmg/background.py scripts/dmg/background.png
"$VENV/bin/python" -I scripts/dmg/build.py "$APP" "Quickly $VERSION" "$OUT" >&2

# SIGN=1 (set by notarize.sh) signs and notarizes the image; a local
# `make dmg` of an unsigned build skips that.
if [[ "${SIGN:-0}" == 1 && -f fastlane/.env ]]; then
    set -a; source fastlane/.env; set +a
    KEY="${ASC_KEY_PATH/#\~/$HOME}"
    [[ "$KEY" = /* ]] || KEY="$PWD/fastlane/$KEY"
    IDENTITY=$(security find-identity -v -p codesigning | grep -m1 "Developer ID Application" | sed -E 's/.*"(.*)"/\1/')
    [[ -n "$IDENTITY" ]] || { echo "No Developer ID Application identity in the keychain." >&2; exit 1; }
    codesign --sign "$IDENTITY" --timestamp "$OUT"
    echo "Notarizing the disk image" >&2
    RESULT=$(xcrun notarytool submit "$OUT" --key "$KEY" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" --wait)
    grep -q "status: Accepted" <<< "$RESULT" || { echo "$RESULT" >&2; exit 1; }
    xcrun stapler staple -q "$OUT"
else
    echo "Disk image left unsigned (fine for a local look)." >&2
fi
echo "$OUT"
