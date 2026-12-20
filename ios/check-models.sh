#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -f "$work/check"; rmdir "$work"' EXIT
swiftc -module-cache-path "${TMPDIR:-/tmp}/heymac-swift-cache" \
    HeyMac/Config/AppConfig.swift HeyMac/Services/TimerChime.swift HeyMac/Models/AssistantCapabilities.swift HeyMac/Models/ReplyText.swift HeyMac/Models/NamedTimers.swift HeyMac/Models/Conversation.swift HeyMac/Models/Places.swift HeyMac/Services/PhoneDelivery.swift \
    OfflineChecks/main.swift -o "$work/check"
"$work/check"
echo "Offline model checks passed"
