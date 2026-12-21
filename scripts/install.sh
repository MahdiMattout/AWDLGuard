#!/bin/bash
# Installs AWDLGuard from a local build the way a download does: builds the
# installer package from build/AWDLGuard.app and installs it (app and helper in
# one step; the package opens the app when it's done).
#   cmake -S . -B build && cmake --build build
#   sudo ./scripts/install.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${BUILD_DIR:-$ROOT/build}"
APP_SRC="$BUILD/AWDLGuard.app"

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

PKG="$(mktemp -d /tmp/awdlg-install.XXXXXX)/AWDLGuard.pkg"
trap 'rm -rf "$(dirname "$PKG")"' EXIT
bash "$ROOT/scripts/make-pkg.sh" "$APP_SRC" "$PKG" >/dev/null
echo "==> Installing AWDLGuard (app and helper)"
installer -pkg "$PKG" -target /
echo "==> awdl0: $(ifconfig awdl0 | head -1)"
echo "Done. Log: /var/log/awdlguard.log"
