#!/bin/bash
# Builds the app's .icns (every size macOS uses) from one 1024x1024 PNG.
# Usage: make-icns.sh <AppIcon.png> <AppIcon.icns>
set -euo pipefail

SRC="${1:?usage: $0 <AppIcon.png> <AppIcon.icns>}"
OUT="${2:?usage: $0 <AppIcon.png> <AppIcon.icns>}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
SET="$WORK/AppIcon.iconset"
mkdir "$SET"

for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$SRC" --out "$SET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) "$SRC" --out "$SET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns -o "$OUT" "$SET"
