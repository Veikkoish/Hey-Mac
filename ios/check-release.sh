#!/usr/bin/env bash
# Builds Release and fails if the app contains a key, a key file or test code.
# Prints file names only, never what matched.
set -euo pipefail
cd "$(dirname "$0")"
out="${DERIVED_DATA:-$(mktemp -d)}"
xcodebuild build -project HeyMac.xcodeproj -scheme HeyMac -configuration Release \
    -destination "${DESTINATION:-generic/platform=iOS Simulator}" -derivedDataPath "$out" CODE_SIGNING_ALLOWED=NO -quiet
app=$(find "$out/Build/Products" -maxdepth 2 -name "HeyMac.app" -path "*Release*" | head -1)
bad=$(find "$app" \( -name "*.env" -o -iname "*secret*" -o -name "*.p8" \) -print)
bad+=$(grep -rlaE 'sk-ant-[A-Za-z0-9]|sk-proj-|tvly-[A-Za-z0-9]|BEGIN PRIVATE KEY|HEYMAC_UI_TEST|HEYMAC_DEMO|api\.pushover\.net' "$app" || true)
# Exact values too, in case a key has an unexpected format.
if [[ -f .env ]]; then
    bad+=$(sed -nE "s/^[A-Za-z_]+=[\"']?([^\"']{12,})[\"']?$/\1/p" .env | grep -rlaFf - "$app" || true)
fi
if [[ -n "$bad" ]]; then echo "Release build contains something it must not:"; echo "$bad"; exit 1; fi
echo "Release build is free of keys and test code"
