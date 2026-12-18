"""Unit tests for headless-stream.py progress formatting and non-blocking I/O."""
from __future__ import annotations

from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import unittest


STREAM = (
    Path(__file__).resolve().parents[1]
    / "plugins/rex-workers/skills/rex-workers/headless-stream.py"
)


def run_stream(*args: str, code: int = 0) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(
        [sys.executable, str(STREAM), *args],
        text=True,
        capture_output=True,
        timeout=15,
    )
    if result.returncode != code:
        raise AssertionError(
            f"expected exit {code}, got {result.returncode}\nstdout={result.stdout!r}\nstderr={result.stderr!r}"
        )
    return result


class HeadlessStreamTest(unittest.TestCase):
    def test_claude_stream_json_progress_and_done_osc(self):
        script = "\n".join([
            "import json, sys",
            "events = [",
            "  {'type': 'assistant', 'message': {'content': [{'type': 'tool_use', 'name': 'Read', 'input': {'file_path': 'src/app.py'}}, {'type': 'text', 'text': 'Checking layout'}]}},",
            "  {'type': 'result', 'subtype': 'success', 'is_error': False, 'result': 'All tests passed'},",
            "]",
            "for e in events:",
            "  print(json.dumps(e), flush=True)",
        ])
        res = run_stream("--format", "auto", "--app", "claude:bad;seq\x1b", "--", sys.executable, "-c", script)
        self.assertIn("\033]7501;state=working:app=claude-bad-seq\033\\", res.stdout)
        self.assertIn("\033]7501;state=done:app=claude-bad-seq\033\\", res.stdout)
        self.assertIn("[Read: src/app.py] Checking layout", res.stdout)
        self.assertIn("[result: success: All tests passed]", res.stdout)

    def test_codex_json_after_banner_and_nonzero_exit_error_osc(self):
        script = "\n".join([
            "import json, sys",
            "print('banner warning line', flush=True)",
            "print(json.dumps({'type': 'item.started', 'item': {'type': 'command_execution', 'command': 'pytest -q'}}), flush=True)",
            "print(json.dumps({'type': 'turn.failed', 'error': {'message': 'lint failed'}}), flush=True)",
            "print('stderr diagnostics', file=sys.stderr, flush=True)",
            "sys.exit(7)",
        ])
        res = run_stream("--format", "auto", "--", sys.executable, "-c", script, code=7)
        self.assertIn("\033]7501;state=working:app=" + Path(sys.executable).name + "\033\\", res.stdout)
        self.assertIn("\033]7501;state=error:app=" + Path(sys.executable).name + "\033\\", res.stdout)
        self.assertIn("banner warning line", res.stdout)
        self.assertIn("[cmd run] pytest -q", res.stdout)
        self.assertIn("[error] lint failed", res.stdout)
        self.assertIn("stderr diagnostics", res.stderr)

    def test_large_concurrent_stdout_and_stderr_never_deadlock(self):
        script = "\n".join([
            "import sys",
            "for i in range(1500):",
            "  print(f'out-{i:04d} ' + 'x' * 70, flush=True)",
            "  print(f'err-{i:04d} ' + 'y' * 70, file=sys.stderr, flush=True)",
        ])
        res = run_stream("--format", "raw", "--app", "burst", "--", sys.executable, "-c", script)
        self.assertIn("out-1499", res.stdout)
        self.assertIn("err-1499", res.stderr)
        self.assertIn("\033]7501;state=done:app=burst\033\\", res.stdout)

    def test_sigterm_forwarded_to_child_with_signal_exit_code(self):
        with tempfile.TemporaryDirectory() as tmp:
            ready = Path(tmp) / "ready"
            child_script = (
                "import pathlib, signal, sys, time; "
                "signal.signal(signal.SIGTERM, lambda s, f: sys.exit(0)); "
                f"pathlib.Path({str(ready)!r}).write_text('ok'); "
                "time.sleep(10)"
            )
            proc = subprocess.Popen(
                [sys.executable, str(STREAM), "--app", "sig", "--", sys.executable, "-c", child_script],
                text=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            deadline = time.monotonic() + 5.0
            while not ready.exists() and time.monotonic() < deadline:
                time.sleep(0.05)
            self.assertTrue(ready.exists(), "child did not become ready")
            proc.send_signal(signal.SIGTERM)
            stdout, stderr = proc.communicate(timeout=5)
            self.assertEqual(proc.returncode, 0, stderr)
            self.assertIn("\033]7501;state=done:app=sig\033\\", stdout)


if __name__ == "__main__":
    unittest.main()
