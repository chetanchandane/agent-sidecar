#!/usr/bin/env python3
"""Add or remove Claude Watcher hooks in ~/.claude/settings.json.

Leaves every other setting and hook untouched, and writes a backup first.
Usage: configure_hooks.py install | uninstall
"""
import json
import os
import shutil
import sys
import time

MARK = ".claude-watcher/hook.sh"
HOOK = os.path.expanduser("~/.claude-watcher/hook.sh")
SETTINGS = os.path.expanduser("~/.claude/settings.json")

# event -> (matcher or None, timeout seconds)
EVENTS = {
    "UserPromptSubmit": (None, 5),
    "PreToolUse": ("*", 5),
    "PostToolUse": ("*", 5),
    "PermissionRequest": ("*", 45),
    "Notification": (None, 5),
    "Stop": (None, 5),
    "SubagentStop": (None, 5),
    "SessionEnd": (None, 5),
}


def load():
    if not os.path.exists(SETTINGS):
        return {}
    with open(SETTINGS) as f:
        text = f.read().strip()
    return json.loads(text) if text else {}


def save(cfg):
    os.makedirs(os.path.dirname(SETTINGS), exist_ok=True)
    if os.path.exists(SETTINGS):
        backup = f"{SETTINGS}.watcher-backup-{int(time.time())}"
        shutil.copy2(SETTINGS, backup)
        print(f"  backup: {backup}")
    tmp = SETTINGS + ".tmp"
    with open(tmp, "w") as f:
        json.dump(cfg, f, indent=2)
        f.write("\n")
    os.replace(tmp, SETTINGS)


def strip(cfg):
    hooks = cfg.get("hooks", {})
    for event in list(hooks.keys()):
        kept = []
        for entry in hooks[event]:
            cmds = entry.get("hooks", [])
            remaining = [h for h in cmds if MARK not in h.get("command", "")]
            if remaining:
                entry["hooks"] = remaining
                kept.append(entry)
        if kept:
            hooks[event] = kept
        else:
            del hooks[event]
    if "hooks" in cfg and not cfg["hooks"]:
        del cfg["hooks"]
    return cfg


def install():
    cfg = strip(load())
    hooks = cfg.setdefault("hooks", {})
    for event, (matcher, timeout) in EVENTS.items():
        entry = {"hooks": [{"type": "command", "command": f'"{HOOK}" {event}', "timeout": timeout}]}
        if matcher is not None:
            entry = {"matcher": matcher, **entry}
        hooks.setdefault(event, []).append(entry)
    save(cfg)
    print(f"  hooks added to {SETTINGS}")


def uninstall():
    save(strip(load()))
    print(f"  hooks removed from {SETTINGS}")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "install":
        install()
    elif cmd == "uninstall":
        uninstall()
    else:
        sys.exit("usage: configure_hooks.py install | uninstall")
