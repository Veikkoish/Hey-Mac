#!/usr/bin/env bash
# Checks the app's pairing and encryption: directly between two phones, and through a real local relay.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d); server= direct=
trap 'kill $server $direct 2>/dev/null || true; rm -rf "$work"' EXIT
port="${PEER_CHECK_PORT:-18799}"
start() {
    PORT=$port PUSH=mock DATA_DIR="$work/data" node ../relay/src/main.mjs >>"$work/relay.log" 2>&1 & server=$!
    for _ in $(seq 50); do curl -sf "http://127.0.0.1:$port/healthz" >/dev/null && return; sleep 0.1; done
    cat "$work/relay.log"; exit 1
}
swiftc -module-cache-path "${TMPDIR:-/tmp}/heymac-swift-cache" HeyMac/Config/Brand.swift HeyMac/Config/Vault.swift \
    HeyMac/Peer/*.swift PeerChecks/*.swift -o "$work/check"
# Independent of the relay, so both run at once.
"$work/check" direct >"$work/direct.log" 2>&1 & direct=$!
start
mkfifo "$work/in" "$work/out"
"$work/check" "http://127.0.0.1:$port" "$server" <"$work/in" >"$work/out" & check=$!
exec 3>"$work/in"
while IFS= read -r line; do
    echo "$line"
    if [[ "$line" == RESTART ]]; then start; echo go >&3; fi
done <"$work/out"
wait $check
if ! wait $direct; then cat "$work/direct.log"; exit 1; fi
cat "$work/direct.log"
if grep -rqE "fake-key|Two keyboards|Kitchen|Phone" "$work/data"; then echo "Relay storage contains readable content"; exit 1; fi
echo "Relay stored nothing readable"
