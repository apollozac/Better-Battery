#!/usr/bin/env bash
set -euo pipefail

# Build the optional Dock helper for direct distribution. It shares the host's
# drawing and pipe protocol, but doesn't link Sparkle or read battery history.
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONTENTS="${1:?Missing host Contents directory}"
HELPER="$CONTENTS/Helpers/Battery Buddy.app/Contents"
mkdir -p "$HELPER/MacOS" "$CONTENTS/Resources"
# Both processes load the same illustration from the host bundle.
cp "$ROOT_DIR/Resources/Spacewalk.png" "$CONTENTS/Resources/Spacewalk.png"
cp "$ROOT_DIR/Helpers/BatteryBuddy/Info.plist" "$HELPER/Info.plist"
for key in CFBundleVersion CFBundleShortVersionString; do
    plutil -replace "$key" -string "$(plutil -extract "$key" raw "$CONTENTS/Info.plist")" "$HELPER/Info.plist"
done
MACOSX_DEPLOYMENT_TARGET=27.0 xcrun swiftc -O -parse-as-library \
    "$ROOT_DIR/Helpers/BatteryBuddy/BatteryBuddyApp.swift" \
    "$ROOT_DIR/Sources/BatteryBar/BuddyDockChannel.swift" \
    "$ROOT_DIR/Sources/BatteryBar/OrbitDrawing.swift" \
    "$ROOT_DIR/Sources/BatteryBar/Spacewalk.swift" \
    "$ROOT_DIR/Sources/BatteryBar/OrbitDockTile.swift" \
    -o "$HELPER/MacOS/BatteryBuddy"
