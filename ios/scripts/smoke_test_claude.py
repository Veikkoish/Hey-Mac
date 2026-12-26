#!/usr/bin/env python3
"""Smoke-test Anthropic Messages API with Haiku 5.5 using ios/.env."""

from __future__ import annotations

import json
import os
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENV_PATH = ROOT / ".env"
MODEL = "claude-haiku-5-5"
API_URL = "https://api.anthropic.com/v1/messages"


def load_env(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    if not path.exists():
        return values
    for raw in path.read_text().splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, _, value = line.partition("=")
        value = value.strip().strip('"').strip("'")
        values[key.strip()] = value
    return values


def main() -> int:
    env = load_env(ENV_PATH)
    api_key = env.get("ANTHROPIC_API_KEY") or os.environ.get("ANTHROPIC_API_KEY", "")
    if not api_key:
        print(f"FAIL: no ANTHROPIC_API_KEY. Put it in {ENV_PATH}", file=sys.stderr)
        print("  cp .env.example .env   # then edit .env", file=sys.stderr)
        return 1

    body = {
        "model": MODEL,
        "max_tokens": 64,
        "thinking": {"type": "disabled"},
        "messages": [
            {
                "role": "user",
                "content": "Reply with exactly: hey mac ok",
            }
        ],
    }
    request = urllib.request.Request(
        API_URL,
        data=json.dumps(body).encode(),
        method="POST",
        headers={
            "content-type": "application/json",
            "x-api-key": api_key,
            "anthropic-version": "2023-06-01",
        },
    )

    print(f"POST {API_URL}")
    print(f"model={MODEL}")
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            payload = json.loads(response.read().decode())
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode(errors="replace")
        print(f"FAIL: HTTP {exc.code}")
        print(detail)
        return 1
    except Exception as exc:  # noqa: BLE001
        print(f"FAIL: {exc}", file=sys.stderr)
        return 1

    texts = [
        block.get("text", "")
        for block in payload.get("content", [])
        if block.get("type") == "text"
    ]
    reply = " ".join(texts).strip()
    if not reply:
        print("FAIL: empty response")
        print(json.dumps(payload, indent=2))
        return 1

    print(f"OK: {reply}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
