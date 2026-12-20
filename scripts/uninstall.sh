#!/bin/bash
# Removes the daemon and app and brings awdl0 back up.
set -euo pipefail

LABEL="local.awdlguard.daemon"

if [[ $EUID -ne 0 ]]; then
  echo "Run with sudo: sudo $0" >&2
  exit 1
fi

pkill -x AWDLGuard 2>/dev/null || true
launchctl bootout "system/$LABEL" 2>/dev/null || true
rm -f "/Library/LaunchDaemons/$LABEL.plist" /usr/local/libexec/awdlguardd /var/run/awdlguard.sock
rm -rf /Applications/AWDLGuard.app "/Library/Application Support/AWDLGuard"
ifconfig awdl0 up 2>/dev/null || true

echo "Uninstalled. awdl0: $(ifconfig awdl0 | head -1)"
