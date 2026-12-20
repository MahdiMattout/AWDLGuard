#!/bin/bash
# Signs AWDLGuard.app: the bundled helper first, then the bundle, which seals it.
#   sign-app.sh <AWDLGuard.app> <identity>
# <identity> is "-" for ad-hoc signing (CI and GitHub releases) or a certificate
# name, such as "AWDLGuard Local Signing" from make-signing-identity.sh.
set -euo pipefail

APP="${1:?usage: $0 <AWDLGuard.app> <identity>}"
IDENTITY="${2:?usage: $0 <AWDLGuard.app> <identity>}"

codesign --force --sign "$IDENTITY" --timestamp=none "$APP/Contents/Resources/helper/awdlguardd"
codesign --force --sign "$IDENTITY" --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"
