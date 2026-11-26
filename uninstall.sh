#!/bin/bash
# Removes Claude Watcher: hooks, app, login item. Leaves ~/.claude-watcher/events.log for you to delete.
set -uo pipefail
cd "$(dirname "$0")"
LABEL="com.chetanchandane.claudewatcher"

python3 scripts/configure_hooks.py uninstall
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
mv "$HOME/Library/LaunchAgents/$LABEL.plist" "/tmp/$LABEL.plist.removed" 2>/dev/null || true
pkill -x ClaudeWatcher 2>/dev/null || true
mv "$HOME/Applications/Claude Watcher.app" "$HOME/.Trash/" 2>/dev/null || true
echo "Claude Watcher removed. The app was moved to the Trash."
