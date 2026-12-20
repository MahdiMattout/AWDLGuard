#!/bin/bash
# Removes the helper (daemon, launchd job, settings) and the app, and brings
# awdl0 back up. The app's "Uninstall Helper…" menu does the same minus
# deleting the app.
set -euo pipefail

APP="/Applications/AWDLGuard.app"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [[ $EUID -ne 0 ]]; then
  echo "Run with sudo: sudo $0" >&2
  exit 1
fi

pkill -x AWDLGuard 2>/dev/null || true
if [[ -x "$APP/Contents/Resources/helper/uninstall-helper.sh" ]]; then
  "$APP/Contents/Resources/helper/uninstall-helper.sh"
else
  "$ROOT/scripts/helper/uninstall-helper.sh"
fi
rm -rf "$APP"

echo "Uninstalled. awdl0: $(ifconfig awdl0 | head -1)"
