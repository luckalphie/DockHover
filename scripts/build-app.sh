#!/bin/sh
set -eu
DOCKHOVER_ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
if [ -z "${DOCKHOVER_VERSION:-}" ]; then
    DOCKHOVER_VERSION="$(plutil -extract CFBundleShortVersionString raw "$DOCKHOVER_ROOT/Resources/Info.plist")"
fi
DOCKHOVER_DESIGNATED_REQUIREMENT='identifier "com.luckalphie.dockhover"'
if ! printf '%s\n' "$DOCKHOVER_VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    echo "Invalid DockHover version: $DOCKHOVER_VERSION (expected MAJOR.MINOR.PATCH)" >&2
    exit 1
fi
. "$DOCKHOVER_ROOT/scripts/swift-env.sh"
cd "$DOCKHOVER_ROOT"
"$DOCKHOVER_SWIFT" build -c release --arch arm64 --disable-sandbox
DOCKHOVER_BINARY_DIR="$("$DOCKHOVER_SWIFT" build -c release --arch arm64 --show-bin-path)"
DOCKHOVER_STAGING="$(mktemp -d "$DOCKHOVER_ROOT/.build/package.XXXXXX")"
DOCKHOVER_APP="$DOCKHOVER_STAGING/DockHover.app"
mkdir -p "$DOCKHOVER_APP/Contents/MacOS" "$DOCKHOVER_APP/Contents/Resources" "$DOCKHOVER_APP/Contents/Frameworks"
cp "$DOCKHOVER_BINARY_DIR/DockHover" "$DOCKHOVER_APP/Contents/MacOS/DockHover"
DOCKHOVER_BUNDLE="$DOCKHOVER_APP/Contents/Resources/DockHover_DockHover.bundle"
cp -R "$DOCKHOVER_BINARY_DIR/DockHover_DockHover.bundle" "$DOCKHOVER_BUNDLE"
"$DOCKHOVER_SWIFT" "$DOCKHOVER_ROOT/scripts/validate-localizations.swift" "$DOCKHOVER_BUNDLE"
cp -R "$DOCKHOVER_BINARY_DIR/Sparkle.framework" "$DOCKHOVER_APP/Contents/Frameworks/Sparkle.framework"
xcrun install_name_tool -add_rpath '@executable_path/../Frameworks' "$DOCKHOVER_APP/Contents/MacOS/DockHover"
cp "$DOCKHOVER_ROOT/Resources/Info.plist" "$DOCKHOVER_APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$DOCKHOVER_VERSION" "$DOCKHOVER_APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$DOCKHOVER_VERSION" "$DOCKHOVER_APP/Contents/Info.plist"
"$DOCKHOVER_APP/Contents/MacOS/DockHover" --export-icon "$DOCKHOVER_STAGING/DockHover.iconset"
iconutil -c icns "$DOCKHOVER_STAGING/DockHover.iconset" -o "$DOCKHOVER_APP/Contents/Resources/DockHover.icns"
xcrun strip -S "$DOCKHOVER_APP/Contents/MacOS/DockHover"
# 固定 designated requirement，避免每次升级因 ad hoc cdhash 变化而丢失系统授权。
codesign --force --sign - --identifier com.luckalphie.dockhover --requirements "=designated => ${DOCKHOVER_DESIGNATED_REQUIREMENT}" "$DOCKHOVER_APP"
codesign --verify --strict --deep "$DOCKHOVER_APP"
mkdir -p "$DOCKHOVER_ROOT/dist"
# 保留旧包便于恢复；不删除运行中的应用，也不更改用户的 /Applications。
if [ -e "$DOCKHOVER_ROOT/dist/DockHover.app" ]; then
    mv "$DOCKHOVER_ROOT/dist/DockHover.app" "$DOCKHOVER_STAGING/DockHover.previous.app"
fi
mv "$DOCKHOVER_APP" "$DOCKHOVER_ROOT/dist/DockHover.app"
printf 'Created %s\n' "$DOCKHOVER_ROOT/dist/DockHover.app"
