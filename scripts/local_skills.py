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


def agents_state(dest, slot, target, source, action):
    if target:
        if not dest.is_symlink() or dest.readlink() != target:
            return "conflict (link changed)"
        if action != "unlink" and target != source:
            return "stale (run make unlink first)"
        return "linked"
    if slot.exists() or slot.is_symlink() or dest.is_symlink():
        return "conflict (unmanaged link or backup)"
    if dest.is_dir():
        return "installed"
    if dest.exists():
        return "conflict (unexpected file)"
    return "absent"


def claude_state(entry, dest, source):
    if entry == source:
        return "linked"
    if entry.is_symlink():
        resolved = Path(os.path.realpath(entry))
        if resolved == source or resolved == Path(os.path.realpath(dest)):
            return "linked"
        return "unmanaged link"
    return "installed" if entry.exists() else "absent"


def link_agents(dest, slot, source):
    dest.parent.mkdir(parents=True, exist_ok=True)
    slot.mkdir(parents=True)
    record = slot / "target"
    previous = slot / "original"
    try:
        record.write_text(str(source))
        if dest.is_dir():
            dest.rename(previous)
        dest.symlink_to(source, target_is_directory=True)
    except OSError:
        if previous.exists():
            previous.rename(dest)
        record.unlink(missing_ok=True)
        slot.rmdir()
        raise
    print(f"Linked {dest} -> {source}")


def link_claude(entry, dest, slot, state):
    entry.parent.mkdir(parents=True, exist_ok=True)
    previous = slot / "claude-original"
    displaced = state != "absent"
    if displaced:
        shutil.move(str(entry), str(previous))
    try:
        entry.symlink_to(os.path.relpath(dest, entry.parent), target_is_directory=True)
        try:
            (slot / "claude-created").touch()
        except OSError:
            entry.unlink()
            raise
    except OSError:
        if displaced:
            shutil.move(str(previous), str(entry))
        raise
    print(f"Linked {entry} -> {dest}")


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

    config = Path(os.environ.get("CLAUDE_CONFIG_DIR", Path.home() / ".claude"))
    claude = (config / "skills").resolve()
    shared_folder = claude == live.resolve()
    plans = []
    conflicts = []
    for name in sorted(skills.keys() | records.keys()):
        dest = live / name
        slot = saved / name
        target = records.get(name)
        agents = agents_state(dest, slot, target, skills.get(name), action)
        entry = claude / name
        state = agents if shared_folder else claude_state(entry, dest, target or skills.get(name))
        folder_record = slot / "claude-dir"
        backup = slot / "claude-original"
        owns_link = (
            state == "linked" and (slot / "claude-created").is_file()
            and entry.is_symlink() and entry.readlink() == Path(os.path.relpath(dest, claude))
        )
        recorded_folder = Path(folder_record.read_text()) if folder_record.exists() else None
        if recorded_folder and recorded_folder != claude:
            state = f"{state} (run with CLAUDE_CONFIG_DIR={recorded_folder.parent})"
            conflicts.append(name)
        elif os.path.lexists(backup) and state != "absent" and not owns_link:
            state = "conflict (Claude backup already exists)"
            conflicts.append(name)
        elif agents.startswith(("conflict", "stale")):
            conflicts.append(name)
        print(f"{name}: agents {agents}, claude {state}")
        plans.append((name, slot, agents, state, owns_link))

    if action == "status":
        return
    if conflicts:
        raise ValueError("Resolve conflicts first: " + ", ".join(conflicts))
    for name, slot, agents, state, owns_link in plans:
        dest = live / name
        entry = claude / name
        folder_record = slot / "claude-dir"
        if action == "link":
            if agents != "linked":
                link_agents(dest, slot, skills[name])
            if not shared_folder and state != "linked":
                if not folder_record.exists():
                    folder_record.write_text(str(claude))
                link_claude(entry, dest, slot, state)
        else:
            if not shared_folder:
                if owns_link:
                    entry.unlink()
                    print(f"Unlinked {entry}")
                backup = slot / "claude-original"
                if os.path.lexists(backup):
                    entry.parent.mkdir(parents=True, exist_ok=True)
                    shutil.move(str(backup), str(entry))
                    print(f"Restored {entry}")
            dest.unlink()
            previous = slot / "original"
            if previous.exists():
                previous.rename(dest)
            folder_record.unlink(missing_ok=True)
            (slot / "claude-created").unlink(missing_ok=True)
            (slot / "target").unlink()
            slot.rmdir()
            print(f"Restored {dest}" if dest.exists() else f"Unlinked {dest}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["link", "unlink", "status", "validate"])
    try:
        manage(parser.parse_args().action, set(os.environ.get("LOCAL_SKILL_NAMES", "").split()))
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
