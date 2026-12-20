#!/bin/bash
# Developer install from a local build: copies the app to /Applications and
# installs its bundled helper (the same script the app runs from its
# "Install Helper" button). End users install from the DMG instead.
#   cmake -S . -B build && cmake --build build
#   sudo ./scripts/install.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${BUILD_DIR:-$ROOT/build}"
APP_SRC="$BUILD/AWDLGuard.app"
APP_DST="/Applications/AWDLGuard.app"

if [[ $EUID -ne 0 ]]; then
  echo "Run with sudo: sudo $0" >&2
  exit 1
fi
if [[ ! -x "$APP_SRC/Contents/Resources/helper/awdlguardd" ]]; then
  echo "Build first: cmake -S . -B build && cmake --build build" >&2
  exit 1
fi
for f in "$APP_SRC/Contents/Resources/helper/awdlguardd" "$APP_SRC/Contents/MacOS/AWDLGuard"; do
  if ! lipo -archs "$f" | grep -qw arm64; then
    echo "$f is not an Apple silicon binary. Rebuild: rm -rf build && cmake -S . -B build && cmake --build build" >&2
    exit 1
  fi
done

echo "==> Installing AWDLGuard.app"
pkill -x AWDLGuard 2>/dev/null || true
rm -rf "$APP_DST"
ditto "$APP_SRC" "$APP_DST"
chown -R "${SUDO_USER:-root}":staff "$APP_DST"

echo "==> Installing helper"
"$APP_DST/Contents/Resources/helper/install-helper.sh" "$APP_DST"

if [[ -n "${SUDO_USER:-}" ]]; then
  sudo -u "$SUDO_USER" open "$APP_DST"
fi
echo "==> awdl0: $(ifconfig awdl0 | head -1)"
echo "Done. Log: /var/log/awdlguard.log"
