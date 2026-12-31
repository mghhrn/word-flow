#!/bin/bash
# Builds the app and packs it into a disk image to share: build/Word-Flow-<version>.dmg.
source "$(dirname "$0")/env.sh"
CONFIG=release scripts/build-app.sh

VERSION="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
DMG="build/Word-Flow-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

ditto "build/Word Flow.app" "$STAGE/Word Flow.app"
ln -s /Applications "$STAGE/Applications"
cp "Resources/Read Me First.txt" "$STAGE/"
hdiutil create -quiet -ov -volname "Word Flow" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"
hdiutil verify -quiet "$DMG"
echo "Built $DMG"
