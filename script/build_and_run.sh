#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="BetterBattery"
DISPLAY_NAME="Better Battery"
BUNDLE_ID="com.local.BatteryBar"
SIGN_IDENTITY="${BETTER_BATTERY_SIGN_IDENTITY:--}"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
if [[ "$SIGN_IDENTITY" != "-" ]]; then
    # File Provider can add Finder metadata during signing in Documents.
    # A fresh temporary staging directory keeps signed local builds intact.
    DIST_DIR="$(mktemp -d /private/tmp/better-battery-local-build.XXXXXX)"
fi
APP_BUNDLE="$DIST_DIR/$DISPLAY_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_FRAMEWORKS="$APP_CONTENTS/Frameworks"
APP_BINARY="$APP_MACOS/$APP_NAME"
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode-beta.app ]]; then
    export DEVELOPER_DIR="/Applications/Xcode-beta.app/Contents/Developer"
fi
export CLANG_MODULE_CACHE_PATH="$ROOT_DIR/.build/module-cache"
export SWIFT_MODULE_CACHE_PATH="$ROOT_DIR/.build/module-cache"
export XDG_CACHE_HOME="$ROOT_DIR/.build/cache"

bash "$ROOT_DIR/script/test_localizations.sh"

if [[ "$MODE" != "--build" && "$MODE" != "build" ]]; then
    pkill -x "$APP_NAME" >/dev/null 2>&1 || true
    pkill -x "BatteryBar" >/dev/null 2>&1 || true
fi

cd "$ROOT_DIR"
swift build --disable-sandbox
BUILD_BINARY="$(swift build --disable-sandbox --show-bin-path)/$APP_NAME"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS" "$APP_FRAMEWORKS"
cp "$BUILD_BINARY" "$APP_BINARY"
ditto \
    "$ROOT_DIR/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" \
    "$APP_FRAMEWORKS/Sparkle.framework"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_CONTENTS/Info.plist"
"$ROOT_DIR/script/compile_app_icon.sh" "$APP_RESOURCES" "$BUNDLE_ID"
bash "$ROOT_DIR/script/stage_notification_sounds.sh" "$APP_RESOURCES"
bash "$ROOT_DIR/script/stage_localizations.sh" "$APP_RESOURCES"
BUDDY="$APP_CONTENTS/Helpers/Battery Buddy.app"
bash "$ROOT_DIR/script/stage_buddy.sh" "$APP_CONTENTS"
chmod +x "$APP_BINARY"
xattr -cr "$APP_BUNDLE"
SIGN_OPTIONS=()
if [[ "$SIGN_IDENTITY" != "-" ]]; then
    SIGN_OPTIONS=(--options runtime --timestamp=none)
fi
codesign --force --sign "$SIGN_IDENTITY" "${SIGN_OPTIONS[@]}" "$BUDDY" >/dev/null
codesign --force --deep --sign "$SIGN_IDENTITY" "${SIGN_OPTIONS[@]}" "$APP_FRAMEWORKS/Sparkle.framework" >/dev/null
codesign --force --sign "$SIGN_IDENTITY" "${SIGN_OPTIONS[@]}" "$APP_BUNDLE" >/dev/null
codesign --verify --deep --strict "$APP_BUNDLE"
echo "Staged app: $APP_BUNDLE"

open_app() {
    /usr/bin/open -n "$APP_BUNDLE"
}

case "$MODE" in
    --build|build)
        # Stage a local signed candidate for installation without launching a
        # second app location or modifying published distribution artifacts.
        ;;
    run)
        open_app
        ;;
    --debug|debug)
        lldb -- "$APP_BINARY"
        ;;
    --logs|logs)
        open_app
        /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
        ;;
    --telemetry|telemetry)
        open_app
        /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
        ;;
    --verify|verify)
        open_app
        sleep 1
        pgrep -x "$APP_NAME" >/dev/null
        ;;
    *)
        echo "usage: $0 [run|--build|--debug|--logs|--telemetry|--verify]" >&2
        exit 2
        ;;
esac
