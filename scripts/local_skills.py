"""Manage development links without changing the skills CLI lockfile."""
import argparse
import json
from pathlib import Path
import sys


ROOT = Path(__file__).resolve().parents[1]
AGENTS = Path.home() / ".agents"


def catalog():
    manifest = json.loads((ROOT / ".claude-plugin/marketplace.json").read_text())
    skills = {}
    for plugin in manifest["plugins"]:
        for entry in plugin["skills"]:
            path = (ROOT / plugin["source"] / entry).resolve()
            path.relative_to(ROOT / "plugins")
            name = path.name
            if name in skills:
                raise ValueError(f"Duplicate skill: {name}")
            if not (path / "SKILL.md").is_file():
                raise ValueError(f"Missing {path}/SKILL.md")
            skills[name] = path
    return skills


def manage(action):
    live = AGENTS / "skills"
    saved = AGENTS / "local-skill-backups"
    skills = {} if action == "unlink" else catalog()
    if action == "validate":
        print(f"Validated {len(skills)} marketplace paths")
        return

    # Keep a record even when there was no previous install. This also lets
    # unlink recover after a branch switch removes a skill from the manifest.
    records = {}
    for file in saved.glob("*/target"):
        target = Path(file.read_text())
        if ROOT / "plugins" in target.parents:
            records[file.parent.name] = target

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
        manage(parser.parse_args().action)
    except (OSError, ValueError, KeyError) as error:
        sys.exit(str(error))
