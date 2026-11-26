#!/bin/bash
# Backward compatible: hook.sh EVENT defaults to Claude Code.
# Step 0: hook.sh --source codex|antigravity --log-only EVENT
exec python3 "$(dirname "$0")/bridge.py" "$@"
