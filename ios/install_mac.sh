#!/bin/bash
set -euo pipefail

IOS_DIR_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$IOS_DIR_PATH/.." && pwd)"

if [[ -f "$REPO_ROOT/scripts/_common.sh" ]]; then
    # shellcheck disable=SC1091
    source "$REPO_ROOT/scripts/_common.sh"
    load_asc_config
fi

cd "$IOS_DIR_PATH"

if command -v xcodegen >/dev/null 2>&1; then
    echo "→ Generating Xcode project from project.yml..."
    xcodegen generate >/dev/null
fi

PROVISIONING_ARGS=(-allowProvisioningUpdates)
if [[ -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" && -f "${ASC_KEY_PATH:-}" ]]; then
    PROVISIONING_ARGS+=(
        -authenticationKeyPath "$ASC_KEY_PATH"
        -authenticationKeyID "$ASC_KEY_ID"
        -authenticationKeyIssuerID "$ASC_ISSUER_ID"
    )
fi

BUILD_DIR="$IOS_DIR_PATH/.build-mac"
echo "→ Building Polar for macOS (Mac Catalyst, Release)..."
xcodebuild \
    -project "$IOS_DIR_PATH/Polar.xcodeproj" \
    -scheme Polar \
    -destination "platform=macOS,arch=arm64,variant=Mac Catalyst" \
    -configuration Release \
    -derivedDataPath "$BUILD_DIR" \
    "${PROVISIONING_ARGS[@]}" \
    build | tail -n 25

APP_PATH="$BUILD_DIR/Build/Products/Release-maccatalyst/Polar.app"
DEST_PATH="/Applications/Polar.app"

if [ ! -d "$APP_PATH" ]; then
    echo "✗ Built app not found at $APP_PATH"
    exit 1
fi

echo "→ Installing to $DEST_PATH..."
rm -rf "$DEST_PATH"
cp -R "$APP_PATH" "$DEST_PATH"
rm -rf "$BUILD_DIR"

echo "✓ Polar installed at $DEST_PATH"
echo "→ Launching Polar..."
open "$DEST_PATH"
