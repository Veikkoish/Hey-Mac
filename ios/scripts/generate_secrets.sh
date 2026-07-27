#!/usr/bin/env bash
# Reads ios/.env and writes HeyMac/Config/Secrets.plist for the app bundle.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENV_FILE="${ROOT}/.env"
OUT_DIR="${ROOT}/HeyMac/Config"
OUT_PLIST="${OUT_DIR}/Secrets.plist"

mkdir -p "$OUT_DIR"

ANTHROPIC_API_KEY=""
OPENAI_API_KEY=""
if [[ -f "$ENV_FILE" ]]; then
  # Export only simple KEY=VALUE lines (ignore comments / blanks).
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
    if [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
      key="${BASH_REMATCH[1]}"
      val="${BASH_REMATCH[2]}"
      # Strip optional surrounding quotes.
      val="${val%\"}"
      val="${val#\"}"
      val="${val%\'}"
      val="${val#\'}"
      case "$key" in
        ANTHROPIC_API_KEY) ANTHROPIC_API_KEY="$val" ;;
        OPENAI_API_KEY) OPENAI_API_KEY="$val" ;;
      esac
    fi
  done < "$ENV_FILE"
fi

python3 - "$OUT_PLIST" "$ANTHROPIC_API_KEY" "$OPENAI_API_KEY" <<'PY'
import plistlib
import sys

out_path, anthropic, openai = sys.argv[1], sys.argv[2], sys.argv[3]
with open(out_path, "wb") as f:
    plistlib.dump(
        {
            "ANTHROPIC_API_KEY": anthropic,
            "OPENAI_API_KEY": openai,
        },
        f,
    )
parts = []
parts.append("anthropic set" if anthropic else "anthropic empty")
parts.append("openai set" if openai else "openai empty")
print(f"Wrote {out_path} ({', '.join(parts)})")
PY
