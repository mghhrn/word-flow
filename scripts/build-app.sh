#!/bin/bash
# Builds, assembles and signs build/Word Flow.app. CONFIG=debug builds faster while developing.
source "$(dirname "$0")/env.sh"

IDENTITY="${WORDFLOW_IDENTITY:-Word Flow Signing}"
APP="build/Word Flow.app"
CONFIG="${CONFIG:-release}"
[ "$CONFIG" = debug ] && SCRATCH=.build || SCRATCH=build/release

scripts/build-engine.sh
swift build -c "$CONFIG" --product WordFlow --scratch-path "$SCRATCH"

if [ ! -f build/AppIcon.icns ] || [ scripts/make-icon.swift -nt build/AppIcon.icns ]; then
  swift scripts/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi

# Assemble next to the old app, then swap, so a failed build never leaves half an app.
STAGE="build/stage/Word Flow.app"
rm -rf build/stage
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources/Models"
cp "$SCRATCH/$CONFIG/WordFlow" "$STAGE/Contents/MacOS/"
cp Resources/Info.plist "$STAGE/Contents/"
cp build/AppIcon.icns Sources/WordFlowCore/Languages/catalogue.json "$STAGE/Contents/Resources/"
cat Resources/Notices.txt vendor/tinyasr/LICENSE > "$STAGE/Contents/Resources/Notices.txt"
cp vendor/models/en-ru-uk.tzf vendor/models/silero_vad.onnx "$STAGE/Contents/Resources/Models/"

# A self-signed certificate is not "valid" to security(1), so look for it by name.
if security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
  SIGN="$IDENTITY"
else
  SIGN=-
  echo "note: no \"$IDENTITY\" certificate, signing ad hoc. macOS will forget the app's permissions after each build. See README.md."
fi
codesign --force --options runtime --entitlements Resources/WordFlow.entitlements --sign "$SIGN" "$STAGE"
codesign --verify --strict "$STAGE"

rm -rf "$APP"
mv "$STAGE" "$APP"
rmdir build/stage
echo "Built $APP"
