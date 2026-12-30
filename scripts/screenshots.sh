#!/bin/bash
# Photographs every screen in light and dark mode into build/screenshots, using a debug build.
source "$(dirname "$0")/env.sh"
CONFIG=debug scripts/build-app.sh
rm -rf build/screenshots
open -n -W --env WORDFLOW_SCREENSHOTS="$ROOT/build/screenshots" "build/Word Flow.app"
ls build/screenshots
