#!/usr/bin/env python3
"""Stage or apply capture-only Codex and Antigravity hooks; never install the app."""
import argparse
import copy
import datetime
import json
import os
from pathlib import Path
import shlex
import shutil
import tempfile

ROOT = Path(__file__).resolve().parents[1]
BRIDGE = ROOT / "hooks/hook.sh"
CODEX_EVENTS = ("SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest",
                "PostToolUse", "Stop", "SubagentStart", "SubagentStop")
AGY_EVENTS = ("SessionStart", "PreInvocation", "PreToolUse", "PostToolUse",
              "PostInvocation", "Stop")


def handler(source, event, home):
    command = shlex.join([str(BRIDGE), "--source", source, "--log-only",
                          "--log-dir", str(home / ".claude-watcher/captures"), event])
    return {"type": "command", "command": command, "timeout": 10}


def owned(value, source):
    try:
        words = shlex.split(value.get("command", ""))
        return (words[0] == str(BRIDGE) and "--log-only" in words
                and words[words.index("--source") + 1] == source)
    except (ValueError, IndexError):
        return False


def configure_codex(original, home):
    cfg = copy.deepcopy(original)
    hooks = cfg.setdefault("hooks", {})
    if not isinstance(hooks, dict):
        raise ValueError("Codex hooks must be an object")
    for event in CODEX_EVENTS:
        entries = hooks.setdefault(event, [])
        if not isinstance(entries, list):
            raise ValueError("Codex %s must be an array" % event)
        kept = []
        for entry in entries:
            if not isinstance(entry, dict) or not isinstance(entry.get("hooks"), list):
                raise ValueError("Unrecognized Codex hook entry; refusing to replace it")
            remaining = [h for h in entry["hooks"] if not owned(h, "codex")]
            if remaining or not entry["hooks"]:
                kept.append({**entry, "hooks": remaining})
        entry = {"hooks": [handler("codex", event, home)]}
        if event in ("PreToolUse", "PostToolUse", "PermissionRequest"):
            entry["matcher"] = "*"
        hooks[event] = kept + [entry]
    return cfg


def configure_antigravity(original, home):
    cfg = copy.deepcopy(original)
    group = cfg.get("claude-watcher")
    if group is not None:
        if not isinstance(group, dict):
            raise ValueError("Existing claude-watcher group is not an object")
        for event, entries in group.items():
            if event == "enabled":
                continue
            if event not in AGY_EVENTS or not isinstance(entries, list):
                raise ValueError("Existing claude-watcher group has unfamiliar configuration")
            for entry in entries:
                handlers = entry.get("hooks", [entry])
                if not all(owned(h, "antigravity") for h in handlers):
                    raise ValueError("Existing claude-watcher group belongs to another configuration")
    group = {}
    for event in AGY_EVENTS:
        item = handler("antigravity", event, home)
        group[event] = ([{"matcher": "*", "hooks": [item]}]
                        if event in ("PreToolUse", "PostToolUse") else [item])
    cfg["claude-watcher"] = group
    return cfg


def load(path):
    if not path.exists():
        return {}
    cfg = json.loads(path.read_text())
    if not isinstance(cfg, dict):
        raise ValueError("%s must contain an object" % path)
    return cfg


def save(path, cfg, backup=False):
    path.parent.mkdir(parents=True, exist_ok=True)
    if backup and path.exists():
        stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S-%f")
        backup_path = path.with_name(path.name + ".watcher-backup-" + stamp)
        shutil.copy2(path, backup_path)
        print("Backup:", backup_path)
    fd, temporary = tempfile.mkstemp(prefix=path.name + ".", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w") as stream:
            json.dump(cfg, stream, indent=2)
            stream.write("\n")
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true", help="merge into global hook files")
    parser.add_argument("--home", type=Path, default=Path.home())
    parser.add_argument("--output-dir", type=Path, default=ROOT / ".build/hook-step0")
    args = parser.parse_args()
    home = args.home.expanduser().resolve()
    codex = home / ".codex/hooks.json"
    agy = home / ".gemini/config/hooks.json"
    # Validate both existing documents before writing either.
    plans = [(codex, configure_codex(load(codex), home), "codex-hooks.json"),
             (agy, configure_antigravity(load(agy), home), "antigravity-hooks.json")]
    for target, cfg, name in plans:
        path = target if args.apply else args.output_dir / name
        save(path, cfg, backup=args.apply)
        print(("Configured: " if args.apply else "Staged: ") + str(path))
    if args.apply:
        print("Capture only. Restart Codex and agy; review hooks via /hooks.")
    else:
        print("No global configuration changed. Apply with: python3 scripts/setup_hook_capture.py --apply")


if __name__ == "__main__":
    main()
