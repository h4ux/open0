#!/usr/bin/env bash
# Fetches the pinned Tailcat source, builds its XCFramework (Go -> C archive for
# macOS + iOS + simulator) and generates the iOS Xcode project.
# Requires: Xcode (with iOS SDK), Go (brew install go), XcodeGen (brew install xcodegen).
set -euo pipefail

TAILCAT_REPO="https://github.com/tailscale/tailcat"
TAILCAT_COMMIT="1fde7741650034bd33085d2856b74188d9edf178"   # 2026-12-01

cd "$(dirname "$0")/.."
ROOT="$(pwd)"

# Block commits that contain personal or network data.
git config core.hooksPath .githooks

command -v go >/dev/null || { echo "Go is required: brew install go"; exit 1; }
command -v xcodebuild >/dev/null || { echo "Xcode is required (with the iOS platform installed)"; exit 1; }

if [ ! -d vendor/tailcat/.git ]; then
  mkdir -p vendor
  git clone "$TAILCAT_REPO" vendor/tailcat
fi
git -C vendor/tailcat fetch -q origin
git -C vendor/tailcat checkout -q "$TAILCAT_COMMIT"

# Tailcat's go.mod asks for a newer Go than Homebrew may have; let Go fetch it.
export GOTOOLCHAIN=auto
# Keep the builder's home path out of the shipped binary.
export GOFLAGS="${GOFLAGS:-} -trimpath"
echo "==> Building CTailcat.xcframework (takes a few minutes the first time)"
make -C vendor/tailcat/swift xcframework

if command -v xcodegen >/dev/null; then
  echo "==> Generating Apps/Porthole.xcodeproj (Open0: Mac menu bar app + iPhone/iPad app)"
  (cd Apps && xcodegen generate)
else
  echo "!! XcodeGen not found: brew install xcodegen && (cd Apps && xcodegen generate)"
fi

echo
echo "Done. Next:"
echo "  open Apps/Porthole.xcodeproj"
echo "    • scheme PortholeMac → run: the menu bar app (or: swift run -c release open0-host)"
echo "    • scheme PortholeiOS → run on your iPhone/iPad (set your Team first)"
