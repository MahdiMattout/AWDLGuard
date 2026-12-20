#!/bin/bash
# Checks app signing: ad-hoc signing (CI, releases), a missing identity failing
# loudly, and creating the self-signed "AWDLGuard Local Signing" certificate
# (in a throwaway keychain; trusting it needs a password, so that step is skipped).
# Usage: signing_test.sh <source dir> <AWDLGuard.app>
set -uo pipefail

SRC="${1:?usage: $0 <source dir> <AWDLGuard.app>}"
APP="${2:?usage: $0 <source dir> <AWDLGuard.app>}"
WORK="$(mktemp -d)"
KC="$WORK/test.keychain"
SEARCH="$(security list-keychains -d user | tr -d '"' | xargs)"
cleanup() {
  security delete-keychain "$KC" 2>/dev/null
  security list-keychains -d user -s $SEARCH  # word splitting intended: one path per keychain
  rm -rf "$WORK"
}
trap cleanup EXIT
fails=0
ok()   { echo "[ OK ] $1"; }
fail() { echo "[FAIL] $1"; fails=$((fails + 1)); }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else fail "$name"; fi; }
signature() { codesign -dvv "$1" 2>&1 | awk -F= '/^Signature=/ {print $2}'; }

# Ad-hoc, as CI and releases build it.
cp -R "$APP" "$WORK/adhoc.app"
check "ad-hoc signing succeeds" bash "$SRC/scripts/sign-app.sh" "$WORK/adhoc.app" -
check "app is signed ad-hoc"    test "$(signature "$WORK/adhoc.app")" = adhoc
check "helper is signed ad-hoc" test "$(signature "$WORK/adhoc.app/Contents/Resources/helper/awdlguardd")" = adhoc
check "ad-hoc signature verifies" codesign --verify --deep --strict "$WORK/adhoc.app"

# A certificate that isn't there must stop the build, not ship an unsigned app.
cp -R "$APP" "$WORK/missing.app"
check "missing identity fails" \
  bash -c "! bash '$SRC/scripts/sign-app.sh' '$WORK/missing.app' 'No Such Identity $$' >/dev/null 2>&1"

# Creating the local signing certificate (into a throwaway keychain).
security create-keychain -p test "$KC" && security unlock-keychain -p test "$KC"
MAKE=(bash "$SRC/scripts/make-signing-identity.sh" --keychain "$KC" --no-trust)
check "certificate is created" bash -c "$(printf '%q ' "${MAKE[@]}") >/dev/null"
idents() { security find-identity -p codesigning "$KC" 2>/dev/null | grep -c '"AWDLGuard Local Signing"'; }
check "keychain has the signing identity (key + certificate)" test "$(idents)" -ge 1
security find-certificate -c "AWDLGuard Local Signing" -p "$KC" > "$WORK/cert.pem" 2>/dev/null
check "certificate is for code signing" \
  bash -c "openssl x509 -in '$WORK/cert.pem' -noout -text | grep -q 'Code Signing'"
check "certificate lasts 10 years" \
  bash -c "end=\$(openssl x509 -in '$WORK/cert.pem' -noout -enddate | cut -d= -f2); \
           (( \$(date -j -f '%b %e %T %Y %Z' \"\$end\" +%s) > \$(date +%s) + 9 * 365 * 86400 ))"
before=$(idents)
check "running it again keeps one certificate" bash -c "$(printf '%q ' "${MAKE[@]}") >/dev/null && test \$(security find-identity -p codesigning '$KC' | grep -c '\"AWDLGuard Local Signing\"') = $before"
check "user's keychain search list is unchanged" \
  test "$(security list-keychains -d user | tr -d '"' | xargs)" = "$SEARCH"

echo
echo "signing: $fails failed"
[[ $fails -eq 0 ]]
