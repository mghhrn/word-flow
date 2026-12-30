#!/bin/bash
# Runs the unit tests.
source "$(dirname "$0")/env.sh"
[ -f vendor/tinyasr/target/release/libtinyasr.a ] || scripts/build-engine.sh
swift test "$@"
