#!/bin/bash
# Plays a fake Claude Code session against the running overlay, so you can see every state
# without spending tokens. Click Allow or Deny on the amber row when it appears.
PORT="${CLAUDE_WATCHER_PORT:-47823}"
URL="http://127.0.0.1:$PORT"
S="sim-$(date +%s)"
CWD="$HOME/dev/docstream"

post() { # event json
  curl -s -X POST -H "Expect:" -H "X-Hook-Event: $1" -H "X-Claude-PID: 0" \
    --data-binary "$2" "$URL/event" >/dev/null
}
base() { echo "\"session_id\":\"$S\",\"cwd\":\"$CWD\",\"hook_event_name\":\"$1\""; }

curl -s "$URL/health" >/dev/null || { echo "Claude Watcher isn't running."; exit 1; }

echo "working…"
post UserPromptSubmit "{$(base UserPromptSubmit),\"prompt\":\"refactor consumer\"}"
sleep 1
post PreToolUse "{$(base PreToolUse),\"tool_name\":\"Read\",\"tool_use_id\":\"t1\",\"tool_input\":{\"file_path\":\"$CWD/consumer.py\"}}"
sleep 1
post PostToolUse "{$(base PostToolUse),\"tool_name\":\"TodoWrite\",\"tool_use_id\":\"t2\",\"tool_input\":{\"todos\":[{\"status\":\"completed\"},{\"status\":\"completed\"},{\"status\":\"in_progress\"},{\"status\":\"pending\"}]}}"
post PreToolUse "{$(base PreToolUse),\"tool_name\":\"Edit\",\"tool_use_id\":\"t3\",\"tool_input\":{\"file_path\":\"$CWD/consumer.py\"}}"
sleep 2

echo "subagent…"
post PreToolUse "{$(base PreToolUse),\"tool_name\":\"Task\",\"tool_use_id\":\"t4\",\"tool_input\":{\"subagent_type\":\"test-writer\",\"description\":\"write tests\"}}"
sleep 2

echo "permission (click Allow or Deny in the overlay, or wait 30s)…"
post PreToolUse "{$(base PreToolUse),\"tool_name\":\"Bash\",\"tool_use_id\":\"t5\",\"tool_input\":{\"command\":\"npm test\"}}"
RESP=$(curl -s --max-time 40 -X POST -H "Expect:" -H "X-Hook-Event: PermissionRequest" -H "X-Claude-PID: 0" \
  --data-binary "{$(base PermissionRequest),\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"npm test\"}}" "$URL/permission")
echo "  overlay answered: ${RESP:-<no answer, handed back to VS Code>}"
post PostToolUse "{$(base PostToolUse),\"tool_name\":\"Bash\",\"tool_use_id\":\"t5\",\"tool_input\":{\"command\":\"npm test\"}}"
sleep 2

echo "subagent done…"
post PostToolUse "{$(base PostToolUse),\"tool_name\":\"Task\",\"tool_use_id\":\"t4\",\"tool_input\":{}}"
sleep 2

echo "finished (bell rings)…"
post Stop "{$(base Stop),\"last_assistant_message\":\"Refactor done, all tests pass.\"}"
echo "Click the green row to clear it (or focus a VS Code window named docstream)."
