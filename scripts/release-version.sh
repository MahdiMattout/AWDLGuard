#!/bin/bash
# Prints the version a release tag stands for, after checking it matches the
# version in CMakeLists.txt. v1.2.3 is a release; v1.2.3-<anything> a pre-release.
#   release-version.sh <tag>
set -euo pipefail

TAG="${1:?usage: release-version.sh <tag>}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(sed -nE 's/^project\(AWDLGuard VERSION ([0-9]+\.[0-9]+\.[0-9]+).*/\1/p' "$ROOT/CMakeLists.txt")"

if [[ -z "$VERSION" ]]; then
  echo "no version found in $ROOT/CMakeLists.txt" >&2
  exit 1
fi
if [[ "$TAG" != "v$VERSION" && "$TAG" != "v$VERSION-"* ]]; then
  echo "tag $TAG does not match version $VERSION in CMakeLists.txt (expected v$VERSION)" >&2
  exit 1
fi
echo "$VERSION"
