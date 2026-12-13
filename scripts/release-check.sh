#!/usr/bin/env bash
set -uo pipefail

# Polar backend — release preflight. Verifies everything `make release` needs.
#   ./scripts/release-check.sh

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

FAILED=0
check() {
  local label="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$label"; else echo "✗ $label"; FAILED=1; fi
}

echo "$APP_NAME backend (Docker / GHCR) release preflight"
echo

check "tool: git" command -v git
check "venv python (.venv/bin/python)" test -x "$REPO_ROOT/.venv/bin/python"
check "pytest available" "$REPO_ROOT/.venv/bin/python" -m pytest --version
check "GitHub workflow (.github/workflows/docker-publish.yml)" test -f "$REPO_ROOT/.github/workflows/docker-publish.yml"

echo
if [[ "$FAILED" -eq 0 ]]; then ok "Ready to release $APP_NAME backend."; else die "Fix the items above, then re-run."; fi
