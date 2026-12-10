#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DESTINATION="${1:?Pass the app Resources directory}"
mkdir -p "$DESTINATION"
for language in en de es fr it pt-BR ja ko zh-Hans ru; do
    source_file="$ROOT_DIR/Resources/Localization/$language.lproj/Localizable.strings"
    if [[ ! -f "$source_file" ]]; then
        echo "Missing localization: $source_file" >&2
        exit 1
    fi
    plutil -lint "$source_file" >/dev/null
    mkdir -p "$DESTINATION/$language.lproj"
    cp "$source_file" "$DESTINATION/$language.lproj/Localizable.strings"
done
