#!/bin/bash
# Uninstalls AWDLGuard in one step, like its "Uninstall AWDLGuard…" menu: the
# helper, its settings and history, the app, and the installer's receipt; brings
# awdl0 back up. Uses the uninstaller in the installed app, or this repo's copy
# if the app is already gone.
#   sudo ./scripts/uninstall.sh
set -euo pipefail

APP="/Applications/AWDLGuard.app"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UNINSTALL="$APP/Contents/Resources/helper/uninstall-awdlguard.sh"

if [[ $EUID -ne 0 ]]; then
  echo "Run with sudo: sudo $0" >&2
  exit 1
fi
[[ -f "$UNINSTALL" ]] || UNINSTALL="$ROOT/scripts/helper/uninstall-awdlguard.sh"

pkill -x AWDLGuard 2>/dev/null || true
/bin/bash "$UNINSTALL" "$APP"
echo "awdl0: $(ifconfig awdl0 | head -1)"
