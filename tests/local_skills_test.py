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
        self.claude = self.home / ".claude/skills"
        self.env = dict(os.environ, HOME=str(self.home), CLAUDE_CONFIG_DIR=str(self.claude.parent),
                        LOCAL_SKILL_NAMES="", MAKEFLAGS="", MAKELEVEL="0")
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
            [sys.executable, str(self.script), action], env=self.env,
            capture_output=True, text=True,
        )
        self.assertEqual(result.returncode == 0, success, result.stderr)
        return result.stdout

    def make(self, *goals, success=True):
        result = subprocess.run(
            ["make", *goals], cwd=self.script.parents[1],
            env=self.env,
            capture_output=True, text=True,
        )
        self.assertEqual(result.returncode == 0, success, result.stderr)
        return result.stdout

    def test_selected_goals(self):
        self.make("link", "a")
        self.assertEqual(self.make("status", "a").strip(), "a: agents linked, claude linked")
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
        self.assertFalse(self.claude.exists())
        self.make("link", "a")
        self.make("unlink", "a", "typo", success=False)
        self.assertTrue((self.live / "a").is_symlink())
        self.assertTrue((self.claude / "a").is_symlink())

    def test_default_claude_link_and_missing_status(self):
        del self.env["CLAUDE_CONFIG_DIR"]
        self.make("link", "a")
        entry = self.claude / "a"
        self.assertEqual(entry.readlink(), Path("../../.agents/skills/a"))
        self.assertEqual(entry.resolve(), self.source / "a")
        entry.unlink()
        self.assertEqual(self.make("status", "a").strip(), "a: agents linked, claude absent")
        self.make("link", "a")
        self.make("unlink", "a")
        self.assertFalse(entry.is_symlink())

    def test_preexisting_claude_links_survive_link_and_unlink(self):
        self.claude.mkdir(parents=True)
        npx_target = Path("../../.agents/skills/a")
        (self.claude / "a").symlink_to(npx_target)
        (self.claude / "b").symlink_to(self.source / "b")
        self.make("link")
        self.make("link")
        self.assertEqual((self.claude / "a").readlink(), npx_target)
        self.assertEqual((self.claude / "b").readlink(), self.source / "b")
        self.make("unlink")
        self.assertEqual((self.claude / "a").readlink(), npx_target)
        self.assertEqual((self.claude / "a/local").read_text(), "preserve")
        self.assertEqual((self.claude / "b").readlink(), self.source / "b")

    def test_restore_claude_copy_and_dangling_link(self):
        entry = self.claude / "a"
        entry.mkdir(parents=True)
        (entry / "local").write_text("Claude copy")
        (self.claude / "b").symlink_to("missing")
        self.make("link")
        self.assertEqual((entry / "SKILL.md").read_text(), "a")
        self.make("link")
        self.make("unlink")
        self.assertEqual((entry / "local").read_text(), "Claude copy")
        self.assertEqual((self.live / "a/local").read_text(), "preserve")
        self.assertEqual((self.claude / "b").readlink(), Path("missing"))

    def test_unlink_preserves_replacements(self):
        self.make("link")
        for name in ("a", "b"):
            (self.claude / name).unlink()
        (self.claude / "a").mkdir()
        (self.claude / "a/local").write_text("new copy")
        (self.claude / "b").symlink_to("elsewhere")
        self.make("unlink")
        self.assertEqual((self.claude / "a/local").read_text(), "new copy")
        self.assertEqual((self.claude / "b").readlink(), Path("elsewhere"))

    def test_unlink_preserves_replacement_link_to_checkout(self):
        self.make("link", "a")
        entry = self.claude / "a"
        entry.unlink()
        entry.symlink_to(self.source / "a")
        self.make("unlink", "a")
        self.assertEqual(entry.readlink(), self.source / "a")

    def test_custom_claude_config_dir(self):
        custom = self.home / "custom/config/skills"
        self.env["CLAUDE_CONFIG_DIR"] = str(custom.parent)
        self.make("link", "b")
        self.assertEqual((custom / "b").readlink(), Path("../../../.agents/skills/b"))
        self.assertEqual((custom / "b").resolve(), self.source / "b")
        self.assertFalse(self.claude.exists())
        self.make("unlink", "b")
        self.assertFalse((custom / "b").is_symlink())

    def install_agents_only_record(self):
        # Reproduce the record written by the agents-only linker.
        slot = self.home / ".agents/local-skill-backups/a"
        slot.mkdir(parents=True)
        (slot / "target").write_text(str(self.source / "a"))
        (self.live / "a").rename(slot / "original")
        (self.live / "a").symlink_to(self.source / "a")

    def test_unlink_agents_only_record_preserves_claude_link(self):
        self.install_agents_only_record()
        self.claude.mkdir(parents=True)
        entry = self.claude / "a"
        entry.symlink_to("../../.agents/skills/a")
        self.make("unlink", "a")
        self.assertEqual(entry.readlink(), Path("../../.agents/skills/a"))
        self.assertEqual((entry / "local").read_text(), "preserve")

    def test_existing_agents_record_gains_claude_link(self):
        self.install_agents_only_record()
        self.assertEqual(self.make("status", "a").strip(), "a: agents linked, claude absent")
        self.make("link", "a")
        self.assertEqual((self.claude / "a").resolve(), self.source / "a")
        self.make("unlink", "a")
        self.assertFalse((self.claude / "a").is_symlink())
        self.assertEqual((self.live / "a/local").read_text(), "preserve")

    def test_restore_only_to_original_config(self):
        (self.claude / "a").mkdir(parents=True)
        self.make("link", "a")
        self.env["CLAUDE_CONFIG_DIR"] = str(self.home / "other")
        self.make("unlink", "a", success=False)
        self.assertTrue((self.claude / "a").is_symlink())
        self.env["CLAUDE_CONFIG_DIR"] = str(self.claude.parent)
        self.make("unlink", "a")
        self.assertFalse((self.claude / "a").is_symlink())
        self.assertTrue((self.claude / "a").is_dir())

    def test_unselected_conflict_and_removed_skill(self):
        (self.live / "b").symlink_to(self.home / "missing")
        self.make("link", "a")
        self.plugin["skills"].remove("./skills/a")
        self.write_manifest()
        self.assertIn("a: agents stale", self.make("status", "a"))
        self.make("unlink", "a")
        self.assertTrue((self.live / "b").is_symlink())

    def test_round_trip(self):
        self.assertIn("b: agents absent, claude absent", self.invoke("status"))
        self.invoke("link")
        self.invoke("link")
        self.assertIn("a: agents linked, claude linked", self.invoke("status"))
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
        self.assertIn("b: agents stale", self.invoke("status"))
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
