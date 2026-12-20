#!/bin/bash
# Installs (or updates) the AWDLGuard daemon from an app bundle and starts it.
# Runs as root: the app calls it through the macOS admin password prompt.
#
#   install-helper.sh <path/to/AWDLGuard.app>
#
# Tests only: AWDLGUARD_TEST_PREFIX=<dir> installs under <dir> without the root
# check, chown or launchctl.
set -euo pipefail

APP="${1:?usage: install-helper.sh <AWDLGuard.app>}"
SRC="$APP/Contents/Resources/helper"
LABEL="local.awdlguard.daemon"
PREFIX="${AWDLGUARD_TEST_PREFIX:-}"
DAEMON_DIR="$PREFIX/usr/local/libexec"
PLIST_DIR="$PREFIX/Library/LaunchDaemons"
PLIST="$PLIST_DIR/$LABEL.plist"
SOCKET="/var/run/awdlguard.sock"

if [[ ! -x "$SRC/awdlguardd" || ! -f "$SRC/$LABEL.plist" ]]; then
  echo "not an AWDLGuard app bundle: $APP" >&2
  exit 1
fi

OWN=()
if [[ -z "$PREFIX" ]]; then
  if [[ $EUID -ne 0 ]]; then
    echo "install-helper.sh must run as root" >&2
    exit 1
  fi
  OWN=(-o root -g wheel)

  # Stop the running daemon (it gives AWDL back while it is down) and wait
  # until launchd has really let go of the job.
  launchctl bootout "system/$LABEL" 2>/dev/null || true
  for _ in $(seq 1 50); do
    launchctl print "system/$LABEL" >/dev/null 2>&1 || break
    sleep 0.1
  done
else
  mkdir -p "$PLIST_DIR"
fi

install -d -m 755 ${OWN[@]+"${OWN[@]}"} "$DAEMON_DIR"
install -m 755 ${OWN[@]+"${OWN[@]}"} "$SRC/awdlguardd" "$DAEMON_DIR/awdlguardd"
install -m 644 ${OWN[@]+"${OWN[@]}"} "$SRC/$LABEL.plist" "$PLIST"
# An app from a downloaded DMG is quarantined, and install copies the flag. The
# user already approved the app, so don't let Gatekeeper stop the daemon at boot.
xattr -d com.apple.quarantine "$DAEMON_DIR/awdlguardd" "$PLIST" 2>/dev/null || true

if [[ -n "$PREFIX" ]]; then
  echo "installed under $PREFIX"
  exit 0
fi

# Enable first: launchd refuses to bootstrap a job that was disabled.
launchctl enable "system/$LABEL"
launchctl bootstrap system "$PLIST"
for _ in $(seq 1 50); do
  if [[ -S "$SOCKET" ]]; then
    echo "AWDLGuard helper $("$DAEMON_DIR/awdlguardd" --version | awk '{print $2}') is running"
    exit 0
  fi
  sleep 0.1
done
echo "the helper was installed but did not start; see /var/log/awdlguard.log" >&2
exit 1
