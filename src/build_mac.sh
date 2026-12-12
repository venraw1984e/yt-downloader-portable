#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_DIR="$ROOT_DIR/YT Downloader.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
BUILD_TMP="$SCRIPT_DIR/.build_tmp"

rm -rf "$BUILD_TMP"
mkdir -p "$BUILD_TMP" "$MACOS_DIR" "$RESOURCES_DIR/bin" "$ROOT_DIR/bin"

echo "[1/4] Generating app icon..."
swiftc "$SCRIPT_DIR/make_icon.swift" -o "$BUILD_TMP/make_icon"
"$BUILD_TMP/make_icon" "$BUILD_TMP/AppIcon.iconset"
iconutil -c icns "$BUILD_TMP/AppIcon.iconset" -o "$RESOURCES_DIR/AppIcon.icns"

echo "[2/4] Compiling Universal Binary (arm64 + x86_64)..."
SDK_PATH="$(xcrun --show-sdk-path)"
swiftc -O -sdk "$SDK_PATH" -target arm64-apple-macosx12.0 "$SCRIPT_DIR/main.swift" -o "$BUILD_TMP/YTDownloader-arm64"
swiftc -O -sdk "$SDK_PATH" -target x86_64-apple-macosx15.0 "$SCRIPT_DIR/main.swift" -o "$BUILD_TMP/YTDownloader-x86_64"
lipo -create -output "$MACOS_DIR/YTDownloader" "$BUILD_TMP/YTDownloader-arm64" "$BUILD_TMP/YTDownloader-x86_64"
chmod +x "$MACOS_DIR/YTDownloader"

echo "[3/4] Writing Info.plist..."
cat > "$CONTENTS_DIR/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>id</string>
    <key>CFBundleExecutable</key>
    <string>YTDownloader</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>local.putra.yt-downloader</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>YT Downloader</string>
    <key>CFBundleDisplayName</key>
    <string>YT Downloader</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>12.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

echo "[4/4] Ad-hoc signing app bundle..."
codesign --force --deep --sign - "$APP_DIR"

rm -rf "$BUILD_TMP"
echo "Done: $APP_DIR"
file "$MACOS_DIR/YTDownloader"
