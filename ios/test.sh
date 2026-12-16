#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
destination="${DESTINATION:-platform=iOS Simulator,name=iPhone Xs,OS=18.6}"
exec xcodebuild -project HeyMac.xcodeproj -scheme HeyMac \
    -destination "$destination" -parallel-testing-enabled NO test "$@"
