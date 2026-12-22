#!/bin/bash
# Checks the helper files bundled in the app and runs the bundled install and
# uninstall scripts against a temporary prefix (AWDLGUARD_TEST_PREFIX), which
# skips the root check, chown and launchctl. Usage: helper_scripts_test.sh <AWDLGuard.app>
set -uo pipefail

APP="${1:?usage: $0 <AWDLGuard.app>}"
HELPER="$APP/Contents/Resources/helper"
LABEL="local.awdlguard.daemon"
fails=0
ok()   { echo "[ OK ] $1"; }
fail() { echo "[FAIL] $1"; fails=$((fails + 1)); }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else fail "$name"; fi; }

# --- bundle layout ------------------------------------------------------------
check "bundle has daemon binary"        test -x "$HELPER/awdlguardd"
check "bundled daemon is universal"     bash -c "[ \"\$(lipo -archs '$HELPER/awdlguardd' 2>/dev/null)\" = 'x86_64 arm64' ]"
check "bundle has launchd plist"        plutil -lint -s "$HELPER/$LABEL.plist"
check "bundle has install script"       test -x "$HELPER/install-helper.sh"
check "bundle has uninstall script"     test -x "$HELPER/uninstall-awdlguard.sh"
# Issue #40: launchd won't bootstrap a disabled job, so the script must enable it
# first (the launchctl calls need root, so check their order in the script).
check "install enables the job before loading it" bash -c "awk '/^launchctl enable/ {e=NR} /^launchctl bootstrap/ {b=NR} END {exit !(e && b && e < b)}' '$HELPER/install-helper.sh'"
# Issue #55: every running copy has to quit, not just the one that started the uninstall,
# and only once everything is removed (needs root, so check the script's order).
check "uninstall quits all copies last" bash -c "awk '/rm -rf \"\\\$APP\"/ {r=NR} /pkill -x AWDLGuard/ {k=NR} END {exit !(r && k && r < k)}' '$HELPER/uninstall-awdlguard.sh'"
check "bundled daemon reports version"  bash -c "'$HELPER/awdlguardd' --version | grep -Eq '^awdlguardd [0-9]+\.[0-9]+\.[0-9]+$'"
check "app bundle signature is valid"   codesign --verify --deep --strict "$APP"

# --- install into a temp prefix ---------------------------------------------------
PREFIX="$(mktemp -d /tmp/awdlg-prefix.XXXXXX)"
trap 'rm -rf "$PREFIX"' EXIT

out="$(AWDLGUARD_TEST_PREFIX="$PREFIX" "$HELPER/install-helper.sh" "$APP" 2>&1)"; rc=$?
check "install script succeeds"         test "$rc" -eq 0 || echo "$out"
check "daemon installed"                test -x "$PREFIX/usr/local/libexec/awdlguardd"
check "installed daemon matches bundle" cmp -s "$HELPER/awdlguardd" "$PREFIX/usr/local/libexec/awdlguardd"
check "launchd plist installed"         plutil -lint -s "$PREFIX/Library/LaunchDaemons/$LABEL.plist"
check "plist points at installed path"  bash -c "plutil -extract ProgramArguments.0 raw '$PREFIX/Library/LaunchDaemons/$LABEL.plist' | grep -qx /usr/local/libexec/awdlguardd"
check "plist is not world-writable"     bash -c "[ \"\$(stat -f %Lp '$PREFIX/Library/LaunchDaemons/$LABEL.plist')\" = 644 ]"

# Reinstall over an existing install must work (update path).
AWDLGUARD_TEST_PREFIX="$PREFIX" "$HELPER/install-helper.sh" "$APP" >/dev/null 2>&1
check "reinstall succeeds"              test $? -eq 0

# An app from a downloaded DMG carries the quarantine flag on every file. The
# installed daemon must not, or launchd's Gatekeeper check can block it.
QAPP="$PREFIX/q/AWDLGuard.app"
QPREFIX="$PREFIX/qprefix"
mkdir -p "$PREFIX/q" "$QPREFIX"
ditto "$APP" "$QAPP"
xattr -w com.apple.quarantine "0081;00000000;Safari;" "$QAPP/Contents/Resources/helper/awdlguardd"
AWDLGUARD_TEST_PREFIX="$QPREFIX" "$QAPP/Contents/Resources/helper/install-helper.sh" "$QAPP" >/dev/null 2>&1
check "install from quarantined app succeeds" test $? -eq 0
check "installed daemon is not quarantined" \
  bash -c "! xattr -p com.apple.quarantine '$QPREFIX/usr/local/libexec/awdlguardd' >/dev/null 2>&1"

# Rejects a path that is not an AWDLGuard bundle.
AWDLGUARD_TEST_PREFIX="$PREFIX" "$HELPER/install-helper.sh" /tmp >/dev/null 2>&1
check "install rejects non-bundle path" test $? -ne 0

# --- uninstall: one step removes the helper, its settings and the app ----------
# It refuses to delete anything that isn't an AWDLGuard app, and changes nothing then.
NOTAPP="$PREFIX/elsewhere/Other.app"
mkdir -p "$NOTAPP/Contents" && echo '<plist><dict/></plist>' > "$NOTAPP/Contents/Info.plist"
AWDLGUARD_TEST_PREFIX="$PREFIX" "$HELPER/uninstall-awdlguard.sh" "$NOTAPP" >/dev/null 2>&1
check "uninstall refuses a non-AWDLGuard app" test $? -ne 0
check "  and leaves that folder"        test -d "$NOTAPP"
check "  and leaves the helper"         test -x "$PREFIX/usr/local/libexec/awdlguardd"

ditto "$APP" "$PREFIX/Applications/AWDLGuard.app"
mkdir -p "$PREFIX/Library/Application Support/AWDLGuard" && echo "guard=1" > "$PREFIX/Library/Application Support/AWDLGuard/config"
AWDLGUARD_TEST_PREFIX="$PREFIX" "$HELPER/uninstall-awdlguard.sh" "$PREFIX/Applications/AWDLGuard.app" >/dev/null 2>&1
check "uninstall script succeeds"       test $? -eq 0
check "daemon removed"                  test ! -e "$PREFIX/usr/local/libexec/awdlguardd"
check "plist removed"                   test ! -e "$PREFIX/Library/LaunchDaemons/$LABEL.plist"
check "settings removed"                test ! -e "$PREFIX/Library/Application Support/AWDLGuard"
check "app removed"                     test ! -e "$PREFIX/Applications/AWDLGuard.app"
AWDLGUARD_TEST_PREFIX="$PREFIX" "$HELPER/uninstall-awdlguard.sh" "$PREFIX/Applications/AWDLGuard.app" >/dev/null 2>&1
check "uninstalling twice succeeds"     test $? -eq 0

# --- without the test prefix the scripts refuse to run unprivileged ------------
if [ "$(id -u)" -ne 0 ]; then
  "$HELPER/install-helper.sh" "$APP" >/dev/null 2>&1
  check "install refuses to run as non-root" test $? -ne 0
fi

echo
echo "helper scripts: $fails failed"
[ "$fails" -eq 0 ]
