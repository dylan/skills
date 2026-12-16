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
        self.sid, self.bid = sid, bid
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

    def ack(self, worker):
        return self.worker("ack", "name=" + worker["name"], "expected=" + worker["expected"])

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
        self.ack(batch["workers"][1])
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

    def reject(self, op, *args):
        result = subprocess.run(
            [*self.command, f"op={op}", *args], capture_output=True, text=True, env=self.env, timeout=10,
        )
        self.assertNotEqual(result.returncode, 0, result.stdout)
        return result.stderr

    def api(self, method, **args):
        return json.loads(subprocess.check_output(
            [*self.rex, "api", "call", "-s", self.sid, method, json.dumps(args)],
            env=self.env, text=True, timeout=5,
        ))

    def test_direct_input_supersedes_pending_reply(self):
        prompt = r"""printf '\033]7501;state=blocked:kind=question:app=test\033\\'
read answer
printf '\033]7501;state=blocked:kind=permission:app=test\033\\'
read choice
echo "$answer $choice" > "$REX_WORKER_OUT" """
        worker = self.start("review", prompt)
        first = self.worker("wait", "timeout=5", code=4)["workers"][0]
        self.api("block.event", block_id=worker["block_id"], event={"type": "paste", "payload": {"text": "human"}})
        self.api("block.event", block_id=worker["block_id"],
                 event={"type": "key", "payload": {"key": "enter", "action": "press"}})
        self.eventually(lambda: self.worker("list")["workers"][0], lambda w: w["kind"] == "permission")
        self.assertIn("changed", self.reject("reply", "name=review", "text=stale", "expected=" + first["expected"]))
        self.assertIn("current wait", self.reject("reply", "name=review", "keys=y,enter"))
        current = self.worker("wait", "timeout=5", code=4)["workers"][0]
        self.worker("reply", "name=review", "keys=n,enter", "expected=" + current["expected"])
        self.worker("wait", "timeout=5")
        self.assertEqual(Path(worker["out"]).read_text().strip(), "human n")

    def test_native_paste_and_keys(self):
        cmd = r"""stty raw -echo
printf '\033[?2004h\033]7501;state=blocked:kind=question:app=test\033\\'
dd bs=1 count=19 of="$REX_WORKER_OUT.partial" 2>/dev/null
mv "$REX_WORKER_OUT.partial" "$REX_WORKER_OUT" """
        worker = self.start("paste", cmd)
        self.worker("wait", "timeout=5", code=4)
        self.worker("reply", "name=paste", "text=a\nb", "keys=down")
        self.worker("wait", "timeout=5")
        self.assertEqual(Path(worker["out"]).read_bytes(), b"\x1b[200~a\nb\x1b[201~\r\x1b[B")

    def test_prior_output_retained_when_paste_triggers_result(self):
        worker = self.start("turn", r"""stty raw -echo
echo previous > "$REX_WORKER_OUT"
printf '\033]7501;state=done:app=test\033\\'
dd bs=1 count=3 of="$REX_WORKER_OUT.new" 2>/dev/null
mv "$REX_WORKER_OUT.new" "$REX_WORKER_OUT"
read answer""")
        first = self.worker("wait", "timeout=5")["workers"][0]
        self.assertIn("acknowledge", self.reject("reply", "name=turn", "text=new"))
        self.ack(first)
        sent = self.worker("reply", "name=turn", "text=new")
        current = self.worker("wait", "timeout=5")["workers"][0]
        self.assertFalse(current["collected"])
        self.assertIn("expected", self.reject("ack", "name=turn", "expected=" + first["expected"]))
        self.assertEqual(Path(sent["previous_out"]).read_text().strip(), "previous")
        self.assertEqual(Path(worker["out"]).read_text(), "new")

    def test_user_moved_worker(self):
        worker = self.start("moved", "sleep 60", "placement=windows")
        block = worker["block_id"]
        self.api("session.move_block", block_id=block, anchor_block_id=self.bid,
                 direction="horizontal", side="after")
        layer = self.api("session.float_block", block_id=block, bounds=[0.1, 0.1, 0.8, 0.8])
        self.worker("hide", "name=moved")
        current = self.worker("list")["workers"][0]
        self.assertEqual(current["placement"], "floating")
        self.assertEqual(current["layer_id"], layer["layer_id"])
        self.assertFalse(current["shown"])
        self.assertTrue(self.worker("show", "name=moved")["shown"])
        self.api("session.detach_block", block_id=block)
        self.assertEqual(self.worker("list")["workers"][0]["placement"], "detached")
        self.assertIn("detached", self.reject("show", "name=moved"))
        self.worker("close", "force=true")
        self.assertIn(self.bid, [b["block_id"] for b in self.api("session.list_blocks")["blocks"]])

    def test_resume_preserves_prompt_and_restarts_only_watcher(self):
        prompt = r"printf '\033]7501;state=blocked:kind=question:app=test\033\\'; read answer"
        worker = self.start("question", prompt)
        previous = self.worker("wait", "timeout=5", code=4)["workers"][0]
        self.api("block.close", block_id=worker["watchdog_block"])
        recovered = self.worker("resume")
        self.assertNotEqual(worker["watchdog_block"], recovered["watchdog_block"])
        self.assertEqual(self.worker("resume")["watchdog_block"], recovered["watchdog_block"])
        self.assertEqual(recovered["workers"][0]["expected"], previous["expected"])
        self.assertEqual(recovered["workers"][0]["block_id"], worker["block_id"])
        self.assertEqual(recovered["workers"][0]["result"], "attention")

    def test_active_child_survives_parent_cleanup(self):
        parent = self.start("parent", 'echo done > "$REX_WORKER_OUT"')
        self.command[-1] = f"run={parent['dir']}/run"
        self.start("child", "sleep 60")
        self.command[-1] = f"run={self.run_dir}"
        self.assertIn("child", self.worker("close")["kept"][0]["reason"])
        self.assertEqual([w["name"] for w in self.worker("close", "force=true")["closed"]],
                         ["child", "parent"])

    def test_watchdog_activity_clears_after_progress(self):
        worker = self.start("quiet", 'read answer; echo done > "$REX_WORKER_OUT"', "stall_timeout=2")

        def activity():
            records = self.api("com.superlogical.terminal.program_status",
                               block_id=worker["watchdog_block"], args={}).get("records") or []
            return records[0] if records else {}

        record = self.eventually(activity, lambda r: r.get("state") == "blocked")
        self.assertEqual(record["app"], "rex-workers")
        self.assertIn("quiet: no visible progress", record["msg"])
        self.worker("reply", "name=quiet", "text=continue")
        self.eventually(activity, lambda r: r.get("state") == "idle")

    def test_discarded_wait_replays_until_ack(self):
        self.start("lost", 'echo result > "$REX_WORKER_OUT"')
        subprocess.run([*self.command, "op=wait", "timeout=4"], check=True, env=self.env,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=8)
        resumed = self.worker("resume")
        self.assertEqual(resumed["pending"], ["lost"])
        self.assertTrue(resumed["workers"][0]["reported"])
        self.assertFalse(resumed["workers"][0]["collected"])
        batch = self.worker("wait", "timeout=3")
        result = batch["workers"][0]
        self.assertEqual(result["result"], "finished")
        self.assertIn("uncollected", self.worker("close")["kept"][0]["reason"])
        self.assertIn("expected", self.reject("ack", "name=lost"))
        self.assertTrue(self.ack(result)["collected"])
        self.assertTrue(self.ack(result)["collected"])
        self.assertEqual(self.worker("wait", "timeout=2")["pending"], [])
        self.assertEqual(self.worker("resume")["pending"], [])
        self.assertEqual(self.worker("close")["closed"][0]["name"], "lost")
        history = self.worker("list", "all=true")["workers"][0]
        self.assertTrue(history["closed"] and history["reported"] and history["collected"])
        self.assertEqual(history["result"], "finished")

    def test_acknowledged_worker_does_not_mask_later_worker(self):
        self.start("first", 'echo done > "$REX_WORKER_OUT"')
        self.start("second", "sleep 60")
        first = self.worker("wait", "names=first", "timeout=4")["workers"][0]
        self.ack(first)
        partial = self.worker("wait", "timeout=1", code=5)
        self.assertEqual(partial["pending"], ["second"])
        second = next(w for w in partial["workers"] if w["name"] == "second")
        self.assertIn("finished or failed", self.reject(
            "ack", "name=second", "expected=" + second["expected"]))

    def test_output_arriving_after_done_invalidates_prompt(self):
        worker = self.start("late", r"printf '\033]7501;state=done:app=test\033\\'; sleep 60")
        prompt = self.worker("wait", "timeout=4", code=4)["workers"][0]
        self.assertIn("finished or failed", self.reject("ack", "name=late", "expected=" + prompt["expected"]))
        Path(worker["out"]).write_text("ready")
        self.assertIn("changed", self.reject("reply", "name=late", "text=no", "expected=" + prompt["expected"]))
        self.assertIn("expected", self.reject("ack", "name=late", "expected=" + prompt["expected"]))
        self.assertFalse(self.worker("list")["workers"][0]["reported"])
        result = self.worker("wait", "timeout=3")["workers"][0]
        self.assertEqual(result["result"], "finished")
        self.assertNotEqual(prompt["expected"], result["expected"])
        self.ack(result)

    def test_file_change_during_wait_needs_no_terminal_event(self):
        worker = self.start("late", r"printf '\033]7501;state=done:app=test\033\\'; sleep 60")
        self.eventually(lambda: self.worker("list")["workers"][0], lambda w: w["state"] == "done")
        with ThreadPoolExecutor() as pool:
            wait = pool.submit(self.worker, "wait", "timeout=5")
            self.eventually(lambda: Path(worker["dir"], ".waiting").exists(), bool)
            Path(worker["out"]).write_text("arrived")
            result = wait.result()["workers"][0]
        self.assertEqual(result["result"], "finished")
        self.assertTrue(result["out_exists"])

    def test_uncollected_warning_survives_restart_and_clears_on_ack(self):
        cmd = 'echo result > "$REX_WORKER_OUT"'
        first = self.start("orphan", cmd, "unattended_timeout=2")
        self.start("detached", cmd, "execution=detached", "unattended_timeout=2")
        self.api("block.close", block_id=first["watchdog_block"])
        watcher = self.worker("resume")["watchdog_block"]
        reason = "orphan: finished result not collected"
        self.eventually(lambda: self.capture(watcher), lambda log: reason in log)

        def activity():
            records = self.api("com.superlogical.terminal.program_status",
                               block_id=watcher, args={}).get("records") or []
            return records[0] if records else {}

        self.eventually(activity, lambda r: r.get("msg") == reason)
        orphan = next(w for w in self.worker("list")["workers"] if w["name"] == "orphan")
        self.assertFalse(orphan["reported"])
        self.ack(orphan)
        self.eventually(activity, lambda r: r.get("state") == "idle")
        log = self.capture(watcher)
        self.assertEqual(log.count(reason), 1)
        self.assertNotIn("detached:", log)

    def test_failure_replays_and_stale_ack_cannot_collect_replacement(self):
        self.start("retry", "exit 2")
        for _ in range(2):
            result = self.worker("wait", "timeout=4", code=3)["workers"][0]
            self.assertEqual(result["result"], "failed")
        self.ack(result)
        self.worker("close")
        self.start("retry", "exit 2")
        self.assertIn("expected", self.reject("ack", "name=retry", "expected=" + result["expected"]))
        self.assertFalse(self.worker("list")["workers"][0]["collected"])

    def test_externally_closed_worker_can_be_acknowledged(self):
        worker = self.start("lost", "sleep 60")
        self.api("block.close", block_id=worker["block_id"])
        failure = self.worker("wait", "timeout=4", code=3)["workers"][0]
        self.assertFalse(failure["closed"])
        self.assertEqual(failure["state"], "closed")
        self.assertIn("uncollected", self.worker("close")["kept"][0]["reason"])
        self.assertIn("still tracked", self.reject(
            "start", "name=lost", "cmd=exit 0", "brief=test", "notifications=false"))
        self.ack(failure)
        self.assertEqual(self.worker("close")["closed"][0]["name"], "lost")

    def test_parent_cannot_discard_finished_child(self):
        cmd = 'echo done > "$REX_WORKER_OUT"'
        parent = self.start("parent", cmd)
        self.ack(self.worker("wait", "timeout=4")["workers"][0])
        self.command[-1] = f"run={parent['dir']}/run"
        self.start("child", cmd)
        child = self.worker("wait", "timeout=4")["workers"][0]
        self.command[-1] = f"run={self.run_dir}"
        self.assertIn("child", self.worker("close")["kept"][0]["reason"])
        self.command[-1] = f"run={parent['dir']}/run"
        self.ack(child)
        self.command[-1] = f"run={self.run_dir}"
        self.assertEqual([w["name"] for w in self.worker("close")["closed"]], ["child", "parent"])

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
