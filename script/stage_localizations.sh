#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DESTINATION="${1:?Pass the app Resources directory}"
mkdir -p "$DESTINATION"
# The build gate verifies these catalogs exactly match both bundle manifests
# and L10n. Discover them here so a new language cannot be silently omitted.
for catalog in "$ROOT_DIR"/Resources/Localization/*.lproj; do
    language="$(basename "$catalog" .lproj)"
    source_file="$catalog/Localizable.strings"
    if [[ ! -f "$source_file" ]]; then
        echo "Missing localization: $source_file" >&2
        exit 1
    fi
    plutil -lint "$source_file" >/dev/null
    mkdir -p "$DESTINATION/$language.lproj"
    cp "$source_file" "$DESTINATION/$language.lproj/Localizable.strings"
done
