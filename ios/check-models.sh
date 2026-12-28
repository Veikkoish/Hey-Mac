#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -f "$work/check"; rmdir "$work"' EXIT
swiftc -module-cache-path "${TMPDIR:-/tmp}/heymac-swift-cache" -default-isolation MainActor -D DEBUG \
    HeyMac/Config/{AppConfig,Brand}.swift HeyMac/Services/{TimerChime,PhoneDelivery}.swift HeyMac/Brain/{Brain,ClaudeBrain}.swift HeyMac/Services/{ClaudeAPIClient,WebSearchService}.swift HeyMac/Peer/PeerProtocol.swift \
    HeyMac/Models/{AssistantCapabilities,ReplyText,NamedTimers,Alarms,NightHours,Correction,AppExpiry,Conversation,Places,Chats}.swift \
    HeyMac/Abilities/*.swift HeyMac/Models/{Persona,ListeningRetry}.swift \
    OfflineChecks/main.swift -o "$work/check"
"$work/check"
echo "Offline model checks passed"
