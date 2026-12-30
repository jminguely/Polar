#!/usr/bin/env bash
set -euo pipefail

# Helvet macOS — one-command direct release (Developer ID + Notarized DMG + Sparkle 2 appcast):
#   test → Visual QA gate → bump version & build → universal archive → Developer ID export →
#   notarize → ZIP + DMG → Sparkle appcast ($APPCAST_ASSET) → git tag → GitHub Release in $RELEASE_REPO.
#
#   ./scripts/release-mac.sh [options]
#   Options:
#     --bump patch|minor|major        bump MARKETING_VERSION (default: patch)
#     --version X.Y.Z                 set explicit MARKETING_VERSION
#     --notes "text" | --notes-file   override auto-generated release notes
#     --yes                           skip the confirmation prompt
#     --skip-tests                    skip running TEST_CMD
#     --skip-qa                       skip Visual QA gate (`./scripts/qa.sh --fast`)
#     --no-publish                    build, sign & notarize into dist/ without tagging/uploading

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

EXPLICIT_VERSION=""; BUMP_KIND=""; NOTES=""; NOTES_FILE=""; ASSUME_YES=0; RUN_TESTS=1; RUN_QA=1; PUBLISH=1

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) EXPLICIT_VERSION="${2:?--version requires a version}"; shift 2 ;;
    --bump) BUMP_KIND="${2:?--bump requires patch|minor|major}"; shift 2 ;;
    --notes) NOTES="${2:?--notes requires text}"; shift 2 ;;
    --notes-file) NOTES_FILE="${2:?--notes-file requires a path}"; shift 2 ;;
    --yes) ASSUME_YES=1; shift ;;
    --skip-tests) RUN_TESTS=0; shift ;;
    --skip-qa) RUN_QA=0; shift ;;
    --no-publish) PUBLISH=0; shift ;;
    -h|--help) sed -n '4,16p' "$0"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
done

if [[ -n "$EXPLICIT_VERSION" && -n "$BUMP_KIND" ]]; then
  die "Cannot combine --version and --bump."
fi
if [[ -n "$BUMP_KIND" ]]; then
  case "$BUMP_KIND" in
    patch|minor|major) ;;
    *) die "Invalid bump kind: $BUMP_KIND (expected patch, minor, or major)" ;;
  esac
fi

cd "$REPO_ROOT"
SCHEME="${MAC_SCHEME:-$APP_NAME}"

ARCHIVE_DEST="generic/platform=macOS"
if [[ "${MAC_IS_CATALYST:-0}" == "1" ]]; then
  ARCHIVE_DEST="generic/platform=macOS,variant=Mac Catalyst"
fi

# --- 1. Preflight ------------------------------------------------------------------------------
if [[ "$PUBLISH" -eq 1 ]]; then
  "$SCRIPT_DIR/release-mac-check.sh"
  [[ -z "$(git status --porcelain)" ]] || die "Working tree is not clean. Commit or stash changes first."
  [[ "$(git rev-parse --abbrev-ref HEAD)" == "main" ]] || die "Releases must be cut from the main branch."
  git fetch origin main --quiet
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || die "main is not in sync with origin/main (pull/push first)."
else
  command -v xcodegen >/dev/null || die "xcodegen not found"
  command -v xcodebuild >/dev/null || die "xcodebuild not found"
  ensure_sparkle_tools
fi

run_pre_build_hook

TEAM_ID="$(read_team_id)"
[[ -n "$TEAM_ID" ]] || die "DEVELOPMENT_TEAM missing (set it in project.yml or Config/Local.xcconfig)"
DEV_ID="$(find_developer_id)"
[[ -n "$DEV_ID" ]] || die "No Developer ID Application certificate found"
resolve_notary_auth || die "notarytool credentials unavailable (configure keychain profile '$NOTARY_PROFILE' or ~/.appstoreconnect/helvet.env)"
info "Notary auth: $NOTARY_AUTH_LABEL"

# --- 2. Version --------------------------------------------------------------------------------
CUR_VERSION="$(project_setting MARKETING_VERSION)"
CUR_BUILD="$(project_setting CURRENT_PROJECT_VERSION)"
[[ -n "$CUR_VERSION" && -n "$CUR_BUILD" ]] || die "Could not read MARKETING_VERSION / CURRENT_PROJECT_VERSION from $IOS_DIR/project.yml"

if [[ -n "$EXPLICIT_VERSION" ]]; then
  VERSION="${EXPLICIT_VERSION#v}"
elif [[ -n "$BUMP_KIND" ]]; then
  VERSION="$(bump_semver "$CUR_VERSION" "$BUMP_KIND")"
else
  VERSION="$(bump_semver "$CUR_VERSION" patch)"
fi
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "Version must look like 1.2.3 (got '$VERSION')"
BUILD=$((CUR_BUILD + 1))
LOCAL_TAG="macos-v$VERSION"
RELEASE_TAG="${RELEASE_TAG_PREFIX}${VERSION}"
git rev-parse "$LOCAL_TAG" >/dev/null 2>&1 && die "Local tag $LOCAL_TAG already exists."

info "Releasing $APP_NAME macOS $CUR_VERSION ($CUR_BUILD) → $VERSION ($BUILD)"
info "  Source tag:  $LOCAL_TAG"
info "  Destination: $ARCHIVE_DEST"
info "  Release:     $RELEASE_REPO @ $RELEASE_TAG"
info "  Appcast:     $RELEASE_REPO @ $APPCAST_TAG/$APPCAST_ASSET"

# --- 3. Release notes --------------------------------------------------------------------------
DIST="$REPO_ROOT/dist/$VERSION"
rm -rf "$DIST"; mkdir -p "$DIST"
NOTES_PATH="$DIST/release-notes.md"
if [[ -n "$NOTES_FILE" ]]; then
  cp "$NOTES_FILE" "$NOTES_PATH"
elif [[ -n "$NOTES" ]]; then
  printf '%s\n' "$NOTES" > "$NOTES_PATH"
else
  LAST_TAG="$(git describe --tags --abbrev=0 --match 'macos-v*' 2>/dev/null || true)"
  RANGE="${LAST_TAG:+$LAST_TAG..}HEAD"
  git log "$RANGE" --no-merges --pretty='- %s' | grep -v -E '^- (chore|docs|ci|test)(\(|:)' > "$NOTES_PATH" || true
  [[ -s "$NOTES_PATH" ]] || echo "- Bug fixes and improvements" > "$NOTES_PATH"
fi
echo
echo "Release notes for $VERSION:"; sed 's/^/    /' "$NOTES_PATH"; echo
if [[ "$ASSUME_YES" -ne 1 ]]; then
  read -r -p "Proceed with macOS release $VERSION ($BUILD)? [y/N] " ANSWER
  [[ "$ANSWER" =~ ^[Yy]$ ]] || die "Aborted."
fi

# --- 4. Tests & Visual QA Gate -----------------------------------------------------------------
if [[ "$RUN_TESTS" -eq 1 && -n "$TEST_CMD" ]]; then
  info "[1/8] Running tests ($TEST_CMD)..."
  eval "$TEST_CMD"
else
  info "[1/8] Skipping tests"
fi

if [[ "$RUN_QA" -eq 1 && -x "$SCRIPT_DIR/qa.sh" ]]; then
  info "[1b/8] Running Helvet Visual QA gate (pass SKIP_QA=1 to skip)..."
  "$SCRIPT_DIR/qa.sh" --fast
else
  info "[1b/8] Skipping Visual QA gate"
fi

# --- 5. Bump version & archive universal -------------------------------------------------------
info "[2/8] Bumping version in $IOS_DIR/project.yml..."
PROJECT_YML_BAK="$DIST/.project.yml.bak"
cp "$PROJECT_YML" "$PROJECT_YML_BAK"
restore_project_yml() {
  if [[ -f "$PROJECT_YML_BAK" ]]; then
    cp "$PROJECT_YML_BAK" "$PROJECT_YML"
    rm -f "$PROJECT_YML_BAK"
    (cd "$IOS_ROOT" && xcodegen generate >/dev/null 2>&1) || true
  fi
}
trap restore_project_yml EXIT

sed -i '' -E "s/^([[:space:]]*MARKETING_VERSION:).*/\1 \"$VERSION\"/" "$PROJECT_YML"
sed -i '' -E "s/^([[:space:]]*CURRENT_PROJECT_VERSION:).*/\1 \"$BUILD\"/" "$PROJECT_YML"
(cd "$IOS_ROOT" && xcodegen generate >/dev/null)

ARCHIVE_PATH="$DIST/$MAC_PRODUCT_NAME.xcarchive"
EXPORT_DIR="$DIST/export"
EXPORT_PLIST="$DIST/ExportOptions.plist"
BUILD_LOG="$DIST/build.log"

cat > "$EXPORT_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>developer-id</string>
    <key>signingStyle</key>
    <string>automatic</string>
    <key>teamID</key>
    <string>${TEAM_ID}</string>
</dict>
</plist>
EOF

info "[3/8] Archiving universal Release (arm64 + x86_64) & exporting Developer ID app..."
if ! xcodebuild \
  -project "$IOS_ROOT/$IOS_PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -destination "$ARCHIVE_DEST" \
  -derivedDataPath "$DERIVED_DATA" \
  -archivePath "$ARCHIVE_PATH" \
  -allowProvisioningUpdates \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  ENABLE_HARDENED_RUNTIME=YES \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  OTHER_CODE_SIGN_FLAGS="--timestamp" \
  archive >"$BUILD_LOG" 2>&1; then
  grep -E "error:|ARCHIVE FAILED" "$BUILD_LOG" | tail -n 40 >&2 || tail -n 40 "$BUILD_LOG" >&2
  die "Archive failed (log: $BUILD_LOG)"
fi

EXPORT_LOG="$DIST/export.log"
if ! xcodebuild \
  -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportPath "$EXPORT_DIR" \
  -exportOptionsPlist "$EXPORT_PLIST" \
  -allowProvisioningUpdates >"$EXPORT_LOG" 2>&1; then
  grep -E "error:|EXPORT FAILED" "$EXPORT_LOG" | tail -n 40 >&2 || tail -n 40 "$EXPORT_LOG" >&2
  die "Export failed (log: $EXPORT_LOG). Ensure Developer ID signing profiles are available in Xcode."
fi

APP="$EXPORT_DIR/${MAC_PRODUCT_NAME}.app"
[[ -d "$APP" ]] || die "Exported app not found at $APP"
STAGED_APP="$DIST/${MAC_PRODUCT_NAME}.app"
ditto "$APP" "$STAGED_APP"
rm -rf "$EXPORT_DIR"

codesign --verify --deep --strict --verbose=1 "$STAGED_APP" 2>&1 | tail -n 2
ARCH_OUT="$(lipo -archs "$STAGED_APP/Contents/MacOS/${MAC_PRODUCT_NAME}")"
grep -q "arm64" <<<"$ARCH_OUT" && grep -q "x86_64" <<<"$ARCH_OUT" \
  || die "Binary is not universal (got: $ARCH_OUT)"
ok "Verified Developer ID signature & universal binary ($ARCH_OUT)"

notarize_file() {
  local target="$1"
  local out status sub_id
  out="$(xcrun notarytool submit "$target" "${NOTARY_AUTH_ARGS[@]}" --wait --output-format json)"
  status="$(python3 -c 'import json,sys; print(json.load(sys.stdin).get("status",""))' <<<"$out")"
  sub_id="$(python3 -c 'import json,sys; print(json.load(sys.stdin).get("id",""))' <<<"$out")"
  if [[ "$status" != "Accepted" ]]; then
    warn "Notarization failed for $(basename "$target") (status: ${status:-unknown}, id: ${sub_id:-none})"
    [[ -n "$sub_id" ]] && xcrun notarytool log "$sub_id" "${NOTARY_AUTH_ARGS[@]}" >&2 || true
    die "Notarization rejected."
  fi
  ok "Notarized $(basename "$target") (id: $sub_id)"
}

# --- 6. Notarize app, build ZIP ----------------------------------------------------------------
ZIP="$DIST/${MAC_PRODUCT_NAME}-${VERSION}.zip"
DMG="$DIST/${MAC_PRODUCT_NAME}-${VERSION}.dmg"

info "[4/8] Notarizing app (this takes a few minutes)..."
ditto -c -k --keepParent "$STAGED_APP" "$DIST/notarize-upload.zip"
notarize_file "$DIST/notarize-upload.zip"
rm -f "$DIST/notarize-upload.zip"
xcrun stapler staple "$STAGED_APP"
ditto -c -k --keepParent "$STAGED_APP" "$ZIP"

# --- 7. DMG ------------------------------------------------------------------------------------
info "[5/8] Building DMG..."
STAGE_DMG="$DIST/dmg-root"
mkdir -p "$STAGE_DMG"
ditto "$STAGED_APP" "$STAGE_DMG/${MAC_PRODUCT_NAME}.app"
ln -s /Applications "$STAGE_DMG/Applications"
hdiutil create -volname "$APP_NAME $VERSION" -srcfolder "$STAGE_DMG" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE_DMG"
codesign --force --sign "$DEV_ID" --timestamp "$DMG"

info "[6/8] Notarizing DMG..."
notarize_file "$DMG"
xcrun stapler staple "$DMG"

# --- 8. Sparkle signature + appcast ------------------------------------------------------------
info "[7/8] Signing update archive & updating $APPCAST_ASSET..."
SIGN_OUT="$("$SPARKLE_BIN/sign_update" --account "$SPARKLE_ACCOUNT" "$ZIP")"
ED_SIG="$(sed -nE 's/.*sparkle:edSignature="([^"]+)".*/\1/p' <<<"$SIGN_OUT")"
LENGTH="$(stat -f%z "$ZIP")"
[[ -n "$ED_SIG" ]] || die "Could not obtain EdDSA signature: $SIGN_OUT"

MIN_MACOS="$(project_setting MACOSX_DEPLOYMENT_TARGET)"
APPCAST="$DIST/$APPCAST_ASSET"
gh release download "$APPCAST_TAG" --repo "$RELEASE_REPO" --pattern "$APPCAST_ASSET" --dir "$DIST" --clobber >/dev/null 2>&1 \
  || info "  (no previous $APPCAST_ASSET found — creating a new one)"
python3 "$SCRIPT_DIR/update_appcast.py" \
  --appcast "$APPCAST" \
  --title "$APP_NAME" \
  --version "$VERSION" \
  --build "$BUILD" \
  --min-os "${MIN_MACOS:-14.0}" \
  --url "https://github.com/$RELEASE_REPO/releases/download/$RELEASE_TAG/${MAC_PRODUCT_NAME}-${VERSION}.zip" \
  --signature "$ED_SIG" \
  --length "$LENGTH" \
  --notes-file "$NOTES_PATH"

if [[ "$PUBLISH" -ne 1 ]]; then
  restore_project_yml
  ok "Built (not published). Artifacts in $DIST"
  exit 0
fi
rm -f "$PROJECT_YML_BAK"

# --- 9. Publish --------------------------------------------------------------------------------
info "[8/8] Tagging and publishing GitHub Release $RELEASE_TAG..."
git add "$PROJECT_YML"
git commit -m "chore(release): macOS $VERSION ($BUILD)"
git tag -a "$LOCAL_TAG" -m "$APP_NAME macOS $VERSION"
git push origin main "$LOCAL_TAG"

gh release create "$RELEASE_TAG" "$DMG" "$ZIP" \
  --repo "$RELEASE_REPO" \
  --title "$APP_NAME $VERSION" \
  --notes-file "$NOTES_PATH" \
  --latest=false

if gh release view "$APPCAST_TAG" --repo "$RELEASE_REPO" >/dev/null 2>&1; then
  gh release upload "$APPCAST_TAG" "$APPCAST" --repo "$RELEASE_REPO" --clobber
else
  gh release create "$APPCAST_TAG" "$APPCAST" \
    --repo "$RELEASE_REPO" \
    --title "Sparkle Appcasts" \
    --notes "Rolling Sparkle 2 appcast feeds for Helvet macOS apps." \
    --prerelease \
    --latest=false
fi

ok "Released $APP_NAME $VERSION — Sparkle feed updated at:"
echo "  https://github.com/$RELEASE_REPO/releases/tag/$RELEASE_TAG"
echo "  https://github.com/$RELEASE_REPO/releases/download/$APPCAST_TAG/$APPCAST_ASSET"
