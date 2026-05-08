#!/bin/zsh

set -euo pipefail

ROOT_DIR="${0:A:h}"
APP_NAME="PeakFit Studio"
BUILD_DIR="$ROOT_DIR/build"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/$APP_NAME.app"
DMG_PATH="$DIST_DIR/$APP_NAME.dmg"
EXECUTABLE="PeakFitStudio"
ICON_SOURCE_PNG="$ROOT_DIR/../icon_example.png"
ICON_SVG="$ROOT_DIR/Resources/AppIcon.svg"
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
ICON_MASTER_PNG="$BUILD_DIR/AppIcon-1024.png"
ICON_FILE="$APP_DIR/Contents/Resources/AppIcon.icns"
EXECUTABLE_BUILD_DIR="$BUILD_DIR/executables"
MODULE_CACHE_DIR="$BUILD_DIR/ModuleCache"
DMG_ROOT="$BUILD_DIR/dmg-root"

rm -rf "$APP_DIR" "$DMG_ROOT" "$EXECUTABLE_BUILD_DIR"
mkdir -p \
  "$BUILD_DIR" \
  "$EXECUTABLE_BUILD_DIR" \
  "$MODULE_CACHE_DIR" \
  "$APP_DIR/Contents/MacOS" \
  "$APP_DIR/Contents/Resources"

if [[ -f "$ICON_SOURCE_PNG" || -f "$ICON_SVG" ]]; then
  rm -rf "$ICONSET_DIR" "$ICON_MASTER_PNG"
  mkdir -p "$ICONSET_DIR"
  if [[ -f "$ICON_SOURCE_PNG" ]]; then
    sips -z 1024 1024 "$ICON_SOURCE_PNG" --out "$ICON_MASTER_PNG" >/dev/null
  else
    qlmanage -t -s 1024 -o "$BUILD_DIR" "$ICON_SVG" >/dev/null 2>&1
    mv "$BUILD_DIR/AppIcon.svg.png" "$ICON_MASTER_PNG"
  fi
  sips -z 16 16 "$ICON_MASTER_PNG" --out "$ICONSET_DIR/icon_16x16.png" >/dev/null
  sips -z 32 32 "$ICON_MASTER_PNG" --out "$ICONSET_DIR/icon_16x16@2x.png" >/dev/null
  sips -z 32 32 "$ICON_MASTER_PNG" --out "$ICONSET_DIR/icon_32x32.png" >/dev/null
  sips -z 64 64 "$ICON_MASTER_PNG" --out "$ICONSET_DIR/icon_32x32@2x.png" >/dev/null
  sips -z 128 128 "$ICON_MASTER_PNG" --out "$ICONSET_DIR/icon_128x128.png" >/dev/null
  sips -z 256 256 "$ICON_MASTER_PNG" --out "$ICONSET_DIR/icon_128x128@2x.png" >/dev/null
  sips -z 256 256 "$ICON_MASTER_PNG" --out "$ICONSET_DIR/icon_256x256.png" >/dev/null
  sips -z 512 512 "$ICON_MASTER_PNG" --out "$ICONSET_DIR/icon_256x256@2x.png" >/dev/null
  sips -z 512 512 "$ICON_MASTER_PNG" --out "$ICONSET_DIR/icon_512x512.png" >/dev/null
  sips -z 1024 1024 "$ICON_MASTER_PNG" --out "$ICONSET_DIR/icon_512x512@2x.png" >/dev/null
  iconutil -c icns "$ICONSET_DIR" -o "$ICON_FILE"
fi

build_arch() {
  local arch="$1"
  xcrun swiftc \
    -O \
    -parse-as-library \
    -target "$arch-apple-macosx14.0" \
    -module-cache-path "$MODULE_CACHE_DIR" \
    -framework SwiftUI \
    -framework AppKit \
    "$ROOT_DIR/Sources/PeakFitStudio/main.swift" \
    -o "$EXECUTABLE_BUILD_DIR/$EXECUTABLE-$arch"
}

build_arch arm64
build_arch x86_64

lipo -create \
  "$EXECUTABLE_BUILD_DIR/$EXECUTABLE-arm64" \
  "$EXECUTABLE_BUILD_DIR/$EXECUTABLE-x86_64" \
  -output "$APP_DIR/Contents/MacOS/$EXECUTABLE"

cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>PeakFitStudio</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>local.peakfit.studio</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>PeakFit Studio</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP_DIR" >/dev/null

mkdir -p "$DMG_ROOT"
ditto "$APP_DIR" "$DMG_ROOT/$APP_NAME.app"
ln -s /Applications "$DMG_ROOT/Applications"
hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$DMG_ROOT" \
  -ov \
  -format UDZO \
  "$DMG_PATH" >/dev/null

echo "Built $APP_DIR"
echo "Built $DMG_PATH"
