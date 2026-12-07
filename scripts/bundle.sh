#!/bin/bash
# Build BrewMan and wrap it in BrewMan.app (ad-hoc signed, for local use).
#   scripts/bundle.sh            # release build -> build/BrewMan.app
#   scripts/bundle.sh debug      # debug build
set -euo pipefail

CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/BrewMan.app"

cd "$ROOT"
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/BrewMan" "$APP/Contents/MacOS/BrewMan"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/Resources/AppIcon-Dark.icns" "$APP/Contents/Resources/AppIcon-Dark.icns"

# Record which commit and folder this build came from, so the app can tell when the
# source has newer commits (see SourceUpdate).
COMMIT="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || true)"
/usr/libexec/PlistBuddy \
    -c "Add :BrewManCommit string $COMMIT" \
    -c "Add :BrewManSourcePath string $ROOT" \
    "$APP/Contents/Info.plist"

# Ad-hoc signature: enough to launch locally. It is not notarized, so do not distribute it.
codesign --force --sign - "$APP"
codesign --verify --verbose "$APP"

echo "Built: $APP"
