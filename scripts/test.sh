#!/bin/bash
# Runs the unit tests.
source "$(dirname "$0")/env.sh"
[ -f vendor/tinyasr/target/release/libtinyasr.a ] || scripts/build-engine.sh
# Without the path, the first build after changing a test cannot find the testing macros.
swift test -Xswiftc -plugin-path -Xswiftc "$DEVELOPER_DIR/usr/lib/swift/host/plugins/testing" "$@"
