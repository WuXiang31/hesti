#!/bin/bash
# Builds Photo Tidy (Release) and packs it into a .dmg for friends to try.
#
#   cd macos && ./scripts/make-dmg.sh
#
# The app is only ad-hoc signed (no paid Apple Developer account), so the first time it's
# opened macOS will block it; the .dmg window says how to allow it.
set -euo pipefail

cd "$(dirname "$0")/.."
VERSION=$(sed -n 's/.*CFBundleShortVersionString: *"\(.*\)".*/\1/p' project.yml | head -1)
OUT="build/release"
DMG="$OUT/PhotoTidy-$VERSION.dmg"

echo "==> Photo Tidy $VERSION"
mkdir -p "$OUT"
xcodegen --quiet

echo "==> Building (Release, Apple silicon + Intel)…"
xcodebuild -project PhotoTidy.xcodeproj -scheme PhotoTidy -configuration Release \
    -destination "generic/platform=macOS" -derivedDataPath "$OUT/DerivedData" ONLY_ACTIVE_ARCH=NO -quiet build

APP="$OUT/DerivedData/Build/Products/Release/Photo Tidy.app"
codesign --verify --deep "$APP"
echo "    $(du -sh "$APP" | cut -f1) app, $(lipo -archs "$APP/Contents/MacOS/Photo Tidy")"

echo "==> Packing the .dmg…"
if ! command -v create-dmg >/dev/null; then
    echo "Needs create-dmg for the drag-to-install window:  brew install create-dmg" >&2
    exit 1
fi
# Background with the arrow and first-launch hint (design/dmg-background.svg), 1x + 2x.
BACKGROUND="$OUT/dmg-background.tiff"
tiffutil -cathidpicheck design/dmg-background.png design/dmg-background@2x.png -out "$BACKGROUND" 2>/dev/null
STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
rm -f "$DMG"
# Positions match the background: app on the left, Applications on the right of the arrow.
# (The first run asks to let Terminal control Finder: allow it, it lays out the window.)
create-dmg \
    --volname "Photo Tidy" \
    --volicon "$APP/Contents/Resources/AppIcon.icns" \
    --background "$BACKGROUND" \
    --window-pos 200 120 \
    --window-size 660 440 \
    --icon-size 128 \
    --text-size 13 \
    --icon "Photo Tidy.app" 170 200 \
    --hide-extension "Photo Tidy.app" \
    --app-drop-link 490 200 \
    "$DMG" "$STAGE" >/dev/null
rm -rf "$STAGE"

echo "==> Done: macos/$DMG ($(du -h "$DMG" | cut -f1))"
