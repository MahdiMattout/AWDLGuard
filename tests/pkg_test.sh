#!/bin/bash
# Builds the installer package from the app with scripts/make-pkg.sh, then checks
# what Installer would do with it, and runs its postinstall script against a
# temporary prefix (AWDLGUARD_TEST_PREFIX: no root, launchctl or opening the app).
#   pkg_test.sh <make-pkg.sh> <AWDLGuard.app>
set -uo pipefail

MAKE_PKG="${1:?usage: $0 <make-pkg.sh> <AWDLGuard.app>}"
APP="${2:?usage: $0 <make-pkg.sh> <AWDLGuard.app>}"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
fails=0
ok()   { echo "[ OK ] $1"; }
fail() { echo "[FAIL] $1"; fails=$((fails + 1)); }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else fail "$name"; fi; }

WORK="$(mktemp -d /tmp/awdlg-pkg.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

PKG="$WORK/AWDLGuard-test.pkg"
bash "$MAKE_PKG" "$APP" "$PKG" >/dev/null 2>&1
check "make-pkg succeeds"                  test -f "$PKG"

X="$WORK/expanded"
pkgutil --expand "$PKG" "$X" >/dev/null 2>&1
DIST="$X/Distribution"
COMP="$(ls -d "$X"/*.pkg 2>/dev/null | head -1)"
check "package expands"                    test -f "$DIST" -a -d "$COMP"
# Installer asks for Rosetta on Apple silicon unless the package says it runs natively.
check "runs natively on both Mac types"    grep -q 'hostArchitectures="arm64,x86_64"' "$DIST"
check "needs macOS 13 or later"            grep -q '<os-version min="13.0"' "$DIST"
check "installs on the startup disk only"  grep -q 'rootVolumeOnly="true"' "$DIST"
check "titled AWDLGuard"                   grep -q '<title>AWDLGuard</title>' "$DIST"
check "package id and version"             grep -q "identifier=\"local.awdlguard.pkg\".*version=\"$VERSION\"\|version=\"$VERSION\".*identifier=\"local.awdlguard.pkg\"" "$COMP/PackageInfo"
# Not relocatable: otherwise Installer updates any other copy of the app it finds
# (in Downloads, a build folder…) instead of the one in /Applications.
check "app goes to /Applications only"     grep -q 'relocatable="false"' "$COMP/PackageInfo"
check "no other copy gets updated"         grep -q '<relocate/>' "$COMP/PackageInfo"
check "has preinstall script"              test -x "$COMP/Scripts/preinstall"
check "has postinstall script"             test -x "$COMP/Scripts/postinstall"
check "payload has the app"                bash -c "pkgutil --payload-files '$PKG' | grep -qx './Applications/AWDLGuard.app/Contents/MacOS/AWDLGuard'"
check "payload has the helper"             bash -c "pkgutil --payload-files '$PKG' | grep -qx './Applications/AWDLGuard.app/Contents/Resources/helper/awdlguardd'"

ROOT="$WORK/root"
mkdir -p "$ROOT"
(cd "$ROOT" && gunzip -dc "$COMP/Payload" | cpio -i --quiet 2>/dev/null)
PAPP="$ROOT/Applications/AWDLGuard.app"
check "payload app matches built app"      diff -rq "$APP" "$PAPP"
check "payload app signature is valid"     codesign --verify --deep --strict "$PAPP"

# Installer calls postinstall <package> <install location> <target volume>; the
# target volume here is the unpacked payload.
out="$(AWDLGUARD_TEST_PREFIX="$WORK/prefix" "$COMP/Scripts/postinstall" "$PKG" / "$ROOT" 2>&1)"; rc=$?
check "postinstall succeeds"               test "$rc" -eq 0 || echo "$out"
check "postinstall installs the helper"    cmp -s "$PAPP/Contents/Resources/helper/awdlguardd" "$WORK/prefix/usr/local/libexec/awdlguardd"
check "postinstall installs the launchd job" test -f "$WORK/prefix/Library/LaunchDaemons/local.awdlguard.daemon.plist"
AWDLGUARD_TEST_PREFIX="$WORK/prefix2" "$COMP/Scripts/postinstall" "$PKG" / "$WORK/empty" >/dev/null 2>&1
check "postinstall fails without the app"  test $? -ne 0

echo
echo "pkg: $fails failed"
[ "$fails" -eq 0 ]
