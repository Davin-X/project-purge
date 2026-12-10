#!/bin/sh
# Builds "Project Purge.app" into .build/app/ from the ProjectPurgeApp target.
# shortcut: ad-hoc signed, host architecture only; needs a Developer ID and notarization to share it.
set -eu
cd "$(dirname "$0")/.."

VERSION="${VERSION:-0.1.0}"
swift build -c release --product ProjectPurgeApp
BIN="$(swift build -c release --show-bin-path)/ProjectPurgeApp"

APP=".build/app/Project Purge.app"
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

# For "Check for Updates": where this build came from. plutil handles any characters in the path.
plutil -insert SourceFolder -string "$PWD" "$APP/Contents/Info.plist"
plutil -insert SourceCommit -string "$(git rev-parse HEAD 2>/dev/null || true)" "$APP/Contents/Info.plist"

codesign --force --sign - "$APP"
codesign --verify "$APP"
echo "Built $APP"
