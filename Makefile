.PHONY: help dev dev-ios test test-e2e qa qa-full sim-seed install clean release-check release release-dry release-ios-check release-ios release-ios-dry release-mac-check release-mac release-macos release-mac-dry

.DEFAULT_GOAL := help

## Print available Helvet commands for Polar
help:
	@echo "Polar — Helvet Standard Commands"
	@echo ""
	@awk '/^## /{doc=substr($$0,4)} /^[a-zA-Z0-9_-]+:/{if(doc){printf "  \033[1m%-20s\033[0m %s\n", substr($$1,1,length($$1)-1), doc; doc=""}}' $(MAKEFILE_LIST)

## Run the local FastAPI backend with hot-reload
dev:
	./run.sh

## Regenerate Xcode project from ios/project.yml and open in Xcode
dev-ios:
	cd ios && xcodegen generate && open Polar.xcodeproj

## Run the backend pytest suite
test:
	.venv/bin/python -m pytest -v tests/

## Run fast Visual QA & UI tour (iPhone Light + Dark) into dist/qa/latest/
qa:
	./scripts/qa.sh --fast $(if $(OPEN),--open)

## Run full Visual QA matrix (iPhone Light/Dark/XXL + iPad + macOS)
qa-full:
	./scripts/qa.sh --full $(if $(OPEN),--open)

## Helvet standard E2E alias (runs full Visual QA matrix)
test-e2e: qa-full

## Boot iPhone Simulator with isolated stress-test seed data for manual inspection
sim-seed:
	./scripts/qa.sh --sim-seed

## Build Release Mac Catalyst app, install to /Applications/Polar.app, and launch
install:
	./ios/install_mac.sh

## Verify prerequisites for a backend (Docker / GHCR) release
release-check:
	./scripts/release-check.sh

## Cut & push a backend release tag to GHCR (BUMP=patch|minor|major or VERSION=1.2.0, YES=1)
release:
	./scripts/release.sh \
		$(if $(VERSION),--version $(VERSION),--bump $(or $(BUMP),patch)) \
		$(if $(YES),--yes) \
		$(if $(SKIP_TESTS),--skip-tests)

## Dry-run backend release without tagging or pushing
release-dry:
	./scripts/release.sh --no-publish --yes \
		$(if $(VERSION),--version $(VERSION),--bump $(or $(BUMP),patch)) \
		$(if $(SKIP_TESTS),--skip-tests)

## Verify App Store Connect API key and prerequisites for iOS TestFlight releases
release-ios-check:
	./scripts/release-ios-check.sh

## Upload a new iOS build to TestFlight (auto-bumps patch + build; optional: BUMP=patch|minor|major|none, VERSION=1.1.0, YES=1, SKIP_TESTS=1, SKIP_QA=1)
release-ios:
	./scripts/release-ios.sh \
		$(if $(VERSION),--version $(VERSION),$(if $(BUMP),--bump $(BUMP))) \
		$(if $(YES),--yes) \
		$(if $(SKIP_TESTS),--skip-tests) \
		$(if $(SKIP_QA),--skip-qa)

## Archive iOS locally into dist/ without uploading to TestFlight or committing
release-ios-dry:
	./scripts/release-ios.sh --no-publish --yes \
		$(if $(VERSION),--version $(VERSION),$(if $(BUMP),--bump $(BUMP))) \
		$(if $(SKIP_TESTS),--skip-tests) \
		$(if $(SKIP_QA),--skip-qa)

## Verify prerequisites for macOS direct release (Developer ID + Notarization + Sparkle)
release-mac-check:
	./scripts/release-mac-check.sh

## Cut & publish a macOS release (Developer ID + Notarized DMG + Sparkle; auto-bumps patch; BUMP=patch|minor|major or VERSION=1.0.1, YES=1, SKIP_TESTS=1, SKIP_QA=1)
release-mac:
	./scripts/release-mac.sh \
		$(if $(VERSION),--version $(VERSION),--bump $(or $(BUMP),patch)) \
		$(if $(YES),--yes) \
		$(if $(SKIP_TESTS),--skip-tests) \
		$(if $(SKIP_QA),--skip-qa)

## Alias for release-mac
release-macos: release-mac

## Dry-run macOS release into dist/ (builds, signs, notarizes & generates appcast without publishing)
release-mac-dry:
	./scripts/release-mac.sh --no-publish --yes \
		$(if $(VERSION),--version $(VERSION),--bump $(or $(BUMP),patch)) \
		$(if $(SKIP_TESTS),--skip-tests) \
		$(if $(SKIP_QA),--skip-qa)

## Clean local build artifacts
clean:
	rm -rf dist ios/DerivedData ios/.build-mac
