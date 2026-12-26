#!/usr/bin/env bash
# Build Hey Mac and open it in a simulator.
#   ./run.sh                 desk, on the iPhone Xs simulator
#   ./run.sh companion       everyday iPhone, on an iPhone 17 simulator
#   ./run.sh desk --keys     also hands over the keys in .env (they end up in that simulator's Keychain)
# SIMULATOR=<name or UDID> picks another device. HEYMAC_DEMO=brain answers without any key.
set -euo pipefail
cd "$(dirname "$0")"

role=desk keys=no
for option in "$@"; do
    case $option in
        desk|companion) role=$option ;;
        --keys) keys=yes ;;
        *) echo "unknown option: $option" >&2; exit 1 ;;
    esac
done
[[ $role == desk ]] && fallback="iPhone Xs" || fallback="iPhone 17"
wanted="${SIMULATOR:-$fallback}"
id=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = [d for group in json.load(sys.stdin)["devices"].values() for d in group]
wanted = sys.argv[1]
# A name, a UDID, or any simulator of that model.
found = [d for d in devices if wanted in (d["udid"], d["name"])] or [d for d in devices if d["deviceTypeIdentifier"].split(".")[-1].lower() == wanted.replace(" ", "-").lower()]
print(found[0]["udid"] if found else "")' "$wanted")
[[ -n $id ]] || { echo "No simulator called $wanted. Add one in Xcode." >&2; exit 1; }

echo "==> Building for $wanted"
settings=(-project HeyMac.xcodeproj -scheme HeyMac -destination "id=$id" -configuration Debug)
xcodebuild "${settings[@]}" -quiet build
products=$(xcodebuild "${settings[@]}" -showBuildSettings 2>/dev/null | awk -F' = ' '/ BUILT_PRODUCTS_DIR = / { print $2; exit }')

# Variables passed to simctl boot would stick to every later launch.
env -u SIMCTL_CHILD_HEYMAC_UI_TEST xcrun simctl boot "$id" 2>/dev/null || true
open -a Simulator
xcrun simctl install "$id" "$products/HeyMac.app"
xcrun simctl terminate "$id" Veikko.HeyMac 2>/dev/null || true

export SIMCTL_CHILD_HEYMAC_DEMO="${HEYMAC_DEMO:-}"
if [[ $keys == yes && -f .env ]]; then
    set +x
    value() { sed -n "s/^$1=//p" .env | tail -1 | sed -e 's/^["'\'']//' -e 's/["'\'']$//'; }
    export SIMCTL_CHILD_HEYMAC_CLAUDE_KEY="$(value ANTHROPIC_API_KEY)"
    export SIMCTL_CHILD_HEYMAC_OPENAI_KEY="$(value OPENAI_API_KEY)"
    export SIMCTL_CHILD_HEYMAC_TAVILY_KEY="$(value TAVILY_API_KEY)"
fi
echo "==> Opening Hey Mac"
xcrun simctl launch "$id" Veikko.HeyMac
