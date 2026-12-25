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
"$DOCKHOVER_SWIFT" build -c release --arch arm64 --disable-sandbox $DOCKHOVER_PLUGIN_FLAGS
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

# 独立启动器辅助 App：随 DockHover.app 打包，作为 regular 应用在 Dock 显示自己的图标。
DOCKHOVER_LAUNCHER_APP="$DOCKHOVER_APP/Contents/Library/Launcher/DockHover Launcher.app"
mkdir -p "$DOCKHOVER_LAUNCHER_APP/Contents/MacOS" "$DOCKHOVER_LAUNCHER_APP/Contents/Resources"
cp "$DOCKHOVER_BINARY_DIR/DockHoverLauncher" "$DOCKHOVER_LAUNCHER_APP/Contents/MacOS/DockHoverLauncher"
cp -R "$DOCKHOVER_ROOT/Sources/DockHoverLauncher/Resources/." "$DOCKHOVER_LAUNCHER_APP/Contents/Resources/"
cat > "$DOCKHOVER_LAUNCHER_APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>DockHoverLauncher</string>
    <key>CFBundleIdentifier</key>
    <string>com.luckalphie.dockhover.launcher</string>
    <key>CFBundleName</key>
    <string>DockHoverLauncher</string>
    <key>CFBundleDisplayName</key>
    <string>DockHover Launcher</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array><string>zh-Hans</string><string>en</string></array>
    <key>CFBundleIconFile</key>
    <string>DockHoverLauncher.icns</string>
    <key>CFBundleShortVersionString</key>
    <string>$DOCKHOVER_VERSION</string>
    <key>CFBundleVersion</key>
    <string>$DOCKHOVER_VERSION</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST
"$DOCKHOVER_LAUNCHER_APP/Contents/MacOS/DockHoverLauncher" --check-localizations
xcrun strip -S "$DOCKHOVER_LAUNCHER_APP/Contents/MacOS/DockHoverLauncher"
codesign --force --sign - --identifier com.luckalphie.dockhover.launcher "$DOCKHOVER_LAUNCHER_APP"

# 固定 designated requirement，避免每次升级因 ad hoc cdhash 变化而丢失系统授权。
codesign --force --sign - --identifier com.luckalphie.dockhover --requirements "=designated => ${DOCKHOVER_DESIGNATED_REQUIREMENT}" "$DOCKHOVER_APP"
codesign --verify --strict --deep "$DOCKHOVER_APP"
mkdir -p "$DOCKHOVER_ROOT/dist"
# 保留旧包便于恢复；不更改用户的 /Applications。
if [ -e "$DOCKHOVER_ROOT/dist/DockHover.app" ]; then
    mv "$DOCKHOVER_ROOT/dist/DockHover.app" "$DOCKHOVER_STAGING/DockHover.previous.app"
fi
mv "$DOCKHOVER_APP" "$DOCKHOVER_ROOT/dist/DockHover.app"
printf 'Created %s\n' "$DOCKHOVER_ROOT/dist/DockHover.app"

# 打包完成后重启正在运行的 DockHover，让新构建立即生效。
# 仅打包验证时可设 DOCKHOVER_SKIP_RESTART=1，保持已运行的实例不变。
if [ "${DOCKHOVER_SKIP_RESTART:-0}" = "1" ]; then
    printf 'Skipped restart (DOCKHOVER_SKIP_RESTART=1)\n'
    exit 0
fi
# 先发常规退出事件，让 AppDelegate 清理 Launcher 辅助进程；超时再兜底结束主程序。
if pgrep -x DockHover >/dev/null 2>&1; then
    osascript -e 'tell application id "com.luckalphie.dockhover" to quit' >/dev/null 2>&1 || true
    DOCKHOVER_WAIT=0
    while pgrep -x DockHover >/dev/null 2>&1 && [ "$DOCKHOVER_WAIT" -lt 40 ]; do
        sleep 0.25
        DOCKHOVER_WAIT=$((DOCKHOVER_WAIT + 1))
    done
    if pgrep -x DockHover >/dev/null 2>&1; then
        pkill -x DockHover 2>/dev/null || true
        sleep 0.3
    fi
fi
open "$DOCKHOVER_ROOT/dist/DockHover.app"
printf 'Restarted %s\n' "$DOCKHOVER_ROOT/dist/DockHover.app"
