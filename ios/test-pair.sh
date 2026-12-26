#!/usr/bin/env bash
# Pair a desk and a companion on two simulators: pairing, key sharing, messages,
# a phone that is away for a while, and unpairing. Directly over Bonjour by default.
# MODE=relay goes through a relay on this Mac, with a mock push and an outage.
# ADDRESS=<this Mac's Wi-Fi address> uses that instead of localhost, as real phones do.
# Needs Node 22. DESK and PHONE pick simulators by UDID or name. No keys or live services.
set -euo pipefail
cd "$(dirname "$0")"

find_device() {
    xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = [d for group in json.load(sys.stdin)["devices"].values() for d in group]
wanted = sys.argv[1]
# A name, a UDID, or any simulator of that model.
found = [d for d in devices if wanted in (d["udid"], d["name"])] or [d for d in devices if d["deviceTypeIdentifier"].split(".")[-1].lower() == wanted.replace(" ", "-").lower()]
print(found[0]["udid"] if found else "")' "$1"
}
desk=$(find_device "${DESK:-iPhone Xs}") phone=$(find_device "${PHONE:-iPhone 17}")
[[ -n $desk && -n $phone ]] || { echo "Needs an iPhone Xs and an iPhone 17 simulator, or DESK and PHONE." >&2; exit 1; }
mode="${MODE:-direct}"
port="${PORT:-8797}" address="${ADDRESS:-localhost}"
[[ $address == localhost ]] && host=127.0.0.1 || host=0.0.0.0
work=$(mktemp -d)
derived="${DERIVED_DATA:-$work/build}"
results="${RESULTS:-$work}"
relay=""

start_relay() {
    PORT=$port HOST=$host PUSH=mock DATA_DIR="$work/relay" node ../relay/src/main.mjs >> "$work/relay.log" 2>&1 &
    relay=$!
    for _ in {1..50}; do curl -fs "http://127.0.0.1:$port/healthz" > /dev/null && return; sleep 0.2; done
    echo "The relay didn't start:" >&2; cat "$work/relay.log" >&2; exit 1
}
stop_relay() { [[ -n $relay ]] || return 0; kill "$relay" 2>/dev/null || true; wait "$relay" 2>/dev/null || true; }
trap 'stop_relay; kill $(jobs -p) 2>/dev/null || true' EXIT

mkdir "$work/turns" "$work/relay"
[[ $mode == direct ]] || start_relay
xcrun simctl boot "$desk" 2>/dev/null || true
xcrun simctl boot "$phone" 2>/dev/null || true
# Notification permission can only be asked for once per install.
xcrun simctl uninstall "$phone" Veikko.HeyMac 2>/dev/null || true
xcodebuild build-for-testing -project HeyMac.xcodeproj -scheme HeyMac -destination "id=$desk" -derivedDataPath "$derived" -quiet

export TEST_RUNNER_PAIR_DIR="$work/turns" TEST_RUNNER_PAIR_RELAY="$([[ $mode == direct ]] || echo "http://$address:$port")"
run() {
    rm -rf "$results/$3.xcresult"
    xcodebuild test-without-building -project HeyMac.xcodeproj -scheme HeyMac -destination "id=$1" -derivedDataPath "$derived" \
        -parallel-testing-enabled NO -resultBundlePath "$results/$3.xcresult" "-only-testing:HeyMacUITests/PairingTests/$2" > "$work/$3.log" 2>&1
}
run "$desk" testDesk pair-desk & a=$!
run "$phone" testPhone pair-phone & b=$!

pushed=""
while kill -0 $a 2>/dev/null || kill -0 $b 2>/dev/null; do
    if [[ -f $work/turns/stop-relay && ! -f $work/turns/relay-down ]]; then stop_relay; touch "$work/turns/relay-down"; fi
    if [[ -f $work/turns/start-relay ]]; then rm "$work/turns/start-relay"; start_relay; fi
    if [[ -f $work/turns/background && -z $pushed ]]; then
        # Only pushes made while the companion is closed count.
        for file in $(find "$work/relay/pushes" -name '*.apns' -newer "$work/turns/background" 2>/dev/null | head -1); do
            xcrun simctl push "$phone" "$file"; pushed=$file
        done
    fi
    sleep 0.3
done
status=0
wait $a || status=1
wait $b || status=1
grep -hE "error:|Test Case.*(passed|failed)" "$work"/pair-*.log || true
# Nothing on the relay's disk or in its log may be readable or left over.
if grep -rsqiE "keyboard|alpha|pasta|test-key" "$work/relay" "$work/relay.log"; then echo "The relay stored readable content" >&2; status=1; fi
[[ $mode == direct || -n $pushed ]] || { echo "No push was sent" >&2; status=1; }
[[ $status == 0 ]] && echo "Two phones passed" || echo "Failed. Logs: $work" >&2
exit $status
