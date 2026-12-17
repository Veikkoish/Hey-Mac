#!/usr/bin/env bash
# Build Hey Mac and launch it on the iOS Simulator.
set -euo pipefail
cd "$(dirname "$0")"

SCHEME="HeyMac"
PROJECT="HeyMac.xcodeproj"
BUNDLE_ID="Veikko.HeyMac"
SIMULATOR="iPhone Xs"
OS="18.6"
CONFIGURATION="Debug"
DESTINATION="platform=iOS Simulator,name=${SIMULATOR},OS=${OS}"

echo "==> Generating secrets from .env"
./scripts/generate_secrets.sh

echo "==> Building ${SCHEME} (${CONFIGURATION}) for ${SIMULATOR} / iOS ${OS}"
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -destination "$DESTINATION" \
  -configuration "$CONFIGURATION" \
  -quiet \
  build
echo "    BUILD SUCCEEDED"

# Resolve the .app path from build settings (works with Xcode's DerivedData).
BUILT_PRODUCTS_DIR=$(
  xcodebuild \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -destination "$DESTINATION" \
    -configuration "$CONFIGURATION" \
    -showBuildSettings 2>/dev/null \
    | awk -F' = ' '/^[[:space:]]*BUILT_PRODUCTS_DIR = / { print $2; exit }'
)
APP="${BUILT_PRODUCTS_DIR}/HeyMac.app"

if [[ ! -d "$APP" ]]; then
  echo "error: built app not found at: $APP" >&2
  exit 1
fi

echo "==> Booting simulator: ${SIMULATOR}"
# A scenario passed to simctl boot overrides every later XCTest launch until reboot.
env -u SIMCTL_CHILD_HEYMAC_UI_TEST xcrun simctl boot "$SIMULATOR" 2>/dev/null || true
open -a Simulator

echo "==> Installing $APP"
xcrun simctl install booted "$APP"

echo "==> Launching ${BUNDLE_ID}"
xcrun simctl terminate booted "$BUNDLE_ID" 2>/dev/null || true
xcrun simctl launch booted "$BUNDLE_ID"
