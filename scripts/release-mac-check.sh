#!/usr/bin/env bash
set -uo pipefail

# Helvet macOS — release preflight. Verifies everything `make release` needs, without changing anything.
#   ./scripts/release-check.sh

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

FAILED=0
check() { # check <label> <command...>
  local label="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$label"; else echo "✗ $label"; FAILED=1; fi
}

echo "$APP_NAME macOS release preflight"
echo

for tool in xcodegen xcodebuild gh python3 hdiutil ditto codesign lipo; do
  check "tool: $tool" command -v "$tool"
done

TEAM_ID="$(read_team_id)"
if [[ -n "$TEAM_ID" ]]; then
  ok "DEVELOPMENT_TEAM configured ($TEAM_ID)"
else
  echo "✗ DEVELOPMENT_TEAM missing. Set it in project.yml or Config/Local.xcconfig."
  FAILED=1
fi

DEV_ID="$(find_developer_id)"
if [[ -n "$DEV_ID" ]]; then
  ok "Developer ID Application certificate found ($DEV_ID)"
else
  echo "✗ No 'Developer ID Application' certificate in your keychain."
  FAILED=1
fi

if resolve_notary_auth; then
  ok "notarytool authenticated via $NOTARY_AUTH_LABEL"
else
  echo "✗ notarytool credentials unavailable (profile '$NOTARY_PROFILE' missing and ASC API key failed). Create profile with:"
  echo "    xcrun notarytool store-credentials $NOTARY_PROFILE --apple-id <you@example.com> --team-id ${TEAM_ID:-<TEAMID>}"
  FAILED=1
fi

ensure_sparkle_tools
PUBKEY_KEYCHAIN="$(sparkle_public_key)"
PUBKEY_PROJECT="$(read_sparkle_project_pubkey)"
if [[ -z "$PUBKEY_KEYCHAIN" ]]; then
  echo "✗ Sparkle EdDSA key not found in Keychain (account '$SPARKLE_ACCOUNT'). Generate it with:"
  echo "    $SPARKLE_BIN/generate_keys --account $SPARKLE_ACCOUNT"
  FAILED=1
elif [[ "$PUBKEY_KEYCHAIN" != "$PUBKEY_PROJECT" ]]; then
  echo "✗ SUPublicEDKey does not match the Keychain key ($SPARKLE_ACCOUNT)."
  echo "    Keychain: $PUBKEY_KEYCHAIN"
  echo "    Project:  ${PUBKEY_PROJECT:-<missing>}"
  FAILED=1
else
  ok "Sparkle EdDSA key matches SUPublicEDKey ($SPARKLE_ACCOUNT)"
fi

if gh auth status >/dev/null 2>&1; then
  ok "gh authenticated"
  VISIBILITY="$(gh repo view "$RELEASE_REPO" --json visibility -q .visibility 2>/dev/null || true)"
  if [[ "$VISIBILITY" == "PUBLIC" ]]; then
    ok "$RELEASE_REPO is public (updates can be downloaded without credentials)"
  else
    echo "✗ $RELEASE_REPO is '${VISIBILITY:-unknown}'. Sparkle needs a PUBLIC repo for appcast & release downloads."
    FAILED=1
  fi
else
  echo "✗ gh is not authenticated (run: gh auth login)"
  FAILED=1
fi

echo
if [[ "$FAILED" -eq 0 ]]; then ok "Ready to release $APP_NAME macOS."; else die "Fix the items above, then re-run."; fi
