#!/bin/bash
# Writes the GitHub release notes (install steps and checksum) to stdout.
# One line per paragraph: GitHub shows every line break in release notes.
#   release-notes.sh <version> <AWDLGuard-version.dmg>
set -euo pipefail

VERSION="${1:?usage: release-notes.sh <version> <dmg>}"
DMG="${2:?usage: release-notes.sh <version> <dmg>}"
if [[ ! -f "$DMG" ]]; then
  echo "no such file: $DMG" >&2
  exit 1
fi
NAME="$(basename "$DMG")"
SUM="$(shasum -a 256 "$DMG" | awk '{print $1}')"

cat <<NOTES
Keeps AWDL off while you play, so cloud gaming and online games stop getting the periodic Wi-Fi lag spikes it causes. For macOS 13 Ventura or later, on Apple silicon and Intel Macs.

## Install

1. Download **$NAME** below, open it and drag **AWDLGuard** into **Applications**.
2. Open AWDLGuard from Applications. The first time, macOS says it can't check the app for malware: click **Done**.
3. Open **System Settings → Privacy & Security**, scroll down to the message about AWDLGuard and click **Open Anyway**, then confirm with your password. You only do this once.
4. AWDLGuard asks to install its helper: click **Install Helper** and enter your password. The helper is the small background service that keeps AWDL off; it starts at every boot. AWDLGuard then lives in the menu bar.

## Update

Quit AWDLGuard (menu bar icon → **⋯** → **Quit AWDLGuard**), replace it in Applications with this version and open it. It asks to update its helper: click **Update Helper**.

SHA-256 of $NAME: \`$SUM\`
NOTES
