#!/bin/sh
set -eu

DOCKHOVER_ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
DOCKHOVER_APP="$DOCKHOVER_ROOT/dist/DockHover.app"
DOCKHOVER_GENERATOR="$DOCKHOVER_ROOT/.build/artifacts/sparkle/Sparkle/bin/generate_appcast"
[ -d "$DOCKHOVER_APP" ] && [ -x "$DOCKHOVER_GENERATOR" ] || { echo "Build DockHover before preparing an update." >&2; exit 1; }
DOCKHOVER_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DOCKHOVER_APP/Contents/Info.plist")
if ! printf '%s\n' "$DOCKHOVER_VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    echo "Invalid DockHover version: $DOCKHOVER_VERSION (expected MAJOR.MINOR.PATCH)" >&2
    exit 1
fi
DOCKHOVER_OUTPUT="$DOCKHOVER_ROOT/dist/update-$DOCKHOVER_VERSION"
[ ! -e "$DOCKHOVER_OUTPUT" ] || { echo "Update directory already exists: $DOCKHOVER_OUTPUT" >&2; exit 1; }
mkdir -p "$DOCKHOVER_OUTPUT"
ditto -c -k --sequesterRsrc --keepParent "$DOCKHOVER_APP" "$DOCKHOVER_OUTPUT/DockHover-$DOCKHOVER_VERSION.zip"
if [ -n "${DOCKHOVER_SPARKLE_KEY_FILE:-}" ]; then
    "$DOCKHOVER_GENERATOR" --ed-key-file "$DOCKHOVER_SPARKLE_KEY_FILE" --download-url-prefix "https://github.com/luckalphie/DockHover/releases/download/v$DOCKHOVER_VERSION/" "$DOCKHOVER_OUTPUT"
else
    "$DOCKHOVER_GENERATOR" --account cn.webhub.updates --download-url-prefix "https://github.com/luckalphie/DockHover/releases/download/v$DOCKHOVER_VERSION/" "$DOCKHOVER_OUTPUT"
fi
echo "Upload DockHover-$DOCKHOVER_VERSION.zip and appcast.xml from $DOCKHOVER_OUTPUT to release v$DOCKHOVER_VERSION."
