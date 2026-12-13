#!/usr/bin/env bash
set -euo pipefail

# Polar backend — one-command Docker/GHCR release via git tag:
#   test → create annotated tag vX.Y.Z → push tag to origin (triggers GHCR workflow).
#
#   ./scripts/release.sh [--bump patch|minor|major | --version X.Y.Z] [--yes] [--skip-tests] [--no-publish]

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_common.sh"

ASSUME_YES=0; RUN_TESTS=1; PUBLISH=1
BUMP_KIND="patch"; EXPLICIT_VERSION=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --bump) BUMP_KIND="${2:?--bump requires patch|minor|major}"; shift 2 ;;
    --version) EXPLICIT_VERSION="${2:?--version requires a version}"; shift 2 ;;
    --yes) ASSUME_YES=1; shift ;;
    --skip-tests) RUN_TESTS=0; shift ;;
    --no-publish) PUBLISH=0; shift ;;
    -h|--help) sed -n '3,7p' "$0"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
done

cd "$REPO_ROOT"

if [[ "$PUBLISH" -eq 1 ]]; then
  "$SCRIPT_DIR/release-check.sh"
  [[ -z "$(git status --porcelain)" ]] || die "Working tree is not clean. Commit or stash changes first."
  [[ "$(git rev-parse --abbrev-ref HEAD)" == "main" ]] || die "Releases must be cut from the main branch."
  git fetch origin main --tags --quiet
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || die "main is not in sync with origin/main (pull/push first)."
fi

LAST_TAG="$(git tag --list 'v*' --sort=-v:refname | head -n1)"
CUR_VERSION="${LAST_TAG:-v1.0.0}"

if [[ -n "$EXPLICIT_VERSION" ]]; then
  NEXT_VERSION="${EXPLICIT_VERSION#v}"
else
  NEXT_VERSION="$(bump_semver "$CUR_VERSION" "$BUMP_KIND")"
fi
TAG="v${NEXT_VERSION}"

if git rev-parse "$TAG" >/dev/null 2>&1; then
  die "Tag $TAG already exists."
fi

info "Releasing $APP_NAME backend $CUR_VERSION → $TAG (Docker / GHCR)"
if [[ "$ASSUME_YES" -ne 1 ]]; then
  read -r -p "Proceed with backend release $TAG? [y/N] " ANSWER
  [[ "$ANSWER" =~ ^[Yy]$ ]] || die "Aborted."
fi

if [[ "$RUN_TESTS" -eq 1 && -n "$TEST_CMD" ]]; then
  info "[1/2] Running tests..."
  eval "$TEST_CMD"
else
  info "[1/2] Skipping tests"
fi

if [[ "$PUBLISH" -ne 1 ]]; then
  ok "Dry-run complete. Would tag and push $TAG."
  exit 0
fi

info "[2/2] Tagging $TAG and pushing to origin..."
git tag -a "$TAG" -m "Release $TAG"
git push origin "$TAG"

ok "Tag $TAG pushed. GitHub Actions will build and publish the Docker image to GHCR."
