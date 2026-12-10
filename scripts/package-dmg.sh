#!/bin/sh
# Builds the app and wraps it in a drag-to-Applications disk image in .build/dist/.
set -eu
cd "$(dirname "$0")/.."

./scripts/build-app.sh
rm -rf .build/dist
mkdir -p .build/dist/image
ditto ".build/app/Project Purge.app" ".build/dist/image/Project Purge.app"
ln -s /Applications .build/dist/image/Applications
hdiutil create -quiet -volname "Project Purge" -srcfolder .build/dist/image -format UDZO .build/dist/ProjectPurge.dmg
rm -rf .build/dist/image
echo "Built .build/dist/ProjectPurge.dmg"
