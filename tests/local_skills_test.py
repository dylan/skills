"""Exercise the CLI against a disposable checkout and home directory."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


class LocalSkillsTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name).resolve()
        root = self.home / "example checkout"
        self.script = root / "scripts/local_skills.py"
        self.script.parent.mkdir(parents=True)
        shutil.copy(Path(__file__).resolve().parents[1] / "scripts/local_skills.py", self.script)
        shutil.copy(Path(__file__).resolve().parents[1] / "Makefile", root)
        self.manifest = root / ".claude-plugin/marketplace.json"
        self.manifest.parent.mkdir()
        self.plugin = {"source": "./plugins/sample", "skills": ["./skills/a", "./skills/b"]}
        self.write_manifest()
        self.source = root / "plugins/sample/skills"
        for name in ("a", "b"):
            folder = self.source / name
            folder.mkdir(parents=True)
            (folder / "SKILL.md").write_text(name)
        self.live = self.home / ".agents/skills"
        (self.live / "a").mkdir(parents=True)
        (self.live / "a/local").write_text("preserve")

    def write_manifest(self):
        self.manifest.write_text(json.dumps({"plugins": [self.plugin]}))

    def invoke(self, action, success=True):
        result = subprocess.run(
            [sys.executable, str(self.script), action], env=dict(os.environ, HOME=str(self.home)),
            capture_output=True, text=True,
        )
        self.assertEqual(result.returncode == 0, success, result.stderr)
        return result.stdout

    def make(self, *goals, success=True):
        result = subprocess.run(
            ["make", *goals], cwd=self.script.parents[1],
            env=dict(os.environ, HOME=str(self.home), MAKEFLAGS="", MAKELEVEL="0"),
            capture_output=True, text=True,
        )
        self.assertEqual(result.returncode == 0, success, result.stderr)
        return result.stdout

    def test_selected_goals(self):
        self.make("link", "a")
        self.assertEqual(self.make("status", "a").strip(), "a: linked")
        self.assertFalse((self.live / "b").exists())
        self.make("link", "a", "b")
        self.make("unlink", "a")
        self.make("unlink", "a")
        self.assertTrue((self.live / "b").is_symlink())
        self.assertEqual((self.live / "a/local").read_text(), "preserve")
        self.make("unlink", "a", "b")
        self.assertFalse((self.live / "b").is_symlink())

    def test_unknown_name_stops_batch(self):
        self.make("link", "a", "typo", success=False)
        self.assertFalse((self.live / "a").is_symlink())
        self.make("link", "a")
        self.make("unlink", "a", "typo", success=False)
        self.assertTrue((self.live / "a").is_symlink())

    def test_unselected_conflict_and_removed_skill(self):
        (self.live / "b").symlink_to(self.home / "missing")
        self.make("link", "a")
        self.plugin["skills"].remove("./skills/a")
        self.write_manifest()
        self.assertIn("a: stale", self.make("status", "a"))
        self.make("unlink", "a")
        self.assertTrue((self.live / "b").is_symlink())

    def test_round_trip(self):
        self.assertIn("b: absent", self.invoke("status"))
        self.invoke("link")
        self.invoke("link")
        self.assertIn("a: linked", self.invoke("status"))
        (self.source / "a/SKILL.md").write_text("edited")
        self.assertEqual((self.live / "a/SKILL.md").read_text(), "edited")
        self.invoke("unlink")
        self.invoke("unlink")
        self.assertEqual((self.live / "a/local").read_text(), "preserve")
        self.assertFalse((self.live / "b").is_symlink())

    def test_foreign_link_blocks_all_changes(self):
        (self.live / "b").symlink_to(self.home / "missing")
        self.invoke("link", False)
        self.assertFalse((self.live / "a").is_symlink())
        self.invoke("unlink")
        self.assertTrue((self.live / "b").is_symlink())

    def test_changed_link(self):
        self.invoke("link")
        (self.live / "b").unlink()
        (self.live / "b").mkdir()
        self.invoke("unlink", False)
        self.assertTrue((self.live / "a").is_symlink())
        self.assertTrue((self.live / "b").is_dir())

    def test_removed_skill(self):
        self.invoke("link")
        self.plugin["skills"].pop()
        self.write_manifest()
        shutil.rmtree(self.source / "b")
        self.assertIn("b: stale", self.invoke("status"))
        self.invoke("unlink")
        self.assertFalse((self.live / "b").is_symlink())

    def test_invalid_manifest(self):
        for entry in ("./skills/a", "./skills/unknown", "../../outside"):
            self.plugin["skills"] = ["./skills/a", entry]
            self.write_manifest()
            self.invoke("validate", False)
            self.invoke("link", False)
            self.assertFalse((self.live / "a").is_symlink())


if __name__ == "__main__":
    unittest.main()
