#!/bin/bash
# Installs the daemon (root, launchd) and copies the menu bar app to /Applications.
# Build first:  cmake -S . -B build && cmake --build build
# Then:         sudo ./scripts/install.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${BUILD_DIR:-$ROOT/build}"
LABEL="local.awdlguard.daemon"
PLIST="/Library/LaunchDaemons/$LABEL.plist"

if [[ $EUID -ne 0 ]]; then
  echo "Run with sudo: sudo $0" >&2
  exit 1
fi
if [[ ! -x "$BUILD/awdlguardd" || ! -d "$BUILD/AWDLGuard.app" ]]; then
  echo "Build first: cmake -S . -B build && cmake --build build" >&2
  exit 1
fi
for f in "$BUILD/awdlguardd" "$BUILD/AWDLGuard.app/Contents/MacOS/AWDLGuard"; do
  if ! lipo -archs "$f" | grep -qw arm64; then
    echo "$f is not an Apple silicon binary. Rebuild: rm -rf build && cmake -S . -B build && cmake --build build" >&2
    exit 1
  fi
done

echo "==> Installing daemon"
launchctl bootout "system/$LABEL" 2>/dev/null || true
install -d -m 755 -o root -g wheel /usr/local/libexec
install -m 755 -o root -g wheel "$BUILD/awdlguardd" /usr/local/libexec/awdlguardd
install -m 644 -o root -g wheel "$ROOT/launchd/$LABEL.plist" "$PLIST"
launchctl bootstrap system "$PLIST"
launchctl enable "system/$LABEL"

echo "==> Installing AWDLGuard.app"
OWNER="${SUDO_USER:-root}"
rm -rf /Applications/AWDLGuard.app
cp -R "$BUILD/AWDLGuard.app" /Applications/
chown -R "$OWNER":staff /Applications/AWDLGuard.app

if [[ -n "${SUDO_USER:-}" ]]; then
  sudo -u "$SUDO_USER" open /Applications/AWDLGuard.app
fi

sleep 1
echo "==> awdl0: $(ifconfig awdl0 | head -1)"
echo "Done. Log: /var/log/awdlguard.log"
