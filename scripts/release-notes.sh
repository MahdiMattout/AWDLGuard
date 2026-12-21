#!/bin/bash
# Writes the GitHub release notes (install steps and checksum) to stdout.
# One line per paragraph: GitHub shows every line break in release notes.
#   release-notes.sh <version> <AWDLGuard-version.pkg>
set -euo pipefail

VERSION="${1:?usage: release-notes.sh <version> <pkg>}"
PKG="${2:?usage: release-notes.sh <version> <pkg>}"
if [[ ! -f "$PKG" ]]; then
  echo "no such file: $PKG" >&2
  exit 1
fi
NAME="$(basename "$PKG")"
SUM="$(shasum -a 256 "$PKG" | awk '{print $1}')"

cat <<NOTES
Keeps AWDL off while you play, so cloud gaming and online games stop getting the periodic Wi-Fi lag spikes it causes. For macOS 13 Ventura or later, on Apple silicon and Intel Macs.

## Install

1. Download **$NAME** below and open it. The first time, macOS says it can't check it for malware: click **Done**.
2. Open **System Settings → Privacy & Security**, scroll down to the message about $NAME and click **Open Anyway**, then confirm with your password. You only do this once.
3. The installer opens: click **Continue**, then **Install**, and enter your password. It installs AWDLGuard and its background helper, which keeps AWDL off and starts at every boot, then opens AWDLGuard in the menu bar.

## Update

Download the new package and open it the same way. It replaces AWDLGuard and its helper; your settings and history stay.

## Uninstall

Menu bar icon → **⋯** → **Uninstall AWDLGuard…**, then enter your password. This removes AWDLGuard, its helper and its settings, and turns AWDL back on.

SHA-256 of $NAME: \`$SUM\`
NOTES
