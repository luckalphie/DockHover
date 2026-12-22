#!/bin/sh
# 使用当前选中的 Xcode，不修改全局工具链配置。
# 若当前选中的 Xcode 尚未同意许可导致 xcrun 失败，回退到 CommandLineTools。
if ! DOCKHOVER_SWIFT="$(xcrun --find swift 2>/dev/null)"; then
    if [ -x /Library/Developer/CommandLineTools/usr/bin/swift ]; then
        export DEVELOPER_DIR=/Library/Developer/CommandLineTools
        DOCKHOVER_SWIFT="$(xcrun --find swift)" || return 1
    else
        return 1
    fi
fi
if [ -z "${SDKROOT:-}" ]; then
    SDKROOT="$(xcrun --sdk macosx --show-sdk-path)" || return 1
    export SDKROOT
fi
# 缓存留在项目里，兼容受限构建环境。
CLANG_MODULE_CACHE_PATH="${DOCKHOVER_ROOT}/.build/clang-module-cache"
SWIFTPM_MODULECACHE_OVERRIDE="${DOCKHOVER_ROOT}/.build/swift-module-cache"
export CLANG_MODULE_CACHE_PATH SWIFTPM_MODULECACHE_OVERRIDE

# CommandLineTools 不附带 SwiftUI 宏插件；若本机装有 Xcode，补齐其平台插件路径。
DOCKHOVER_PLUGIN_FLAGS=""
case "$SDKROOT" in
    /Library/Developer/CommandLineTools/*)
        DOCKHOVER_XCODE_MACRO_PLUGINS="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins"
        if [ -f "$DOCKHOVER_XCODE_MACRO_PLUGINS/libSwiftUIMacros.dylib" ]; then
            DOCKHOVER_PLUGIN_FLAGS="-Xswiftc -plugin-path -Xswiftc $DOCKHOVER_XCODE_MACRO_PLUGINS"
        fi
        ;;
esac
