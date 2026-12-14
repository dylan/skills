"""Run with python3 tests/rex_workers_test.py on a machine with Rex running."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
import uuid


SCRIPT = Path(__file__).resolve().parents[1] / "plugins/rex-workers/skills/rex-workers/rex-worker.lua"


class WorkerWaitTest(unittest.TestCase):
    def setUp(self):
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("REX_WORKERS_")}
        self.rex = ["rex", "--autostart=false"]
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.run_dir = directory.name
        session = json.loads(subprocess.check_output(
            [*self.rex, "new", f"wait-test-{uuid.uuid4().hex[:8]}", "--json", "--", "sleep", "90"],
            env=self.env, timeout=10,
        ))
        sid = session["session_id"]
        self.addCleanup(subprocess.check_call, [*self.rex, "kill", sid], env=self.env, timeout=10)
        bid = session["initial_windows"][0]["block_ids"][0]
        self.command = [*self.rex, "do", "-s", sid, "-b", bid, str(SCRIPT), f"run={self.run_dir}"]

    def worker(self, op, *args, code=0):
        result = subprocess.run(
            [*self.command, f"op={op}", *args], capture_output=True, text=True, env=self.env, timeout=15,
        )
        self.assertEqual(result.returncode, code, result.stderr + result.stdout)
        return json.loads(result.stdout)

    def start(self, name, cmd):
        self.worker("start", f"name={name}", f"cmd={cmd}", "brief=test", f"cwd={self.run_dir}")

    def test_partial_batch_and_recovery(self):
        self.start("slow", 'read line && echo "$line" > "$REX_WORKER_OUT"')
        self.start("fast", 'echo done > "$REX_WORKER_OUT"')
        for _ in range(2):  # New result, then the same previously reported result.
            batch = self.worker("wait", "all=true", "timeout=2", code=5)
            self.assertTrue(batch["timed_out"])
            self.assertEqual({w["name"]: w["result"] for w in batch["workers"]},
                             {"fast": "finished", "slow": "working"})
        workers = self.worker("list")["workers"]
        self.assertEqual({w["name"] for w in workers if w["out_exists"]}, {"fast"})
        self.worker("reply", "name=slow", "text=continue")
        finished = self.worker("wait", "names=slow", "timeout=8")
        self.assertFalse(finished.get("timed_out"))
        self.assertEqual(finished["workers"][0]["result"], "finished")
        self.assertFalse(self.worker("wait", "all=true", "timeout=2").get("timed_out"))

    def test_supervised_wait_returns_first_result(self):
        self.start("slow", "sleep 60")
        self.start("fast", 'echo done > "$REX_WORKER_OUT"')
        batch = self.worker("wait", "names=slow,fast", "timeout=6")
        self.assertFalse(batch.get("timed_out"))
        self.assertEqual({w["name"]: w["result"] for w in batch["workers"]},
                         {"fast": "finished", "slow": "working"})
        self.worker("close", "names=fast")
        self.assertEqual([w["name"] for w in self.worker("list")["workers"]], ["slow"])

    def test_permission_wakes_wait_and_survives_interruption(self):
        self.start("slow", "sleep 60")
        self.start("prompt", r"printf '\033]7501;state=blocked:kind=permission:app=test\033\\'; read answer")
        batch = self.worker("wait", "names=slow,prompt", "timeout=6", code=4)
        self.assertFalse(batch.get("timed_out"))
        self.assertEqual(batch["workers"][1]["kind"], "permission")
        listed = {w["name"]: w for w in self.worker("list")["workers"]}
        self.assertEqual(listed["prompt"]["result"], "attention")
        partial = self.worker("wait", "all=true", "timeout=1", code=4)
        self.assertTrue(partial["timed_out"])

    def test_failure_keeps_priority(self):
        self.start("slow", "sleep 60")
        self.start("failed", "exit 1")
        batch = self.worker("wait", "all=true", "timeout=2", code=3)
        self.assertTrue(batch["timed_out"])
        self.assertIn("failed", [w["result"] for w in batch["workers"]])


if __name__ == "__main__":
    unittest.main()
