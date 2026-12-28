#!/bin/bash
# Takes the 6.9-inch App Store pictures in a simulator that it creates and deletes.
set -euo pipefail
cd "$(dirname "$0")"
out="../docs/release/screenshots"; work=$(mktemp -d)
runtime=$(xcrun simctl list runtimes | awk '/^iOS/ {print $NF}' | tail -1)
phone=$(xcrun simctl create "HeyMac Store" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max "$runtime")
keep() { [[ -z "${RESULTS:-}" ]] || cp -R "$work/store.xcresult" "$work/log" "$RESULTS/"; }
trap 'xcrun simctl shutdown "$phone" 2>/dev/null || true; xcrun simctl delete "$phone"; rm -rf "$work"' EXIT
xcrun simctl boot "$phone" && xcrun simctl bootstatus "$phone" > /dev/null
xcrun simctl status_bar "$phone" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularMode active --cellularBars 4
TEST_RUNNER_STORE=1 xcodebuild test -project HeyMac.xcodeproj -scheme HeyMac -destination "id=$phone" \
    -derivedDataPath "${DERIVED_DATA:-$work/build}" -parallel-testing-enabled NO -resultBundlePath "$work/store.xcresult" \
    -only-testing:HeyMacUITests/StoreScreenshots > "$work/log" 2>&1 || { grep -E "error:|failed" "$work/log" | sort -u; keep; exit 1; }
keep
xcrun xcresulttool export attachments --path "$work/store.xcresult" --output-path "$work/shots" > /dev/null
mkdir -p "$out"
python3 - "$work/shots" "$out" <<'P'
import json, re, shutil, sys
source, out = sys.argv[1:]
for test in json.load(open(f"{source}/manifest.json")):
    for shot in test["attachments"]:
        name = re.match(r"(\d [a-z ]+)_", shot["suggestedHumanReadableName"])
        if name: shutil.copy(f"{source}/{shot['exportedFileName']}", f"{out}/{name[1].replace(' ', '-')}.png")
P
sips -r 270 "$out"/*-desk-*.png > /dev/null
ls "$out"
