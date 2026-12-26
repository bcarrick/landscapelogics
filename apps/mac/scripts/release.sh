#!/bin/bash
# Builds a distributable "Landscape Logics for Mac" disk image: Developer ID signature with the
# hardened runtime, notarized by Apple and stapled, so it opens on other Macs without
# Gatekeeper warnings.
#
# One-time setup (see README, "Releasing"):
#   1. A "Developer ID Application" certificate in your login keychain.
#   2. Notary credentials saved in the keychain under a profile name:
#        xcrun notarytool store-credentials landscapelogics-notary \
#          --apple-id <your Apple ID> --team-id <your team ID>
#      (it asks for an app-specific password from account.apple.com).
#
# Options (environment variables):
#   SIGN_IDENTITY   certificate name; default: the first Developer ID Application found
#   NOTARY_PROFILE  notarytool keychain profile; default: landscapelogics-notary
#   SKIP_NOTARIZE=1 sign and package only (for testing; the result isn't notarized)
set -euo pipefail
cd "$(dirname "$0")/.."

PROFILE="${NOTARY_PROFILE:-landscapelogics-notary}"
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -1)}"
if [ -z "$IDENTITY" ]; then
    echo "No Developer ID Application certificate found in the keychain." >&2
    echo "Create one at developer.apple.com (Certificates), or set SIGN_IDENTITY." >&2
    exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" App/Info.plist)"
BUILD="$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" App/Info.plist)"
APP="build/Landscape Logics.app"
DMG="build/LandscapeLogics-Mac-$VERSION.dmg"

echo "Building and signing version $VERSION ($BUILD)..."
SIGN_IDENTITY="$IDENTITY" HARDENED=1 scripts/build-app.sh
codesign --verify --deep --strict --verbose=2 "$APP"

echo "Making $DMG..."
STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "Landscape Logics" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"
if [ "$IDENTITY" = "-" ]; then
    codesign --force --sign - "$DMG"
else
    codesign --force --sign "$IDENTITY" --timestamp "$DMG"
fi

if [ "${SKIP_NOTARIZE:-0}" = 1 ]; then
    echo "Skipped notarization. $DMG is signed but not notarized."
    exit 0
fi

echo "Submitting to Apple's notary service (this usually takes a few minutes)..."
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
echo "Ready: $DMG"
