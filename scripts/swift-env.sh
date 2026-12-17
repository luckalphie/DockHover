#!/bin/sh
# 使用当前选中的 Xcode，不修改全局工具链配置。
DOCKHOVER_SWIFT="$(xcrun --find swift)" || return 1
if [ -z "${SDKROOT:-}" ]; then
    SDKROOT="$(xcrun --sdk macosx --show-sdk-path)" || return 1
    export SDKROOT
fi
# 缓存留在项目里，兼容受限构建环境。
CLANG_MODULE_CACHE_PATH="${DOCKHOVER_ROOT}/.build/clang-module-cache"
SWIFTPM_MODULECACHE_OVERRIDE="${DOCKHOVER_ROOT}/.build/swift-module-cache"
export CLANG_MODULE_CACHE_PATH SWIFTPM_MODULECACHE_OVERRIDE
