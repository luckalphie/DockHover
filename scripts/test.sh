#!/bin/sh
set -eu
DOCKHOVER_ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
. "$DOCKHOVER_ROOT/scripts/swift-env.sh"
cd "$DOCKHOVER_ROOT"
set -- $DOCKHOVER_PLUGIN_FLAGS "$@"
DOCKHOVER_TEST_PLUGIN="$(dirname -- "$DOCKHOVER_SWIFT")/../lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [ -f "$DOCKHOVER_TEST_PLUGIN" ]; then
    exec "$DOCKHOVER_SWIFT" test --disable-sandbox --disable-xctest -Xswiftc -load-plugin-library -Xswiftc "$DOCKHOVER_TEST_PLUGIN" "$@"
fi
exec "$DOCKHOVER_SWIFT" test --disable-sandbox --disable-xctest "$@"
