"""Manage development links without changing the skills CLI lockfile."""
import argparse
import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path
import sys


ROOT = Path(__file__).resolve().parents[1]
AGENTS = Path.home() / ".agents"


def catalog(selected):
    manifest = json.loads((ROOT / ".claude-plugin/marketplace.json").read_text())
    skills = {}
    for plugin in manifest["plugins"]:
        for entry in plugin["skills"]:
            path = (ROOT / plugin["source"] / entry).resolve()
            path.relative_to(ROOT / "plugins")
            name = path.name
            if selected and name not in selected:
                continue
            if name in skills:
                raise ValueError(f"Duplicate skill: {name}")
            if not (path / "SKILL.md").is_file():
                raise ValueError(f"Missing {path}/SKILL.md")
            skills[name] = path
    return skills


def check_names(selected, available):
    unknown = selected - available
    if unknown:
        raise ValueError("Unknown skill: " + ", ".join(sorted(unknown)))


def validate_selected(skills):
    # Claude validates a directory named skills and skips symlinked entries.
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp) / "skills"
        for name, source in skills.items():
            print(f"Validating {name}", flush=True)
            shutil.copytree(source, folder / name, symlinks=True)
        subprocess.run(["claude", "plugin", "validate", str(folder), "--strict"], check=True)


def manage(action, selected):
    live = AGENTS / "skills"
    saved = AGENTS / "local-skill-backups"
    skills = {} if action == "unlink" else catalog(selected)
    if action == "validate":
        check_names(selected, skills.keys())
        if selected:
            validate_selected(skills)
        print(f"Validated {len(skills)} marketplace paths")
        return

    # Keep a record even when there was no previous install. This also lets
    # unlink recover after a branch switch removes a skill from the manifest.
    records = {}
    for file in saved.glob("*/target"):
        if selected and file.parent.name not in selected:
            continue
        target = Path(file.read_text())
        if ROOT / "plugins" in target.parents:
            records[file.parent.name] = target

    # Unlink must also work for removed skills and repeated invocations.
    if action == "unlink" and selected - records.keys():
        check_names(selected, records.keys() | catalog(selected - records.keys()).keys())
    else:
        check_names(selected, skills.keys() | records.keys())

    plans = []
    conflicts = []
    for name in sorted(skills.keys() | records.keys()):
        dest = live / name
        slot = saved / name
        previous = slot / "original"
        target = records.get(name)
        if target:
            if not dest.is_symlink() or dest.readlink() != target:
                state = "conflict (link changed)"
            elif action != "unlink" and target != skills.get(name):
                state = "stale (run make unlink first)"
            else:
                state = "linked"
        elif slot.exists() or slot.is_symlink() or dest.is_symlink():
            state = "conflict (unmanaged link or backup)"
        elif dest.is_dir():
            state = "installed"
        elif dest.exists():
            state = "conflict (unexpected file)"
        else:
            state = "absent"
        print(f"{name}: {state}")
        if state.startswith(("conflict", "stale")):
            conflicts.append(name)
        elif action == "unlink" or state != "linked":
            plans.append((name, dest, slot, previous))

    if action == "status":
        return
    if conflicts:
        raise ValueError("Resolve conflicts first: " + ", ".join(conflicts))
    for name, dest, slot, previous in plans:
        record = slot / "target"
        if action == "link":
            live.mkdir(parents=True, exist_ok=True)
            slot.mkdir(parents=True)
            try:
                record.write_text(str(skills[name]))
                if dest.is_dir():
                    dest.rename(previous)
                dest.symlink_to(skills[name], target_is_directory=True)
            except OSError:
                if previous.exists():
                    previous.rename(dest)
                record.unlink(missing_ok=True)
                slot.rmdir()
                raise
            print(f"Linked {dest} -> {skills[name]}")
        else:
            dest.unlink()
            if previous.exists():
                previous.rename(dest)
            record.unlink()
            slot.rmdir()
            print(f"Restored {dest}" if dest.exists() else f"Unlinked {dest}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["link", "unlink", "status", "validate"])
    try:
        manage(parser.parse_args().action, set(os.environ.get("LOCAL_SKILL_NAMES", "").split()))
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
