#!/bin/sh
# Builds the app and wraps it in a drag-to-Applications disk image in .build/dist/.
set -eu
cd "$(dirname "$0")/.."

if [ -n "${NOTARY_PROFILE:-}" ] && [ -z "${SIGN_IDENTITY:-}" ]; then
    echo "Set SIGN_IDENTITY before requesting notarization." >&2
    exit 1
fi
PREVIEW=0 ./scripts/build-app.sh
rm -rf .build/dist
mkdir -p .build/dist/image
ditto ".build/app/Project Purge.app" ".build/dist/image/Project Purge.app"
ln -s /Applications .build/dist/image/Applications
hdiutil create -quiet -volname "Project Purge" -srcfolder .build/dist/image -format UDZO .build/dist/ProjectPurge.dmg
rm -rf .build/dist/image
if [ -n "${NOTARY_PROFILE:-}" ]; then
    dmg=.build/dist/ProjectPurge.dmg
    codesign --timestamp --sign "$SIGN_IDENTITY" "$dmg"
    xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
fi
echo "Built .build/dist/ProjectPurge.dmg"
