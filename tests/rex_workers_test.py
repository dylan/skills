"""Run with python3 tests/rex_workers_test.py on a machine with Rex running."""
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time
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
        self.sid = sid
        self.command = [*self.rex, "do", "-s", sid, "-b", bid, str(SCRIPT), f"run={self.run_dir}"]

    def worker(self, op, *args, code=0):
        result = subprocess.run(
            [*self.command, f"op={op}", *args], capture_output=True, text=True, env=self.env, timeout=15,
        )
        self.assertEqual(result.returncode, code, result.stderr + result.stdout)
        return json.loads(result.stdout)

    def start(self, name, cmd, *args):
        return self.worker("start", f"name={name}", f"cmd={cmd}", "brief=test",
                           f"cwd={self.run_dir}", "notifications=false", *args)

    def capture(self, block):
        return subprocess.check_output(
            [*self.rex, "capture", "-s", self.sid, "-b", block, "--trim", "--unwrap"],
            env=self.env, text=True, timeout=5,
        )

    def eventually(self, read, check, timeout=8):
        deadline = time.monotonic() + timeout
        while True:
            value = read()
            if check(value):
                return value
            if time.monotonic() >= deadline:
                self.fail(f"Condition not met: {value}")
            time.sleep(0.25)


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

    def test_watchdog_alerts_and_cleanup(self):
        watcher = self.start("silent", "sleep 60", "unattended_timeout=2", "stall_timeout=2")["watchdog_block"]
        prompt = r"printf '\033]7501;state=blocked:kind=permission:app=test\033\\'; read answer"
        second = self.start("approval", prompt)
        self.assertEqual(watcher, second["watchdog_block"])
        self.start("failure", "exit 1")
        self.start("question", prompt.replace("permission", "question"), "question_timeout=1")
        self.start("idle", prompt.replace("blocked:kind=permission", "idle"), "idle_timeout=1")
        reasons = ["silent: no active wait", "silent: no visible progress",
                   "approval: permission requested", "failure: worker failed",
                   "question: waiting for an answer", "idle: idle without output"]
        self.eventually(lambda: self.capture(watcher), lambda log: all(r in log for r in reasons))
        # A separate wait still receives the prompt. The watcher cannot consume it.
        self.worker("wait", "names=approval", "timeout=4", code=4)
        time.sleep(2.2)
        log = self.capture(watcher)
        for reason in reasons:
            self.assertEqual(log.count(reason), 1, log)
        self.worker("close", "force=true")
        self.eventually(lambda: self.worker("list"), lambda r: "watchdog_block" not in r)

    def test_watchdog_is_detached(self):
        def windows():
            session = json.loads(subprocess.check_output(
                [*self.rex, "session", "inspect", self.sid, "--json"], env=self.env, timeout=5,
            ))
            return session["active_window_id"], [w["window_id"] for w in session["windows"]]

        before = windows()
        watcher = self.start("hidden", "sleep 60")["watchdog_block"]
        blocks = json.loads(subprocess.check_output(
            [*self.rex, "api", "call", "-s", self.sid, "session.list_blocks", "{}"],
            env=self.env, timeout=5,
        ))["blocks"]
        self.assertEqual([b["placement"] for b in blocks if b["block_id"] == watcher], ["detached"])
        self.assertEqual(windows(), before)

    def test_concurrent_starts_share_ready_block(self):
        with ThreadPoolExecutor(max_workers=3) as pool:
            results = list(pool.map(lambda name: self.start(name, "sleep 60"), ["one", "two", "three"]))
        ids = {result["watchdog_block"] for result in results}
        self.assertEqual(ids, {self.worker("list")["watchdog_block"]})

    def test_restart_reuses_live_monitor(self):
        watcher = self.start("live", "sleep 60")["watchdog_block"]
        self.assertEqual(self.worker("watchdog")["watchdog_block"], watcher)
        subprocess.check_call([*self.rex, "block", "close", "-s", self.sid, watcher], env=self.env)
        self.eventually(lambda: self.worker("list"), lambda r: "watchdog_block" not in r)
        new = self.worker("watchdog")["watchdog_block"]
        self.assertNotEqual(new, watcher)
        self.eventually(lambda: self.capture(new), lambda log: "listening:" in log)
        self.assertEqual(self.worker("list")["workers"][0]["name"], "live")

    def test_active_wait_detached_and_disabled(self):
        off = self.start("off", "sleep 60", "watchdog=false")
        self.assertNotIn("watchdog_block", off)
        self.assertNotIn("watchdog_block", self.worker("list"))
        watcher = self.start("active", "sleep 60", "unattended_timeout=2")["watchdog_block"]
        self.start("detached", "sleep 60", "execution=detached", "unattended_timeout=2")
        self.worker("wait", "names=active", "timeout=5", code=5)
        self.assertNotIn("no active wait", self.capture(watcher))
        log = self.eventually(lambda: self.capture(watcher), lambda text: "active: no active wait" in text)
        self.assertNotIn("detached:", log)
        self.assertNotIn("off:", log)


if __name__ == "__main__":
    unittest.main()
