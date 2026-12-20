#!/bin/bash
# Runs a test binary as Intel (x86_64) code under Rosetta, so the Intel half of
# the universal build is tested too. Exits 77 (ctest: skipped) without Rosetta.
#   run_intel.sh <binary> [args...]
if ! arch -x86_64 /usr/bin/true 2>/dev/null; then
  echo "Rosetta is not installed; skipping the Intel run"
  exit 77
fi
exec arch -x86_64 "$@"
