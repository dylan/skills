"""Local storage for the Lua controller. One atomic, versioned snapshot per run."""
import hashlib
import json
import os
from pathlib import Path
import re
import sqlite3
import sys
import tempfile
import uuid

MIB = 1024 * 1024
CATALOG = 32 * MIB
HISTORY = 24
HISTORY_BYTES = 64 * MIB
LIVE_BYTES = 128 * MIB
MAX_RUN = MIB
MAX_RUNS = 128
OWNED = re.compile(r"offered\.md|brief\.md|out(?:\.\d+)?\.md|result-[0-9a-f]{64}\.md|\.waiting|\.reported")


def connect(home):
    home.mkdir(mode=0o700, parents=True, exist_ok=True)
    con = sqlite3.connect(home / "catalog.sqlite3", timeout=5, isolation_level=None)
    page_size = con.execute("PRAGMA page_size").fetchone()[0]
    con.execute(f"PRAGMA max_page_count={CATALOG // page_size}")
    con.execute("""CREATE TABLE IF NOT EXISTS runs (
        seq INTEGER PRIMARY KEY AUTOINCREMENT, root TEXT UNIQUE, uid TEXT UNIQUE,
        version INTEGER, project TEXT, owner TEXT, epoch INTEGER, done INTEGER, body TEXT)""")
    con.execute("CREATE TABLE IF NOT EXISTS retired (path TEXT PRIMARY KEY)")
    return con


def owned(directory):
    if not directory.is_dir() or directory.is_symlink():
        return
    for p in directory.iterdir():
        if OWNED.fullmatch(p.name) and p.is_file() and not p.is_symlink():
            yield p


def directories(body):
    for attempt in body["attempts"]:
        # Only ever retire our generated attempt directories, never the run
        # directory, Git worktree or a path supplied in a worker's output.
        p = Path(attempt["dir"])
        if p.parent.name != "attempts" or p.name != body["id"] + "-" + attempt["id"]:
            raise ValueError("invalid attempt directory")
        yield p


def clean(con):
    # Deletion is restartable, and only touches retired, UUID-qualified paths.
    for (path,) in con.execute("SELECT path FROM retired").fetchall():
        directory = Path(path)
        if directory.parent.is_symlink() or directory.is_symlink():
            continue
        for p in owned(directory):
            p.unlink(missing_ok=True)
        for p in (directory / "run", directory):
            try:
                p.rmdir()  # Leave user files and nonempty directories alone.
            except OSError:
                pass
        con.execute("DELETE FROM retired WHERE path=?", (path,))


def usage(con):
    rows = []
    for root, done, body in con.execute("SELECT root, done, body FROM runs ORDER BY seq DESC"):
        data = json.loads(body)
        size = len(body.encode())
        for directory in directories(data):
            for p in owned(directory):
                try:
                    size += p.stat().st_size
                except FileNotFoundError:
                    pass
        rows.append((root, done, size))
    return rows


def retire(con, root):
    body = con.execute("SELECT body FROM runs WHERE root=? AND done=1", (root,)).fetchone()
    if not body:
        raise ValueError("cannot rotate unfinished work")
    for directory in directories(json.loads(body[0])):
        con.execute("INSERT OR IGNORE INTO retired VALUES (?)", (str(directory),))
    con.execute("DELETE FROM runs WHERE root=?", (root,))


def trim(con, starting):
    rows = usage(con)
    count, size, metadata = 0, 0, 0
    lengths = dict(con.execute("SELECT root, length(CAST(body AS BLOB)) FROM runs WHERE done=1"))
    for root, done, n in rows:
        if done:
            count, size = count + 1, size + n
            metadata += lengths[root]
            if count > HISTORY or size > HISTORY_BYTES or metadata > CATALOG // 4:
                retire(con, root)
    live = [(root, n) for root, done, n in rows if not done]
    live_bytes = sum(n for _, n in live)
    # Leave space for output, delivery and collection even when many workers
    # launch concurrently. Never block a final close or task decision here.
    outstanding = sum(not a.get("closed") for (body,) in con.execute("SELECT body FROM runs WHERE done=0")
                      for a in json.loads(body)["attempts"])
    if starting and (len(live) > MAX_RUNS or live_bytes + outstanding * 6 * MIB > LIVE_BYTES):
        raise ValueError("unfinished work fills the catalog budget, inspect op=runs and resolve outstanding tasks")


def snapshot(con, attempt):
    """Publish evidence under the same writer lock as the receipt.
    A crash before commit can leave an extra file, never a dangling receipt.
    """
    directory = Path(attempt["dir"])
    target = Path(attempt["receipt"]["evidence"])
    if target.parent != directory or not re.fullmatch(r"result-[0-9a-f]{64}\.md", target.name):
        raise ValueError("invalid result path")
    with (directory / "out.md").open("rb") as src:
        data = src.read(2 * MIB + 1)
    if len(data) > 2 * MIB or target.name != f"result-{hashlib.sha256(data).hexdigest()}.md":
        raise ValueError("output changed since observation, inspect the new result")
    if target.exists():
        if target.is_symlink() or target.read_bytes() != data:
            raise ValueError("collected evidence changed")
        return
    used = sum(n for _, done, n in usage(con) if not done)
    if used + len(data) > LIVE_BYTES:
        raise ValueError("evidence budget full, resolve other tasks before collecting")
    with tempfile.NamedTemporaryFile(dir=directory, delete=False) as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
    os.replace(f.name, target)


def write(con, root, state, starting, replying=False):
    con.execute("BEGIN IMMEDIATE")
    current = con.execute("SELECT uid, version, done FROM runs WHERE root=?", (root,)).fetchone()
    if state["version"] == 0:
        if current:
            if not starting or not current[2] or state.get("replaces") != current[0]:
                con.rollback()
                return False
            # Keep the previous completed batch under its own read-only key.
            # The default session path now names the new batch.
            archive = root + "/history-" + current[0]
            con.execute("UPDATE runs SET root=? WHERE root=?", (archive, root))
    elif not current or current[:2] != (state["id"], state["version"]):
        con.rollback()
        return False
    state.pop("replaces", None)
    capture = state.pop("capture", None)
    state["version"] += 1
    body = json.dumps(state, ensure_ascii=False, separators=(",", ":"))
    done = (all(t["status"] != "open" for t in state["tasks"])
            and all(a.get("closed") and not a.get("intent") for a in state["attempts"]))
    if len(body.encode()) > (MAX_RUN // 2 if starting else MAX_RUN):
        raise ValueError("run metadata limit reached, finish current tasks and start a new run")
    if starting:
        used = con.execute("SELECT coalesce(sum(length(CAST(body AS BLOB))),0) FROM runs WHERE done=0").fetchone()[0]
        if used > CATALOG // 3:
            raise ValueError("active catalog metadata budget reached, inspect op=runs")
    con.execute("DELETE FROM runs WHERE root=?", (root,))
    con.execute("INSERT INTO runs VALUES(NULL,?,?,?,?,?,?,?,?)",
                (root, state["id"], state["version"], state["project"], state["owner"],
                 state["epoch"], int(done), body))
    if capture:
        snapshot(con, next(a for a in state["attempts"] if a["id"] == capture))
    if starting or done or replying:
        trim(con, starting or replying)
    con.commit()
    try:
        clean(con)
    except (OSError, sqlite3.Error):
        # The mutation is already committed. Retry cleanup on the next visit.
        pass
    return True


def main():
    os.umask(0o077)
    home, action, root = sys.argv[1:]
    con = connect(Path(home))
    if action == "get":
        row = con.execute("SELECT body, done FROM runs WHERE root=?", (root,)).fetchone()
        if not row:
            print(json.dumps({"new_id": uuid.uuid4().hex}))
        elif row[1]:
            print(json.dumps(dict(json.loads(row[0]), next_id=uuid.uuid4().hex)))
        else:
            print(row[0])
    elif action == "runs":
        clean(con)
        sizes = {path: n for path, _, n in usage(con)}
        rows = [dict(run=path, project=project, owner=owner, epoch=epoch, done=bool(done),
                     bytes=sizes.get(path, 0), run_id=uid)
                for path, project, owner, epoch, done, uid in con.execute(
                    "SELECT root, project, owner, epoch, done, uid FROM runs ORDER BY seq DESC")]
        print(json.dumps(dict(runs=rows,
                              history_bytes=sum(r["bytes"] for r in rows if r["done"]),
                              live_bytes=sum(r["bytes"] for r in rows if not r["done"]),
                              catalog_bytes=(Path(home) / "catalog.sqlite3").stat().st_size,
                              history_limit=HISTORY, history_bytes_limit=HISTORY_BYTES,
                              live_bytes_limit=LIVE_BYTES, catalog_limit=CATALOG)))
    else:
        print("ok" if write(con, root, json.load(sys.stdin), action == "start", action == "reply") else "retry")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, sqlite3.Error) as exc:
        sys.exit(str(exc))
