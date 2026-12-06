#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DIST_DIR="$SCRIPT_DIR/dist"
BUILD_DIR="$SCRIPT_DIR/build"
VERSION="1.0.0"

echo "==> [1/6] Building ClipShare.app (Release)..."
xcodebuild \
  -project "$SCRIPT_DIR/ClipShareMac.xcodeproj" \
  -scheme ClipShareMac \
  -configuration Release \
  -derivedDataPath "$BUILD_DIR" \
  build

APP_PRODUCT="$BUILD_DIR/Build/Products/Release/ClipShare.app"
if [ ! -d "$APP_PRODUCT" ]; then
  echo "ERROR: Built ClipShare.app not found at $APP_PRODUCT"
  exit 1
fi

echo "==> [2/6] Building standalone Uninstall ClipShare.app..."
rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"

UNINSTALL_APP="$DIST_DIR/Uninstall ClipShare.app"
mkdir -p "$UNINSTALL_APP/Contents/MacOS" "$UNINSTALL_APP/Contents/Resources"

cat > "$UNINSTALL_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>UninstallClipShare</string>
	<key>CFBundleIdentifier</key>
	<string>com.clipshare.macos.uninstaller</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>Uninstall ClipShare</string>
	<key>CFBundleDisplayName</key>
	<string>Uninstall ClipShare</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>NSHighResolutionCapable</key>
	<true/>
</dict>
</plist>
PLIST

swiftc -O -parse-as-library \
  -target arm64-apple-macos14.0 \
  "$SCRIPT_DIR/ClipShareUninstaller.swift" \
  "$SCRIPT_DIR/UninstallAppMain.swift" \
  -o "$UNINSTALL_APP/Contents/MacOS/UninstallClipShare"

codesign --force --deep --sign - --timestamp=none "$UNINSTALL_APP"

echo "==> [3/6] Assembling ClipShare.app with bundled extension & uninstaller..."
DIST_APP="$DIST_DIR/ClipShare.app"
cp -R "$APP_PRODUCT" "$DIST_APP"
mkdir -p "$DIST_APP/Contents/Resources/browser-extension"
cp -R "$ROOT_DIR/browser-extension/"* "$DIST_APP/Contents/Resources/browser-extension/"
cp -R "$UNINSTALL_APP" "$DIST_APP/Contents/Resources/Uninstall ClipShare.app"

codesign --force --deep --sign - \
  --entitlements "$SCRIPT_DIR/ClipShareMac.entitlements" \
  --timestamp=none \
  "$DIST_APP"

echo "==> [4/6] Creating ZIP archive..."
(
  cd "$DIST_DIR"
  rm -f "ClipShare-macOS-$VERSION.zip"
  zip -qry "ClipShare-macOS-$VERSION.zip" "ClipShare.app" "Uninstall ClipShare.app"
)

echo "==> [5/6] Creating DMG image (ClipShare.app + Applications + Uninstall ClipShare.app)..."
DMG_STAGING="$(mktemp -d)"
cp -R "$DIST_APP" "$DMG_STAGING/ClipShare.app"
cp -R "$UNINSTALL_APP" "$DMG_STAGING/Uninstall ClipShare.app"
ln -s /Applications "$DMG_STAGING/Applications"
hdiutil create \
  -volname "ClipShare $VERSION" \
  -srcfolder "$DMG_STAGING" \
  -ov -format UDZO \
  "$DIST_DIR/ClipShare-macOS-$VERSION.dmg" >/dev/null
rm -rf "$DMG_STAGING"

echo "==> [6/6] Creating PKG installer..."
PKG_ROOT="$(mktemp -d)"
mkdir -p "$PKG_ROOT/Applications"
cp -R "$DIST_APP" "$PKG_ROOT/Applications/ClipShare.app"

COMPONENT_PKG="$(mktemp -d)/ClipShareComponent.pkg"
pkgbuild \
  --root "$PKG_ROOT" \
  --identifier "com.clipshare.macos.pkg" \
  --version "$VERSION" \
  --install-location "/" \
  "$COMPONENT_PKG" >/dev/null

productbuild \
  --package "$COMPONENT_PKG" \
  "$DIST_DIR/ClipShare-macOS-$VERSION.pkg" >/dev/null

rm -rf "$PKG_ROOT" "$(dirname "$COMPONENT_PKG")"

echo "DONE! Artifacts created in $DIST_DIR:"
ls -lh "$DIST_DIR"
