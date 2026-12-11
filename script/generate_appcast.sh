#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-}"
if [[ -z "$VERSION" ]]; then
    echo "usage: $0 <version>" >&2
    exit 2
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ARCHIVE="$ROOT_DIR/outputs/Better-Battery.zip"
APPCAST="$ROOT_DIR/appcast.xml"
NOTES="$ROOT_DIR/docs/release-notes-$VERSION.html"
SPARKLE_ROOT="$ROOT_DIR/.build/artifacts/sparkle/Sparkle"
GENERATE_APPCAST="$SPARKLE_ROOT/bin/generate_appcast"

if [[ ! -f "$ARCHIVE" ]]; then
    echo "Missing release archive: $ARCHIVE" >&2
    exit 2
fi
if [[ ! -x "$GENERATE_APPCAST" ]]; then
    echo "Resolve the Swift package before generating the appcast." >&2
    exit 2
fi

if [[ ! -s "$NOTES" ]]; then
    echo "Missing Sparkle release notes: $NOTES" >&2
    exit 2
fi
archive_version="$(unzip -p "$ARCHIVE" 'Better Battery.app/Contents/Info.plist' | plutil -extract CFBundleShortVersionString raw -)"
if [[ "$archive_version" != "$VERSION" ]]; then
    echo "Archive is $archive_version, not $VERSION. Build the matching release first." >&2
    exit 2
fi
WORK_DIR="$(mktemp -d /private/tmp/com.local.BetterBattery-appcast.XXXXXX)"
trap 'rm -rf "$WORK_DIR"' EXIT
cp "$ARCHIVE" "$WORK_DIR/Better-Battery.zip"
cp "$NOTES" "$WORK_DIR/Better-Battery.html"
if [[ -f "$APPCAST" ]]; then
    cp "$APPCAST" "$WORK_DIR/appcast.xml"
fi

"$GENERATE_APPCAST" \
    --download-url-prefix \
    "https://github.com/apollozac/Better-Battery/releases/download/v$VERSION/" \
    --link "https://apollozac.com/better-battery" \
    --embed-release-notes \
    --maximum-deltas 0 \
    "$WORK_DIR"

cp "$WORK_DIR/appcast.xml" "$APPCAST"
echo "$APPCAST"
