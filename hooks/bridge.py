#!/usr/bin/env python3
"""Shared hook bridge. New sources remain capture-only until real payload validation."""
import argparse
import datetime
import fcntl
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import urllib.error
import urllib.request

SOURCES = ("claude", "codex", "antigravity")
CLI_NAMES = {"claude": {"claude", "claude-code"}, "codex": {"codex"},
             "antigravity": {"agy", "antigravity"}}


def process_tree(start_pid):
    """Collect executable names and TTYs, never command arguments or prompt text."""
    result, seen = [], set()
    pid = start_pid
    for _ in range(32):
        if pid <= 1 or pid in seen:
            break
        seen.add(pid)
        try:
            output = subprocess.run(
                ["/bin/ps", "-p", str(pid), "-o", "ppid=,tty=,comm="],
                capture_output=True, text=True, timeout=0.15, check=True).stdout.strip()
            parent, tty, executable = output.split(None, 2)
            result.append({"pid": pid, "ppid": int(parent), "tty": tty,
                           "executable": executable})
            pid = int(parent)
        except (OSError, ValueError, subprocess.SubprocessError):
            break
    return result


def identify(tree, source):
    cli_pid = next((p["pid"] for p in tree
                    if Path(p["executable"]).name in CLI_NAMES[source]), 0)
    host = None
    for process in tree:
        executable = process["executable"]
        marker = ".app/Contents/"
        if marker not in executable:
            continue
        app_path = executable.split(marker, 1)[0] + ".app"
        # Walk out of helper processes to the main process of the same app.
        if host is not None and host["app_path"] != app_path:
            break
        bundle_id = None
        try:
            with open(Path(app_path) / "Contents/Info.plist", "rb") as stream:
                bundle_id = plistlib.load(stream).get("CFBundleIdentifier")
        except (OSError, ValueError, plistlib.InvalidFileException):
            pass
        host = {"pid": process["pid"], "app_path": app_path,
                "bundle_id": bundle_id, "name": Path(app_path).stem}
    return cli_pid, host


def capture(source, event, body, directory, tree, cli_pid, host):
    try:
        payload = json.loads(body)
        parse_error = None
    except (ValueError, UnicodeError) as error:
        payload, parse_error = None, str(error)
    record = {
        "capture_version": 1,
        "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "source": source, "event": event,
        "raw_stdin": body.decode("utf-8", errors="replace"),
        "raw_json": payload, "parse_error": parse_error,
        "bridge_cwd": os.getcwd(), "bridge_pid": os.getpid(),
        "cli_pid": cli_pid, "host_app": host, "parent_processes": tree,
        # Useful for matching individual terminal sessions later; not all environments set these.
        "terminal": {key: os.environ[key] for key in
                     ("TERM_PROGRAM", "TERM_SESSION_ID", "ITERM_SESSION_ID", "TTY")
                     if key in os.environ},
    }
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = directory / (source + ".jsonl")
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    with os.fdopen(fd, "a") as stream:
        fcntl.flock(stream, fcntl.LOCK_EX)
        stream.write(json.dumps(record, ensure_ascii=True) + "\n")
        stream.flush()
        fcntl.flock(stream, fcntl.LOCK_UN)


def forward_claude(event, body, cli_pid):
    port = int(os.environ.get("CLAUDE_WATCHER_PORT", "47823"))
    if not 1 <= port <= 65535:
        raise ValueError("invalid CLAUDE_WATCHER_PORT")
    permission = event == "PermissionRequest"
    request = urllib.request.Request(
        "http://127.0.0.1:%d/%s" % (port, "permission" if permission else "event"),
        data=body, headers={"Content-Type": "application/json", "Expect": "",
                            "X-Hook-Event": event, "X-Claude-PID": str(cli_pid),
                            "X-Cwd": os.getcwd()}, method="POST")
    # Local bridge traffic must not use HTTP_PROXY from the launching shell.
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    try:
        with opener.open(request, timeout=40 if permission else 2) as response:
            answer = response.read()
        if permission:
            sys.stdout.buffer.write(answer)
    except (OSError, urllib.error.URLError):
        pass  # Overlay absent: preserve the CLI's own approval flow.


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("event", nargs="?", default="Unknown")
    parser.add_argument("--source", choices=SOURCES, default="claude")
    parser.add_argument("--log-only", action="store_true")
    parser.add_argument("--log-dir", type=Path,
                        default=Path.home() / ".claude-watcher/captures")
    args = parser.parse_args()
    body = sys.stdin.buffer.read()
    tree = process_tree(os.getppid())
    cli_pid, host = identify(tree, args.source)
    if args.log_only:
        capture(args.source, args.event, body, args.log_dir, tree, cli_pid, host)
    elif args.source == "claude":
        forward_claude(args.event, body, cli_pid)
    else:
        print("claude-watcher: %s requires --log-only until payload validation" % args.source,
              file=sys.stderr)
    # Capture hooks never print JSON, approve, deny, or block a CLI operation.


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print("claude-watcher bridge: %s" % error, file=sys.stderr)
        sys.exit(0)
