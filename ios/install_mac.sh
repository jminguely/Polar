#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

if command -v xcodegen >/dev/null 2>&1; then
    echo "→ Generating Xcode project from project.yml..."
    xcodegen generate >/dev/null
fi

BUILD_DIR="$SCRIPT_DIR/.build-mac"
echo "→ Building Polarr for macOS (Mac Catalyst, Release)..."
xcodebuild \
    -project "$SCRIPT_DIR/Polarr.xcodeproj" \
    -scheme Polarr \
    -destination "platform=macOS,arch=arm64,variant=Mac Catalyst" \
    -configuration Release \
    -derivedDataPath "$BUILD_DIR" \
    build | tail -n 20

APP_PATH="$BUILD_DIR/Build/Products/Release-maccatalyst/Polarr.app"
DEST_PATH="/Applications/Polarr.app"

if [ ! -d "$APP_PATH" ]; then
    echo "✗ Built app not found at $APP_PATH"
    exit 1
fi

echo "→ Installing to $DEST_PATH..."
rm -rf "$DEST_PATH"
cp -R "$APP_PATH" "$DEST_PATH"
rm -rf "$BUILD_DIR"

echo "✓ Polarr installed at $DEST_PATH"
echo "→ Launching Polarr..."
open "$DEST_PATH"
