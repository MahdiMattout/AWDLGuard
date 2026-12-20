#!/bin/bash
# Packages AWDLGuard.app into a compressed, drag-to-Applications disk image.
#   make-dmg.sh <path/to/AWDLGuard.app> <output.dmg>
set -euo pipefail

APP="${1:?usage: make-dmg.sh <AWDLGuard.app> <output.dmg>}"
OUT="${2:?usage: make-dmg.sh <AWDLGuard.app> <output.dmg>}"

STAGE="$(mktemp -d /tmp/awdlg-stage.XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT

ditto "$APP" "$STAGE/AWDLGuard.app"
ln -s /Applications "$STAGE/Applications"

mkdir -p "$(dirname "$OUT")"
rm -f "$OUT"
hdiutil create -volname "AWDLGuard" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$OUT" >/dev/null
echo "$OUT"
