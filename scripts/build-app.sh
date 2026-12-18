#!/bin/sh
# Builds "Project Purge.app" into .build/app/ from the ProjectPurgeApp target,
# with the project-purge command-line tool beside it in Contents/MacOS.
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
swift build "$@" --product project-purge
BIN="$(swift build "$@" --show-bin-path)"

APP=".build/app/Project Purge.app"
if [ "${PREVIEW:-}" = 1 ]; then APP=".build/preview/Project Purge.app"; fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/ProjectPurgeApp" "$BIN/project-purge" "$APP/Contents/MacOS/"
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

# Nested code is signed before the bundle that contains it.
CLI="$APP/Contents/MacOS/project-purge"
if [ -n "${SIGN_IDENTITY:-}" ]; then
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$CLI"
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
else
    codesign --force --sign - "$CLI"
    codesign --force --sign - "$APP"
fi
codesign --verify --deep --strict "$APP"
# Fails the release if the bundled tool cannot start; --help exits 64 (usage).
"$CLI" --help >/dev/null 2>&1 || [ $? -eq 64 ]
echo "Built $APP"
