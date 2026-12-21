#!/bin/bash
# Checks the release scripts: the tag must match the version in CMakeLists.txt,
# and the notes carry the install steps and the installer package's checksum.
#   release_test.sh <source dir> <version>
set -uo pipefail

SRC="${1:?usage: $0 <source dir> <version>}"
VERSION="${2:?usage: $0 <source dir> <version>}"
fails=0
ok()   { echo "[ OK ] $1"; }
fail() { echo "[FAIL] $1"; fails=$((fails + 1)); }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else fail "$name"; fi; }

ver() { bash "$SRC/scripts/release-version.sh" "$@" 2>/dev/null; }
check "tag v<version> gives the version"   test "$(ver "v$VERSION")" = "$VERSION"
check "pre-release tag gives the version"  test "$(ver "v$VERSION-rc.1")" = "$VERSION"
check "tag for another version is refused" bash -c "! bash '$SRC/scripts/release-version.sh' v99.0.0 >/dev/null 2>&1"
check "tag without v is refused"           bash -c "! bash '$SRC/scripts/release-version.sh' '$VERSION' >/dev/null 2>&1"

WORK="$(mktemp -d /tmp/awdlg-release.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
PKG="$WORK/AWDLGuard-$VERSION.pkg"
head -c 4096 /dev/urandom > "$PKG"
notes="$(bash "$SRC/scripts/release-notes.sh" "$VERSION" "$PKG")"; rc=$?
sum="$(shasum -a 256 "$PKG" | awk '{print $1}')"
check "notes script succeeds"              test "$rc" -eq 0
check "notes name the package"             grep -qF "AWDLGuard-$VERSION.pkg" <<<"$notes"
check "notes explain Open Anyway"          grep -qF "Open Anyway" <<<"$notes"
check "notes explain uninstalling"         grep -qF "Uninstall AWDLGuard" <<<"$notes"
check "notes don't mention a separate helper install" bash -c "! grep -qF 'Install Helper' <<<\"\$1\"" _ "$notes"
check "notes carry the SHA-256"            grep -qF "$sum" <<<"$notes"
check "notes script refuses a missing package" bash -c "! bash '$SRC/scripts/release-notes.sh' '$VERSION' '$WORK/missing.pkg' >/dev/null 2>&1"

echo
echo "release: $fails failed"
[ "$fails" -eq 0 ]
