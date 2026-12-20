#!/bin/bash
# Checks the shipped binaries are universal (Apple silicon + Intel) and that the
# daemon starts as either. Usage: archs_test.sh <AWDLGuard.app> <awdlguardd>
set -uo pipefail

APP="${1:?usage: $0 <AWDLGuard.app> <awdlguardd>}"
DAEMON="${2:?usage: $0 <AWDLGuard.app> <awdlguardd>}"
fails=0
ok()   { echo "[ OK ] $1"; }
fail() { echo "[FAIL] $1"; fails=$((fails + 1)); }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else fail "$name"; fi; }

universal() {
  local archs
  archs=" $(lipo -archs "$1" 2>/dev/null) "
  [[ "$archs" == *" arm64 "* && "$archs" == *" x86_64 "* ]] || { echo "  $1: $archs"; return 1; }
}

check "app is universal"            universal "$APP/Contents/MacOS/AWDLGuard"
check "bundled daemon is universal" universal "$APP/Contents/Resources/helper/awdlguardd"
check "daemon is universal"         universal "$DAEMON"
check "daemon runs as arm64"        bash -c "arch -arm64 '$DAEMON' --version >/dev/null"
if arch -x86_64 /usr/bin/true 2>/dev/null; then
  check "daemon runs as x86_64"     bash -c "arch -x86_64 '$DAEMON' --version >/dev/null"
else
  echo "[SKIP] daemon runs as x86_64 (Rosetta is not installed)"
fi

echo
echo "architectures: $fails failed"
[ "$fails" -eq 0 ]
