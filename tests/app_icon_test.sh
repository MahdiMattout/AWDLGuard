#!/bin/bash
# Checks the app bundle carries its icon in every size macOS asks for.
# Usage: app_icon_test.sh <AWDLGuard.app>
set -uo pipefail

APP="${1:?usage: $0 <AWDLGuard.app>}"
ICNS="$APP/Contents/Resources/AppIcon.icns"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
fails=0
ok()   { echo "[ OK ] $1"; }
fail() { echo "[FAIL] $1"; fails=$((fails + 1)); }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else fail "$name"; fi; }

check "Info.plist names the icon" \
  bash -c "[[ \"\$(plutil -extract CFBundleIconFile raw '$APP/Contents/Info.plist' 2>/dev/null)\" == AppIcon ]]"
check "icon file is in the bundle" test -s "$ICNS"

iconutil -c iconset -o "$WORK/AppIcon.iconset" "$ICNS" 2>/dev/null
for spec in 16x16:16 16x16@2x:32 32x32:32 32x32@2x:64 128x128:128 128x128@2x:256 \
            256x256:256 256x256@2x:512 512x512:512 512x512@2x:1024; do
  name="${spec%%:*}" px="${spec##*:}"
  png="$WORK/AppIcon.iconset/icon_$name.png"
  check "icon has $name ($px px)" \
    bash -c "[[ \"\$(sips -g pixelWidth '$png' 2>/dev/null | awk '/pixelWidth/ {print \$2}')\" == $px ]]"
done
check "icon has transparent corners" \
  bash -c "[[ \"\$(sips -g hasAlpha '$WORK/AppIcon.iconset/icon_512x512@2x.png' 2>/dev/null | awk '/hasAlpha/ {print \$2}')\" == yes ]]"
check "bundle signature covers the icon" codesign --verify --strict "$APP"

echo
echo "app_icon: $fails failed"
[[ $fails -eq 0 ]]
