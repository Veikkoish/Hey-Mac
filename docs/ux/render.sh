#!/usr/bin/env bash
# Export mockups.html to companion.jpg and desk.jpg with headless Chrome.
set -euo pipefail
cd "$(dirname "$0")"
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
shot() { "$chrome" --headless=new --user-data-dir="$work/profile-$1" --allow-file-access-from-files --hide-scrollbars \
  --window-size="$2" --screenshot="$work/$1.png" "file://${PWD// /%20}/mockups.html#$1" 2>/dev/null
  sips -s format jpeg -s formatOptions 75 "$work/$1.png" --out "$1.jpg" >/dev/null; }
shot companion "${COMPANION_SIZE:-3010,3740}"
shot desk "${DESK_SIZE:-2620,4960}"
