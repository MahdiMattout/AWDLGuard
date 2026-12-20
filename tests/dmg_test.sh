#!/bin/bash
# Builds a DMG from the app with scripts/make-dmg.sh, then mounts it read-only
# and checks its contents. Usage: dmg_test.sh <make-dmg.sh> <AWDLGuard.app>
set -uo pipefail

MAKE_DMG="${1:?usage: $0 <make-dmg.sh> <AWDLGuard.app>}"
APP="${2:?usage: $0 <make-dmg.sh> <AWDLGuard.app>}"
fails=0
ok()   { echo "[ OK ] $1"; }
fail() { echo "[FAIL] $1"; fails=$((fails + 1)); }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else fail "$name"; fi; }

WORK="$(mktemp -d /tmp/awdlg-dmg.XXXXXX)"
MNT="$WORK/mnt"
cleanup() { hdiutil detach "$MNT" -quiet -force >/dev/null 2>&1; rm -rf "$WORK"; }
trap cleanup EXIT

DMG="$WORK/AWDLGuard-test.dmg"
bash "$MAKE_DMG" "$APP" "$DMG" >/dev/null 2>&1
check "make-dmg succeeds"               test -f "$DMG"
check "dmg verifies"                    hdiutil verify -quiet "$DMG"

mkdir -p "$MNT"
hdiutil attach "$DMG" -readonly -nobrowse -noautoopen -mountpoint "$MNT" -quiet
check "dmg mounts"                      test -d "$MNT/AWDLGuard.app"
check "dmg has Applications link"       bash -c "[ \"\$(readlink '$MNT/Applications')\" = /Applications ]"
check "app in dmg has bundled helper"   test -x "$MNT/AWDLGuard.app/Contents/Resources/helper/awdlguardd"
check "app in dmg signature is valid"   codesign --verify --deep --strict "$MNT/AWDLGuard.app"
check "dmg app matches built app"       diff -rq "$APP" "$MNT/AWDLGuard.app"

echo
echo "dmg: $fails failed"
[ "$fails" -eq 0 ]
