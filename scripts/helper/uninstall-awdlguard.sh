#!/bin/bash
# Uninstalls AWDLGuard in one step: stops and removes the helper (daemon, launchd
# job), its settings, history and log, the app and the installer's receipt, and
# brings awdl0 back up. Runs as root: the app's "Uninstall AWDLGuard…" calls it
# through the macOS admin password prompt.
#
#   uninstall-awdlguard.sh [<AWDLGuard.app>]   (default: /Applications/AWDLGuard.app)
#
# Tests only: AWDLGUARD_TEST_PREFIX=<dir> works under <dir> without the root
# check, launchctl, pkgutil or ifconfig.
set -euo pipefail

LABEL="local.awdlguard.daemon"
PREFIX="${AWDLGUARD_TEST_PREFIX:-}"
APP="${1:-$PREFIX/Applications/AWDLGuard.app}"

# Only ever delete an AWDLGuard app: refuse before changing anything.
if [[ -e "$APP" ]]; then
  id="$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist" 2>/dev/null || true)"
  if [[ "$id" != "local.awdlguard.app" ]]; then
    echo "not an AWDLGuard app, left in place: $APP" >&2
    exit 1
  fi
fi

if [[ -z "$PREFIX" ]]; then
  if [[ $EUID -ne 0 ]]; then
    echo "uninstall-awdlguard.sh must run as root" >&2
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
  pkgutil --forget local.awdlguard.pkg >/dev/null 2>&1 || true
  ifconfig awdl0 up 2>/dev/null || true
fi

# Last, so a failure here leaves AWDL on and nothing running.
if [[ -e "$APP" ]] && ! rm -rf "$APP"; then
  echo "AWDLGuard's helper is removed, but $APP couldn't be: drag it to the Trash" >&2
  exit 1
fi
echo "AWDLGuard uninstalled"

# Quit every running copy, not just the one that started this: a leftover copy would sit
# in the menu bar with nothing to control. Last, because one of them may be running this.
if [[ -z "$PREFIX" ]]; then
  pkill -x AWDLGuard 2>/dev/null || true
fi
