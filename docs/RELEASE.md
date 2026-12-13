# Polar — Release & Deployment Guide

Polar follows the **Helvet Standard Command Grammar** (`Makefile` + `scripts/helvet.conf`). Run `make` at the repo root to see all available commands.

---

## Quick Reference

```bash
make test                         # Run backend test suite
make dev                          # Run local FastAPI backend
make dev-ios                      # Regenerate Xcode project and open in Xcode
make install                      # Build & install Mac Catalyst app to /Applications/Polar.app

make release-check                # Preflight check for backend Docker/GHCR release
make release BUMP=minor           # Tag & push vX.Y.Z -> triggers GHCR Docker build
make release-dry                  # Dry-run backend release without tagging

make release-ios-check            # Preflight check for TestFlight / App Store Connect
make release-ios                  # Bump build, archive, upload to TestFlight, commit & push
make release-ios BUMP=minor       # Also bump MARKETING_VERSION (e.g. 1.0 -> 1.1.0)
make release-ios-dry              # Archive & export IPA locally into dist/ without uploading
```

---

## 1. One-Time Studio Setup (App Store Connect API Key)

All Helvet apps share a single App Store Connect credentials file at **`~/.appstoreconnect/helvet.env`** (with optional per-app override `~/.appstoreconnect/polar.env`):

1. Create an **App Store Connect API Key** (Role: *App Manager*) at [App Store Connect → Integrations → API](https://appstoreconnect.apple.com/access/integrations/api).
2. Download `AuthKey_<KEY_ID>.p8` to `~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8` and lock permissions:
   ```bash
   mkdir -p ~/.appstoreconnect/private_keys
   chmod 600 ~/.appstoreconnect/private_keys/AuthKey_*.p8
   ```
3. Create `~/.appstoreconnect/helvet.env`:
   ```bash
   ASC_KEY_ID=YOUR_KEY_ID
   ASC_ISSUER_ID=YOUR_ISSUER_ID
   ```
4. Verify everything is ready:
   ```bash
   make release-ios-check
   ```

> **Note:** Ensure the app record for bundle ID `ch.minguely.polar` (team `7Q735N778K`) exists in App Store Connect before your first upload.

---

## 2. Backend Release (Docker / GHCR)

Backend images are built automatically by [`.github/workflows/docker-publish.yml`](../.github/workflows/docker-publish.yml) on pushes to `main` and on `v*` git tags.

```bash
make release-check
make release BUMP=patch           # or BUMP=minor | BUMP=major | VERSION=1.2.0
```

This runs pytest, creates an annotated git tag `vX.Y.Z`, and pushes it to `origin` so GitHub Actions builds and publishes the Docker image to GHCR. Then pull and restart the container on your server / Synology NAS.

> **Tip:** When a release includes API changes needed by the iOS app, run `make release` and deploy the backend **before** submitting the iOS update.

---

## 3. iOS / iPadOS Release (TestFlight & App Store)

Version (`MARKETING_VERSION`) and build number (`CURRENT_PROJECT_VERSION`) live in [`ios/project.yml`](../ios/project.yml) and are referenced in [`ios/Polar/Info.plist`](../ios/Polar/Info.plist) via `$(MARKETING_VERSION)` / `$(CURRENT_PROJECT_VERSION)`.

### Upload to TestFlight (one command)
```bash
# Keep current version, increment build number (1 -> 2):
make release-ios

# Bump marketing version AND build number:
make release-ios BUMP=minor       # or VERSION=1.1.0

# Dry-run archive locally into dist/ without uploading or committing:
make release-ios-dry
```

`make release-ios` automatically:
1. Runs `make release-ios-check` and verifies `main` is clean and synced with `origin/main`
2. Runs the test suite (pass `SKIP_TESTS=1` to skip)
3. Bumps `CURRENT_PROJECT_VERSION` (and `MARKETING_VERSION` if `BUMP=`/`VERSION=` is set) in `ios/project.yml` and runs `xcodegen generate` (automatically rolled back on failure)
4. Archives `Polar` (`Release`, `generic/platform=iOS`) and uploads directly to **TestFlight**
5. Commits and pushes the version bump to `main`

### Promote TestFlight Build to App Store
1. In **App Store Connect → Polar → TestFlight**, wait for processing (~5–15 min) and test on device.
2. In **App Store Connect → Polar → Distribution**, attach the processed build to your release version, add **What's New** & **App Review Information**, and click **Submit to App Review**.

### Polar-Specific App Store Review Notes
- **Self-hosted server login:** Provide a temporary demo server URL + API key/credentials in **App Review Information** so Apple reviewers can sign in and test playback.
- **`NSAllowsArbitraryLoads` (`Info.plist`):** Enabled to stream audio from arbitrary podcast RSS hosts and local HTTP servers; mention this in App Review Notes if asked.
- **Export Compliance:** `ITSAppUsesNonExemptEncryption` is set to `false` in `Info.plist`, skipping the manual compliance prompt on each upload.
