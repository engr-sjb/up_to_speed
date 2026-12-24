#!/usr/bin/env bash
# Build script for Up to Speed
# Usage: ./build.sh [debug|release]

set -e

MODE=${1:-debug}
APP_NAME="UpToSpeed"
BUNDLE="$APP_NAME.app"

COLLECTIONS="-collection:network=network -collection:config=config -collection:platform=platform -collection:ui=ui"

if [ "$MODE" = "release" ]; then
    BUILD_FLAGS="-o:speed -no-bounds-check"
else
    BUILD_FLAGS="-debug"
fi

write_plist() {
cat > "$1" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>UpToSpeed</string>
    <key>CFBundleIdentifier</key>
    <string>com.uptospeed.app</string>
    <key>CFBundleName</key>
    <string>Up to Speed</string>
    <key>CFBundleVersion</key>
    <string>1.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSNetworkVolumesUsageDescription</key>
    <string>Up to Speed monitors your network interfaces to find the fastest connection.</string>
</dict>
</plist>
EOF
}

echo "Building $APP_NAME ($MODE)..."
odin build . \
    $COLLECTIONS \
    $BUILD_FLAGS \
    -extra-linker-flags:"-framework AppKit -framework Foundation -framework CoreFoundation -framework SystemConfiguration" \
    -out:$APP_NAME

mkdir -p "$BUNDLE/Contents/MacOS"
mkdir -p "$BUNDLE/Contents/Resources"

cp "$APP_NAME" "$BUNDLE/Contents/MacOS/$APP_NAME"
cp "assets/Info.plist" "$BUNDLE/Contents/Info.plist" 2>/dev/null || write_plist "$BUNDLE/Contents/Info.plist"

echo "Built: $BUNDLE"
