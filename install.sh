#!/bin/bash
# Builds Claude Watcher, installs it to ~/Applications, adds the Claude Code hooks,
# and starts it now and at every login.
set -euo pipefail
cd "$(dirname "$0")"

APP="$HOME/Applications/Claude Watcher.app"
DATA="$HOME/.claude-watcher"
LABEL="com.chetanchandane.claudewatcher"
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"

if ! command -v swift >/dev/null 2>&1; then
  echo "Swift not found. Run: xcode-select --install   then re-run ./install.sh"
  exit 1
fi

echo "1/5 Building (release)…"
swift build -c release

echo "2/5 Installing app to $APP"
pkill -x ClaudeWatcher 2>/dev/null || true
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/ClaudeWatcher" "$APP/Contents/MacOS/ClaudeWatcher"
cp "Resources/Info.plist" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null 2>&1 || echo "  (ad-hoc signing skipped)"

echo "3/5 Installing hook to $DATA"
mkdir -p "$DATA"
cp hooks/hook.sh "$DATA/hook.sh"
cp hooks/bridge.py "$DATA/bridge.py"
chmod +x "$DATA/hook.sh"
touch "$DATA/DEBUG"   # logs raw hook payloads to $DATA/events.log; delete DEBUG to stop

echo "4/5 Adding Claude Code hooks"
python3 scripts/configure_hooks.py install

echo "5/5 Starting at login"
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/usr/bin/open</string><string>-g</string><string>-a</string><string>$APP</string></array>
  <key>RunAtLoad</key><true/>
</dict>
</plist>
PLIST
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$AGENT"

echo ""
echo "Done. Claude Watcher is running (top-right of your screen)."
echo "  - Allow Accessibility when macOS asks (needed to match VS Code windows)."
echo "  - Allow notifications when asked."
echo "  - Restart any open Claude Code sessions so they pick up the hooks."
echo "  - Try it without Claude:  ./scripts/simulate.sh"
