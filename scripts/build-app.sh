#!/bin/sh
# Builds "Project Purge.app" into .build/app/ from the ProjectPurgeApp target.
# UNIVERSAL=1 builds for Apple Silicon and Intel (needs full Xcode).
# Set SIGN_IDENTITY for Developer ID signing. PREVIEW=1 keeps the standard build intact.
set -eu
cd "$(dirname "$0")/.."

# The latest tag, so a source build is not told to "update" to what it already has.
VERSION="${VERSION:-$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null | sed 's/^v//')}"
VERSION="${VERSION:-0.1.0}"
set -- -c release
[ -z "${UNIVERSAL:-}" ] || set -- "$@" --arch arm64 --arch x86_64
swift build "$@" --product ProjectPurgeApp
BIN="$(swift build "$@" --show-bin-path)/ProjectPurgeApp"

APP=".build/app/Project Purge.app"
if [ "${PREVIEW:-}" = 1 ]; then APP=".build/preview/Project Purge.app"; fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ProjectPurgeApp"
cp assets/AppIcon.icns "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>io.github.davin-x.projectpurge</string>
    <key>CFBundleName</key><string>Project Purge</string>
    <key>CFBundleDisplayName</key><string>Project Purge</string>
    <key>CFBundleExecutable</key><string>ProjectPurgeApp</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

if [ -n "${SIGN_IDENTITY:-}" ]; then
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
else
    codesign --force --sign - "$APP"
fi
codesign --verify "$APP"
echo "Built $APP"
