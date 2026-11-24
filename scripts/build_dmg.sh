#!/usr/bin/env bash
# Builds Latchkee Release DMG installer with auto-incrementing build number.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$DIR"

# 1. Increment the build number
"$DIR/scripts/increment_build_number.sh"

# Read version info
CONFIG="$DIR/scripts/Version.xcconfig"
BUILD_NUMBER=$(grep "CURRENT_PROJECT_VERSION" "$CONFIG" | awk -F'=' '{print $2}' | tr -d '[:space:]')
MARKETING_VERSION=$(grep "MARKETING_VERSION" "$CONFIG" | awk -F'=' '{print $2}' | tr -d '[:space:]')

echo "==> Building Latchkee $MARKETING_VERSION (Build $BUILD_NUMBER)…"

# 2. Build Release binary
xcodebuild -project Latchkee.xcodeproj -scheme Latchkee -configuration Release \
  -derivedDataPath .build/xcode CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGN_ENTITLEMENTS="" build > /dev/null

APP_SOURCE=".build/xcode/Build/Products/Release/Latchkee.app"

# 3. Ensure official Retina AppIcon.icns is in place
if [ -f "concepts/logo/AppIcon.icns" ]; then
    cp "concepts/logo/AppIcon.icns" "$APP_SOURCE/Contents/Resources/AppIcon.icns"
fi

# 4. Ad-hoc sign with runtime hardened options
codesign --force --sign - -o runtime --deep "$APP_SOURCE"

# 5. Stage DMG folder
rm -rf build/dmg build/export/Latchkee.app
mkdir -p build/dmg build/export
cp -R "$APP_SOURCE" build/dmg/
cp -R "$APP_SOURCE" build/export/
ln -s /Applications build/dmg/Applications

# 6. Create DMG disk images
rm -f build/*.dmg
DMG_VERSIONED="build/Latchkee-${MARKETING_VERSION}.dmg"
DMG_CONVENIENCE="build/Latchkee.dmg"

hdiutil create -volname "Latchkee ${MARKETING_VERSION}" -srcfolder build/dmg -fs HFS+ -format UDZO -ov "$DMG_VERSIONED" > /dev/null
cp "$DMG_VERSIONED" "$DMG_CONVENIENCE"

echo "==> Successfully created:"
echo "    - $DMG_VERSIONED (Build $BUILD_NUMBER)"
echo "    - $DMG_CONVENIENCE"
shasum -a 256 "$DMG_VERSIONED"
