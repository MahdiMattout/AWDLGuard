#!/bin/bash
# Stops and removes the AWDLGuard daemon and its settings, and brings awdl0
# back up. Runs as root (called from the app through the admin prompt).
# The app itself is left in place; drag it to the Trash to remove it.
#
# Tests only: AWDLGUARD_TEST_PREFIX=<dir> works under <dir> without the root
# check, launchctl or ifconfig.
set -euo pipefail

LABEL="local.awdlguard.daemon"
PREFIX="${AWDLGUARD_TEST_PREFIX:-}"

if [[ -z "$PREFIX" ]]; then
  if [[ $EUID -ne 0 ]]; then
    echo "uninstall-helper.sh must run as root" >&2
    exit 1
  fi
  launchctl bootout "system/$LABEL" 2>/dev/null || true
  for _ in $(seq 1 50); do
    launchctl print "system/$LABEL" >/dev/null 2>&1 || break
    sleep 0.1
  done
fi

rm -f "$PREFIX/Library/LaunchDaemons/$LABEL.plist" "$PREFIX/usr/local/libexec/awdlguardd"
rm -rf "$PREFIX/Library/Application Support/AWDLGuard"

if [[ -z "$PREFIX" ]]; then
  rm -f /var/run/awdlguard.sock /var/log/awdlguard.log
  ifconfig awdl0 up 2>/dev/null || true
fi
echo "AWDLGuard helper removed"
