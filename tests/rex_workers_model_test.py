# /// script
# requires-python = ">=3.10"
# dependencies = ["hypothesis>=6", "lupa>=2"]
# ///
"""Exercise the actual Lua transitions in memory. Run with uv run --script."""
from pathlib import Path
import unittest

from hypothesis import settings, strategies as st
from hypothesis.stateful import RuleBasedStateMachine, invariant, precondition, rule
from lupa.lua51 import LuaRuntime, LuaError

SOURCE = Path(__file__).resolve().parents[1] / "plugins/rex-workers/skills/rex-workers/recovery.lua"


class Recovery(RuleBasedStateMachine):
    """The reference model tracks obligations and receipts, independent of Rex status strings."""
    def __init__(self):
        super().__init__()
        self.lua = LuaRuntime(unpack_returned_tuples=True)
        self.model = self.lua.execute(SOURCE.read_text())
        self.db = self.model.new("run", "project", "first")
        self.epoch = 1
        self.active = None
        self.revision = 0
        self.received = None
        self.open = set()
        self.required = {}
        self.decided = set()

    @precondition(lambda self: not self.active)
    @rule()
    def start(self):
        worker = self.lua.table(name="same", turn=1)
        a = self.model.reserve(self.db, "root", "root", None, worker, "review", None)
        self.active = a
        self.open.add(a.task)
        a.block_id = a.id
        a.intent = None
        self.received = None

    def observe(self):
        return self.model.observe(self.active, self.lua.table(
            state="done", out_exists=True, digest=str(self.revision)))

    @precondition(lambda self: bool(self.active))
    @rule()
    def overwrite_result_without_event(self):
        self.revision += 1
        self.received = None

    @precondition(lambda self: bool(self.active) and self.received is None)
    @rule(followup=st.booleans())
    def collect_and_lose_response(self, followup):
        a = self.active
        args = ("followup", "fix") if followup else (None, None)
        token = self.observe().token
        for _ in range(2):
            self.active = self.model.collect(self.db, a, token, "finished", "artifact", *args)
        self.received = self.revision
        if followup:
            child = a.receipt.child
            assert child not in self.open
            self.required[child] = a.task
            self.open.add(child)

    @precondition(lambda self: bool(self.active) and self.received is not None)
    @rule()
    def close(self):
        a = self.active
        op = self.lua.table(kind="close", token=self.observe().token, result="finished")
        self.model.begin(self.db, a, op)
        self.model.finish(a, self.db)
        self.active = None

    @rule()
    def claim(self):
        self.model.claim(self.db, "owner", self.epoch, "handoff")
        self.epoch += 1
        try:
            self.model.authorize(self.db, "owner", self.epoch - 1, None)
        except LuaError:
            return
        raise AssertionError("previous owner generation still accepted")

    @precondition(lambda self: bool(self.open))
    @rule(data=st.data())
    def decide(self, data):
        tid = data.draw(st.sampled_from(sorted(self.open)))
        blocked = (self.active and self.active.task == tid) or any(
            self.required.get(child) == tid for child in self.open)
        try:
            self.model.resolve(self.db, tid, "resolved", "checked", None)
        except LuaError:
            assert blocked
        else:
            assert not blocked
            self.open.remove(tid)
            self.decided.add(tid)

    @invariant()
    def recover_from_durable_state(self):
        summary = self.model.summary(self.db, None)
        assert set(summary.open_tasks.values()) == self.open
        assert len(summary.tasks) == len(self.open) + len(self.decided)
        assert bool(summary.complete) == bool(self.decided and not self.open)
        if self.active:
            assert self.observe().pending == (self.received is None)


class SummaryTest(unittest.TestCase):
    def test_compact_brief_summary_and_utf8_truncation(self):
        lua = LuaRuntime(unpack_returned_tuples=True)
        model = lua.execute(SOURCE.read_text())
        db = model.new("run", "project", "first")
        long_utf8 = "#   \n\n## タイトル " + ("é" * 90) + "\nmore detail " + ("x" * 200)
        worker = lua.table(name="utf8", turn=1)
        a = model.reserve(db, "root", "root", None, worker, long_utf8, None)

        compact = model.summary(db, None)
        task = compact.tasks[1]
        self.assertIsNone(task.brief)
        self.assertEqual(task.brief_bytes, len(long_utf8.encode("utf-8")))
        self.assertEqual(task.brief_file, a.dir + "/brief.md")
        self.assertTrue(task.brief_summary.startswith("タイトル "))
        self.assertLessEqual(len(task.brief_summary.encode("utf-8")), 120)
        self.assertTrue(task.brief_summary.endswith("..."))
        # Must stay valid UTF-8 (no split continuation bytes)
        task.brief_summary.encode("utf-8").decode("utf-8")

        full = model.summary(db, None, lua.table(full_brief=True))
        self.assertEqual(full.tasks[1].brief, long_utf8)


TestRecovery = Recovery.TestCase
TestRecovery.settings = settings(max_examples=100, stateful_step_count=60, deadline=None, database=None)

if __name__ == "__main__":
    unittest.main()
