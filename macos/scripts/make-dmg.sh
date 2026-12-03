#!/bin/bash
# Builds Photo Tidy (Release) and packs it into a .dmg for friends to try.
#
#   cd macos && ./scripts/make-dmg.sh
#
# The app is only ad-hoc signed (no paid Apple Developer account), so the first time it's
# opened macOS will block it; "How to open.txt" in the .dmg explains how to allow it.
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
STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/How to open · 如何打开.txt" <<'TXT'
Photo Tidy — how to open it the first time
=========================================
1. Drag "Photo Tidy" into the Applications folder.
2. Open it. macOS will say it can't check it for malware: click "Done" (don't move it to the Bin).
3. Open System Settings > Privacy & Security, scroll to the bottom and click "Open Anyway"
   next to Photo Tidy, then enter your password.
After that it opens normally. (This is because the app isn't registered with Apple yet.)
Needs macOS 15 or later.

Photo Tidy — 第一次怎么打开
==========================
1. 把「Photo Tidy」拖进「应用程序」文件夹。
2. 打开它。macOS 会说无法检查它是否含恶意软件：点「完成」（不要移到废纸篓）。
3. 打开「系统设置 > 隐私与安全性」，拉到最下面，在 Photo Tidy 旁边点「仍要打开」，再输入密码。
之后就能正常打开了。（因为这个 app 还没在 Apple 注册开发者。）
需要 macOS 15 或更高版本。
TXT
rm -f "$DMG"
hdiutil create -quiet -volname "Photo Tidy" -srcfolder "$STAGE" -format UDZO -ov "$DMG"
rm -rf "$STAGE"

echo "==> Done: macos/$DMG ($(du -h "$DMG" | cut -f1))"
