#!/bin/bash
# Creates a free, self-signed code-signing certificate, "AWDLGuard Local Signing",
# so every build on this Mac carries the same signature and macOS keeps treating
# new versions as the same app. It is trusted for code signing only, on this Mac
# only; other Macs still see an unidentified developer. Safe to run again.
#   scripts/make-signing-identity.sh [--keychain <path>] [--no-trust]
# Trusting the certificate changes your trust settings, so macOS asks for your
# login password. The first build that signs with it asks once more: click
# "Always Allow". Then reconfigure: cmake -S . -B build
set -euo pipefail

NAME="AWDLGuard Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
TRUST=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --keychain) KEYCHAIN="${2:?--keychain needs a path}"; shift 2 ;;
    --no-trust) TRUST=0; shift ;;
    *) echo "usage: $0 [--keychain <path>] [--no-trust]" >&2; exit 2 ;;
  esac
done

has_identity() { security find-identity "$@" -p codesigning "$KEYCHAIN" 2>/dev/null | grep -q "\"$NAME\""; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if has_identity; then
  echo "\"$NAME\" is already in $KEYCHAIN"
else
  cat > "$WORK/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
CNF
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$WORK/cert.cnf" \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
  # The .p12 only carries the key into the keychain; its password never leaves this script.
  PASS="$(openssl rand -hex 16)"
  openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -name "$NAME" \
    -out "$WORK/identity.p12" -passout "pass:$PASS"
  security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null
  echo "Created \"$NAME\" in $KEYCHAIN"
fi

if [[ $TRUST -eq 1 ]] && ! has_identity -v; then
  echo "Trusting it for code signing (macOS asks for your login password)..."
  security find-certificate -c "$NAME" -p "$KEYCHAIN" > "$WORK/trust.pem"
  security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$WORK/trust.pem"
fi
if [[ $TRUST -eq 1 ]]; then
  has_identity -v || { echo "\"$NAME\" isn't trusted for code signing yet; run this again." >&2; exit 1; }
  echo "Ready. Reconfigure and build: cmake -S . -B build && cmake --build build"
fi
