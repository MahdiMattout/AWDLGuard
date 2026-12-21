#!/bin/bash
# Packages AWDLGuard.app into an installer package (.pkg): Installer copies the app
# to /Applications, then its postinstall script installs the helper and opens the
# app. One package installs and updates everything.
#   make-pkg.sh <path/to/AWDLGuard.app> <output.pkg>
set -euo pipefail

APP="${1:?usage: make-pkg.sh <AWDLGuard.app> <output.pkg>}"
OUT="${2:?usage: make-pkg.sh <AWDLGuard.app> <output.pkg>}"
HERE="$(cd "$(dirname "$0")" && pwd)"
ID="local.awdlguard.pkg"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"

STAGE="$(mktemp -d /tmp/awdlg-pkg-stage.XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/root/Applications" "$STAGE/scripts" "$STAGE/pkgs"
ditto "$APP" "$STAGE/root/Applications/AWDLGuard.app"
install -m 755 "$HERE/pkg/preinstall" "$HERE/pkg/postinstall" "$STAGE/scripts/"
# Don't carry a quarantine flag or Finder info into the package. (macOS keeps
# com.apple.provenance; Installer restores it as an attribute, not as a file.)
xattr -cr "$STAGE/root" "$STAGE/scripts"

# Not relocatable: otherwise Installer updates any other copy of the app it finds
# (in Downloads, a build folder…) instead of installing to /Applications. Not
# version-checked, so a package always installs its own app.
pkgbuild --analyze --root "$STAGE/root" "$STAGE/component.plist" >/dev/null
plutil -replace 0.BundleIsRelocatable -bool NO "$STAGE/component.plist"
plutil -replace 0.BundleIsVersionChecked -bool NO "$STAGE/component.plist"
pkgbuild --root "$STAGE/root" --component-plist "$STAGE/component.plist" --scripts "$STAGE/scripts" \
  --identifier "$ID" --version "$VERSION" --install-location / "$STAGE/pkgs/AWDLGuard.pkg" >/dev/null

# hostArchitectures: without it, Installer asks for Rosetta on Apple silicon.
cat > "$STAGE/Distribution" <<XML
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>AWDLGuard</title>
    <options customize="never" require-scripts="true" rootVolumeOnly="true" hostArchitectures="arm64,x86_64"/>
    <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
    <volume-check>
        <allowed-os-versions><os-version min="13.0"/></allowed-os-versions>
    </volume-check>
    <choices-outline>
        <line choice="default"><line choice="$ID"/></line>
    </choices-outline>
    <choice id="default"/>
    <choice id="$ID" visible="false"><pkg-ref id="$ID"/></choice>
    <pkg-ref id="$ID" version="$VERSION" onConclusion="none">AWDLGuard.pkg</pkg-ref>
</installer-gui-script>
XML

mkdir -p "$(dirname "$OUT")"
rm -f "$OUT"
productbuild --distribution "$STAGE/Distribution" --package-path "$STAGE/pkgs" "$OUT" >/dev/null
echo "$OUT"
