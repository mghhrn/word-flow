#!/bin/bash
# Records the test clips used to compare ways of feeding the engine. They stay in recordings/, which git ignores.
source "$(dirname "$0")/env.sh"
scripts/build-engine.sh
swift build -c release --product wordflow-dev --scratch-path build/release
build/release/release/wordflow-dev record
