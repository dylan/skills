"""Storage tests on private state directories, independent of a running Rex."""
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import uuid

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "plugins/rex-workers/skills/rex-workers"))
import catalog


class CatalogTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.con = catalog.connect(self.home)
        self.addCleanup(self.con.close)

    def store(self, name, done=True, size=0):
        root = self.home / name
        uid = uuid.uuid4().hex
        directory = root / "attempts" / (uid + "-A1")
        directory.mkdir(parents=True)
        (directory / "out.md").write_bytes(b"x" * size)
        state = dict(id=uid, version=0, epoch=1, owner="test", project="p",
                     tasks=[dict(status="resolved" if done else "open")],
                     attempts=[dict(id="A1", dir=str(directory), closed=True)])
        self.assertTrue(catalog.write(self.con, str(root), state, True))
        return directory

    def paths(self):
        return {Path(row[0]).name for row in self.con.execute("SELECT root FROM runs")}

    def test_wrap_skips_open_task_and_removes_only_owned_files(self):
        live = self.store("pending", done=False)
        oldest = self.store("old")
        (oldest / "notes.md").write_text("user file")
        target = self.home / "keep"
        target.write_text("unchanged")
        (oldest / "brief.md").symlink_to(target)
        for i in range(catalog.HISTORY + 5):
            self.store(str(i))
        self.assertEqual(self.paths(), {"pending"} | {str(i + 5) for i in range(catalog.HISTORY)})
        self.assertTrue((live / "out.md").exists())
        self.assertFalse((oldest / "out.md").exists())
        self.assertTrue((oldest / "notes.md").exists())
        self.assertEqual(target.read_text(), "unchanged")

    def test_bytes_evict_before_count(self):
        with patch.object(catalog, "HISTORY_BYTES", 3000):
            self.store("pending", done=False)
            self.store("large", size=1800)
            self.store("new", size=1200)
            self.assertEqual(self.paths(), {"pending", "new"})

    def test_backpressure_preserves_open_data_and_allows_decisions(self):
        self.store("open", done=False)
        with patch.object(catalog, "LIVE_BYTES", 100):
            with self.assertRaisesRegex(ValueError, "unfinished work"):
                self.store("overflow", done=False)
            self.con.rollback()
            self.assertEqual(self.paths(), {"open"})
            state = json.loads(self.con.execute("SELECT body FROM runs").fetchone()[0])
            state["tasks"][0]["status"] = "resolved"
            self.assertTrue(catalog.write(self.con, str(self.home / "open"), state, False))

    def test_crash_before_commit_and_concurrent_writers(self):
        self.store("active", done=False)
        command = """import sqlite3,os,sys
db=sqlite3.connect(sys.argv[1])
db.execute("DELETE FROM runs")
os._exit(9)"""
        db = self.home / "catalog.sqlite3"
        self.assertEqual(subprocess.run([sys.executable, "-c", command, str(db)]).returncode, 9)
        row = self.con.execute("SELECT body FROM runs").fetchone()[0]

        def update(i):
            con = catalog.connect(self.home)
            try:
                state = dict(json.loads(row), owner=str(i))
                return catalog.write(con, str(self.home / "active"), state, False)
            finally:
                con.close()

        with ThreadPoolExecutor(max_workers=5) as writers:
            self.assertEqual(sum(writers.map(update, range(5))), 1)
        self.assertEqual(self.con.execute("PRAGMA integrity_check").fetchone(), ("ok",))

    def test_evidence_budget_and_digest_checked_before_receipt_commit(self):
        import hashlib

        directory = self.store("work", done=False)
        original = self.con.execute("SELECT body FROM runs").fetchone()[0]
        pending = json.loads(original)
        target = directory / f"result-{hashlib.sha256(b'accepted').hexdigest()}.md"
        pending["attempts"][0]["receipt"] = {"evidence": str(target)}
        pending["capture"] = "A1"
        for output, limit, failure in ((b"changed", 4096, "output changed"), (b"accepted", 100, "budget")):
            (directory / "out.md").write_bytes(output)
            with patch.object(catalog, "LIVE_BYTES", limit):
                with self.assertRaisesRegex(ValueError, failure):
                    catalog.write(self.con, str(self.home / "work"), dict(pending), False)
                self.con.rollback()
            self.assertFalse(target.exists())
            self.assertEqual(self.con.execute("SELECT body FROM runs").fetchone()[0], original)
        self.assertTrue(catalog.write(self.con, str(self.home / "work"), pending, False))
        self.assertEqual(target.read_bytes(), b"accepted")

    def test_thousand_completions_keep_only_recent_history(self):
        self.store("pending", done=False)
        sizes = []
        for i in range(1, 1001):
            state = dict(id=uuid.uuid4().hex, version=0, project="test", epoch=1, owner="test",
                         attempts=[], tasks=[dict(status="resolved", brief="q" * 4096)])
            self.assertTrue(catalog.write(self.con, str(i), state, True))
            if i in (50, 100, 500, 1000):
                sizes.append((self.home / "catalog.sqlite3").stat().st_size)
        self.assertEqual(self.paths(), {"pending"} | {str(i) for i in range(977, 1001)})
        # Allow differences in page allocation between SQLite versions.
        self.assertLessEqual(sizes[-1], sizes[0] * 2)

    def test_real_page_ceiling_rejects_oversize_transaction(self):
        self.store("preserved", done=False)
        with self.assertRaisesRegex(sqlite3.OperationalError, "full"):
            self.con.execute("INSERT INTO retired VALUES(zeroblob(?))", (catalog.CATALOG + 1,))
        self.assertEqual(self.paths(), {"preserved"})
        self.assertLessEqual((self.home / "catalog.sqlite3").stat().st_size, catalog.CATALOG)

    def test_database_reuses_pages_under_churn(self):
        with patch.object(catalog, "HISTORY", 3), patch.object(catalog, "CATALOG", 512 * 1024):
            con = catalog.connect(self.home)
            self.addCleanup(con.close)
            self.con = con
            for i in range(100):
                self.store(str(i))
            self.assertEqual(self.paths(), {"97", "98", "99"})
            self.assertLessEqual((self.home / "catalog.sqlite3").stat().st_size, catalog.CATALOG)
            self.assertEqual(self.con.execute("PRAGMA max_page_count").fetchone()[0] *
                             self.con.execute("PRAGMA page_size").fetchone()[0], catalog.CATALOG)


if __name__ == "__main__":
    unittest.main()
