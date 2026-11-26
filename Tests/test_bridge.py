import concurrent.futures
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]


def module(name, relative):
    spec = importlib.util.spec_from_file_location(name, ROOT / relative)
    value = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(value)
    return value


bridge = module("bridge", "hooks/bridge.py")
setup = module("setup_capture", "scripts/setup_hook_capture.py")


class BridgeTests(unittest.TestCase):
    def test_capture_all_sources_exact_input_and_no_decisions(self):
        with tempfile.TemporaryDirectory() as temporary:
            for source in bridge.SOURCES:
                raw = b'{"session_id":"same-id", "tool_input":{"command":["echo","ok"]}}\n'
                result = subprocess.run(
                    [str(ROOT / "hooks/hook.sh"), "--source", source, "--log-only",
                     "--log-dir", temporary, "PermissionRequest"], input=raw,
                    capture_output=True, check=True)
                self.assertEqual(result.stdout, b"")
                record = json.loads((Path(temporary) / (source + ".jsonl")).read_text())
                self.assertEqual(record["source"], source)
                self.assertEqual(record["raw_stdin"], raw.decode())
                self.assertEqual(record["raw_json"], json.loads(raw))
                self.assertEqual(os.stat(Path(temporary) / (source + ".jsonl")).st_mode & 0o777, 0o600)

    def test_log_only_never_forwards(self):
        with tempfile.TemporaryDirectory() as temporary:
            argv = ["bridge", "PermissionRequest", "--log-only", "--log-dir", temporary]
            with patch.object(sys, "argv", argv), patch.object(sys, "stdin", io.TextIOWrapper(io.BytesIO(b'{}'))), \
                    patch.object(bridge, "process_tree", return_value=[]), \
                    patch.object(bridge, "forward_claude") as forward:
                bridge.main()
                forward.assert_not_called()

    def test_concurrent_capture_and_malformed_json(self):
        with tempfile.TemporaryDirectory() as temporary:
            def write(i):
                bridge.capture("antigravity", "PreToolUse", str(i).encode(), Path(temporary), [], 0, None)
            with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
                list(pool.map(write, range(40)))
            path = Path(temporary) / "antigravity.jsonl"
            records = [json.loads(line) for line in path.read_text().splitlines()]
            self.assertEqual({r["raw_json"] for r in records}, set(range(40)))
            bridge.capture("antigravity", "Stop", b'not json', Path(temporary), [], 0, None)
            self.assertIsNotNone(json.loads(path.read_text().splitlines()[-1])["parse_error"])

    def test_parent_tree_host_identity(self):
        tree = [{"pid": 10, "executable": "/bin/bash"},
                {"pid": 20, "executable": "/opt/bin/codex"},
                {"pid": 30, "executable": "/Applications/iTerm.app/Contents/MacOS/iTerm2"}]
        pid, host = bridge.identify(tree, "codex")
        self.assertEqual(pid, 20)
        self.assertEqual(host["pid"], 30)
        self.assertEqual(host["app_path"], "/Applications/iTerm.app")
        self.assertEqual(bridge.identify([], "codex"), (0, None))

    def test_legacy_claude_request_and_permission_response(self):
        answer = b'{"hookSpecificOutput":{"decision":{"behavior":"deny"}}}'
        class Response(io.BytesIO):
            pass
        class Opener:
            def open(self, request, timeout):
                self.request, self.timeout = request, timeout
                return Response(answer)
        opener = Opener()
        output = io.TextIOWrapper(io.BytesIO())
        with patch.object(bridge.urllib.request, "build_opener", return_value=opener), \
                patch.object(sys, "stdout", output):
            bridge.forward_claude("PermissionRequest", b'{"session_id":"abc"}', 42)
            self.assertEqual(output.buffer.getvalue(), answer)
        self.assertTrue(opener.request.full_url.endswith('/permission'))
        self.assertEqual(opener.request.data, b'{"session_id":"abc"}')
        self.assertEqual(opener.request.get_header('X-claude-pid'), '42')


class SetupTests(unittest.TestCase):
    def test_merge_idempotent_and_preserve_unrelated_hooks(self):
        home = Path('/tmp/home with spaces')
        existing = {"hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [
            {"type": "command", "command": "echo untouched"}]}]}, "other": True}
        cfg = setup.configure_codex(existing, home)
        self.assertEqual(cfg, setup.configure_codex(cfg, home))
        self.assertEqual(cfg['hooks']['PreToolUse'][0], existing['hooks']['PreToolUse'][0])
        self.assertEqual(set(cfg['hooks']), set(setup.CODEX_EVENTS))
        self.assertTrue(cfg['other'])
        self.assertNotIn('Stop', existing['hooks'])
        other = {'other-rule': {'Stop': [{'command': 'echo keep'}]}}
        agy = setup.configure_antigravity(other, home)
        self.assertEqual(agy, setup.configure_antigravity(agy, home))
        self.assertEqual(agy['other-rule'], other['other-rule'])
        group = agy['claude-watcher']
        self.assertNotIn('PermissionRequest', group)
        self.assertIn('hooks', group['PreToolUse'][0])
        self.assertIn('command', group['SessionStart'][0])

    def test_refuse_named_rule_collision(self):
        with self.assertRaises(ValueError):
            setup.configure_antigravity({'claude-watcher': {'Stop': [{'command': 'echo user'}]}}, Path('/tmp'))

    def test_apply_to_temporary_home_backups(self):
        with tempfile.TemporaryDirectory() as temporary:
            home = Path(temporary)
            target = home / '.codex/hooks.json'
            target.parent.mkdir()
            original = '{"hooks":{},"keep":true}\n'
            target.write_text(original)
            subprocess.run([sys.executable, str(ROOT / 'scripts/setup_hook_capture.py'),
                            '--apply', '--home', temporary], check=True, capture_output=True)
            self.assertTrue(json.loads(target.read_text())['keep'])
            backups = list(target.parent.glob('*.watcher-backup-*'))
            self.assertEqual(len(backups), 1)
            self.assertEqual(backups[0].read_text(), original)
            self.assertIn('claude-watcher', json.loads((home / '.gemini/config/hooks.json').read_text()))


if __name__ == '__main__':
    unittest.main()
