#!/bin/bash
# Quick launcher for the expression tester.
# Must NOT use /usr/bin/python3: its Tk 8.5.9 renders a blank canvas on
# modern macOS. .venv is built from Homebrew python@3.11 + python-tk@3.11.

set -e
cd "$(dirname "$0")"

if [ ! -x .venv/bin/python ]; then
  /opt/homebrew/opt/python@3.11/bin/python3.11 -m venv .venv
  .venv/bin/pip install -q Pillow
fi

exec .venv/bin/python expression_tester.py
