# Agent Sidecar

**Stop checking terminals to see whether your AI agent needs you.**

Agent Sidecar is a lightweight, native macOS floating overlay that tracks your coding agents in real time—so you never miss a finished task or leave an agent waiting for approval.

<p align="center">
  <img src="docs/demo.gif" alt="Overlay showing agents working, a permission request with Allow and Deny, then a finished task" width="800">
  <br>
  <sub>Blue while working, amber when an agent needs you, green when it's done.</sub>
</p>

> **Note:** the app and its files still use the earlier name, *Claude Watcher* (for example `~/Applications/Claude Watcher.app` and `~/.claude-watcher/`). They'll be renamed in a future release.

## Features

- **Status at a glance:** **Blue** (working), **Amber** (needs attention or asked a question), **Green** (done).
- **Inline approvals (Claude Code):** Approve or deny tool permission requests directly from the overlay, or wait 30s for it to hand back to your editor/CLI.
- **Live progress & subagents:** Shows the active tool/command, task progress (`done/total` from `TodoWrite`), and nested child rows for subagents.
- **Click to focus:** Click any session row (or system notification) to jump straight to its matching **VS Code** or **Cursor** window, or dismiss finished sessions. Focusing the editor window also auto-clears finished rows.
- **Sound & notifications:** Audible alerts and macOS notifications when an agent needs input or finishes (auto-suppressed if you're already looking at that window), with a one-click mute toggle.
- **Zero token overhead:** Powered entirely by local CLI hooks and a loopback listener (`127.0.0.1:47823`)—no extra API calls or tokens consumed.

> **Supported agents:** **Claude Code** is the primary integration (full status, subagents, and inline approvals). **Codex** and **Antigravity** status tracking is available experimentally (approvals stay in their own CLI).

## Quick Start

**Requirements:** macOS 13+, Swift 5.9+ (Xcode Command Line Tools), Python 3, and Claude Code.

1. **Install Xcode Command Line Tools** (if you don't already have `swift`):
   ```bash
   xcode-select --install
   ```
2. **Build and install:**
   ```bash
   ./install.sh
   ```
   This compiles a release binary to `~/Applications/Claude Watcher.app`, installs hook scripts to `~/.claude-watcher/`, registers hooks in `~/.claude/settings.json` (with a backup), and configures a LaunchAgent to start automatically at login.
3. **Grant permissions & restart sessions:**
   Allow **Accessibility** (required to match and focus VS Code / Cursor window titles) and **Notifications** when prompted. Restart any open Claude Code sessions so they load the new hooks.

### Preview without running an agent

Replay a simulated session (tool use, task progress, subagent, permission prompt, and completion) against the running overlay:

```bash
./scripts/simulate.sh
```

## Overlay Controls

| Action | Result |
| :--- | :--- |
| **Click `✓` / `✕` on an amber row** | Approve or deny a pending Claude Code permission request |
| **Click a session row** | Focus the matching VS Code / Cursor window (and clear the row if `done`) |
| **Drag anywhere** | Reposition the overlay on screen |
| **Double-click header** | Snap the overlay back to the top-right corner |
| **Click bell icon** | Mute or unmute sound and notifications |
| **Click `−` (or click collapsed pill)** | Collapse to a compact status pill / expand back to full panel |
| **Right-click header** | Quit Claude Watcher |

## Optional: Codex & Antigravity Tracking (Experimental)

To track **Codex** (`~/.codex/hooks.json`) and **Antigravity** (`~/.gemini/config/hooks.json`) sessions alongside Claude Code:

```bash
python3 scripts/setup_hook_capture.py --apply
```

- **Preview first:** Run without `--apply` to stage the generated configs in `.build/hook-step0/` without touching your global files.
- **Keep this repository checkout in place:** The registered capture hooks point to `hooks/hook.sh` in this folder.
- **Activate:** Restart both CLIs, review/trust the hooks in Codex via `/hooks`, verify Antigravity's hooks, and start a fresh session. Only new events are displayed.

## Troubleshooting & Notes

- **Debug logging:** `install.sh` enables raw payload logging to `~/.claude-watcher/events.log` (auto-rotated at 5 MB). To disable it:
  ```bash
  rm -f ~/.claude-watcher/DEBUG
  ```
- **Capture logs & privacy:** Codex and Antigravity events are logged to `~/.claude-watcher/captures/*.jsonl`. Hook logs may contain prompts, commands, and file contents.
- **Window switching stops working after reinstall:** Re-signing the app invalidates macOS Accessibility trust. Open **System Settings → Privacy & Security → Accessibility**, remove **Claude Watcher**, and toggle it back on.
- **Custom port:** Set `CLAUDE_WATCHER_PORT` (default `47823`) if needed by your hook environment.

## Uninstall

```bash
./uninstall.sh
```

This stops the app, removes the LaunchAgent, moves `~/Applications/Claude Watcher.app` to the Trash, and cleanly strips Agent Sidecar hooks from `~/.claude/settings.json`. Logs in `~/.claude-watcher/` and any optional Codex/Antigravity capture hooks are left intact for you to remove if desired.
