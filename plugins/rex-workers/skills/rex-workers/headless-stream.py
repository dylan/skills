#!/usr/bin/env python3
"""Wrap headless agent CLI runs with Rex OSC 7501 progress updates.

Reads non-interactive stdout/stderr line-by-line via non-blocking pipes and
selectors (avoiding BufferedReader stalls), summarizes structured JSON events
from Claude Code (--output-format stream-json) or Codex (exec --json), passes
plain text through safely, emits OSC 7501 Program Status records only when real
output arrives, and preserves the wrapped process exit code.
"""
from __future__ import annotations

import argparse
import codecs
import json
import os
import re
import selectors
import signal
import subprocess
import sys
import time
from typing import Any


HEARTBEAT_SECONDS = 5.0
MAX_SNIPPET = 120


def sanitize_app(value: str) -> str:
    cleaned = re.sub(r"[^A-Za-z0-9._-]+", "-", value or "").strip("-")
    return cleaned or "worker"


def osc(seq: str) -> None:
    sys.stdout.write(f"\033]7501;{seq}\033\\")
    sys.stdout.flush()


def short(text: str, limit: int = MAX_SNIPPET) -> str:
    line = " ".join(text.split())
    if len(line) <= limit:
        return line
    return line[: limit - 3] + "..."


def format_claude(obj: dict[str, Any]) -> str | None:
    kind = obj.get("type")
    if kind == "assistant":
        message = obj.get("message")
        content = message.get("content") if isinstance(message, dict) else None
        if isinstance(content, list):
            parts: list[str] = []
            for block in content:
                if not isinstance(block, dict):
                    continue
                btype = block.get("type")
                if btype == "tool_use":
                    name = block.get("name") or "tool"
                    inp = block.get("input")
                    detail = ""
                    if isinstance(inp, dict):
                        for key in ("file_path", "path", "command", "pattern", "description"):
                            val = inp.get(key)
                            if isinstance(val, str) and val:
                                detail = f": {short(val, 60)}"
                                break
                    parts.append(f"[{name}{detail}]")
                elif btype == "text":
                    txt = block.get("text")
                    if isinstance(txt, str) and txt.strip():
                        parts.append(short(txt))
            if parts:
                return " ".join(parts)
    elif kind == "tool_use":
        name = obj.get("name") or "tool"
        return f"[{name}]"
    elif kind == "result":
        subtype = obj.get("subtype") or ("error" if obj.get("is_error") else "done")
        res = obj.get("result")
        suffix = f": {short(res, 80)}" if isinstance(res, str) and res.strip() else ""
        return f"[result: {subtype}{suffix}]"
    return None


def format_codex(obj: dict[str, Any]) -> str | None:
    kind = obj.get("type")
    if not isinstance(kind, str):
        return None
    if kind in ("item.started", "item.completed"):
        item = obj.get("item")
        if isinstance(item, dict):
            itype = item.get("type") or "item"
            if itype == "command_execution":
                cmd = item.get("command")
                state = "done" if kind.endswith("completed") else "run"
                return f"[cmd {state}] {short(str(cmd or ''), 72)}"
            if itype == "agent_message":
                txt = item.get("text")
                if isinstance(txt, str) and txt.strip():
                    return short(txt)
            if itype == "reasoning":
                txt = item.get("text")
                if isinstance(txt, str) and txt.strip():
                    return f"[thinking] {short(txt, 72)}"
            return f"[{kind}: {itype}]"
    elif kind == "turn.completed":
        return "[turn completed]"
    elif kind in ("turn.failed", "error"):
        err = obj.get("error")
        msg = err.get("message") if isinstance(err, dict) else (obj.get("message") or str(err or kind))
        return f"[error] {short(str(msg), 80)}"
    return None


def looks_like_claude(obj: dict[str, Any]) -> bool:
    kind = obj.get("type")
    if kind in ("system", "assistant", "result", "tool_use", "tool_result"):
        return True
    return isinstance(obj.get("message"), dict)


def looks_like_codex(obj: dict[str, Any]) -> bool:
    kind = obj.get("type")
    return isinstance(kind, str) and (
        kind.startswith("thread.") or kind.startswith("turn.") or kind.startswith("item.") or kind == "error"
    )


def process_line(line: str, mode: str) -> tuple[str | None, str]:
    stripped = line.strip()
    if not stripped:
        return None, mode
    if mode != "raw" and stripped.startswith("{"):
        try:
            obj = json.loads(stripped)
        except json.JSONDecodeError:
            obj = None
        if isinstance(obj, dict):
            active = mode
            if active == "auto":
                if looks_like_claude(obj):
                    active = "claude"
                elif looks_like_codex(obj):
                    active = "codex"
            if active == "claude":
                return format_claude(obj), active
            if active == "codex":
                return format_codex(obj), active
    return stripped, mode


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Stream headless agent progress with Rex OSC 7501.")
    parser.add_argument("--format", choices=("auto", "claude", "codex", "raw"), default="auto")
    parser.add_argument("--app", default=None, help="Application label for OSC 7501 records")
    parser.add_argument("cmd", nargs=argparse.REMAINDER, help="Command to execute (prefix with --)")
    args = parser.parse_args(argv)
    if args.cmd and args.cmd[0] == "--":
        args.cmd = args.cmd[1:]
    if not args.cmd:
        parser.error("provide a command after --")
    return args


def main(argv: list[str] | None = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)
    app = sanitize_app(args.app or os.path.basename(args.cmd[0]))

    proc = subprocess.Popen(
        args.cmd,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        bufsize=0,
    )
    assert proc.stdout is not None and proc.stderr is not None

    def forward_signal(signum: int, _frame: Any) -> None:
        if proc.poll() is None:
            try:
                proc.send_signal(signum)
            except ProcessLookupError:
                pass

    signal.signal(signal.SIGINT, forward_signal)
    signal.signal(signal.SIGTERM, forward_signal)

    osc(f"state=working:app={app}")
    last_osc = time.monotonic()
    mode = args.format

    sel = selectors.DefaultSelector()
    streams: dict[int, dict[str, Any]] = {}
    for name, pipe in (("stdout", proc.stdout), ("stderr", proc.stderr)):
        fd = pipe.fileno()
        os.set_blocking(fd, False)
        streams[fd] = {
            "name": name,
            "pipe": pipe,
            "buf": bytearray(),
            "decoder": codecs.getincrementaldecoder("utf-8")("replace"),
        }
        sel.register(fd, selectors.EVENT_READ, data=name)

    def emit_progress(name: str, text: str) -> None:
        nonlocal mode, last_osc
        clean = text.rstrip("\r\n")
        if not clean:
            return
        now = time.monotonic()
        if now - last_osc >= HEARTBEAT_SECONDS:
            osc(f"state=working:app={app}")
            last_osc = now
        if name == "stdout":
            rendered, mode = process_line(clean, mode)
            if rendered:
                sys.stdout.write(rendered + "\n")
                sys.stdout.flush()
        else:
            sys.stderr.write(clean + "\n")
            sys.stderr.flush()

    while sel.get_map():
        for key, _events in sel.select(timeout=0.5):
            info = streams[key.fd]
            try:
                chunk = os.read(key.fd, 4096)
            except BlockingIOError:
                continue
            if not chunk:
                tail = info["decoder"].decode(bytes(info["buf"]), final=True)
                info["buf"].clear()
                if tail:
                    emit_progress(info["name"], tail)
                sel.unregister(key.fd)
                info["pipe"].close()
                continue
            info["buf"].extend(chunk)
            while True:
                nl = info["buf"].find(b"\n")
                if nl < 0:
                    break
                raw_line = bytes(info["buf"][: nl + 1])
                del info["buf"][: nl + 1]
                emit_progress(info["name"], info["decoder"].decode(raw_line, final=False))

    rc = proc.wait()
    if rc < 0:
        rc = 128 + (-rc)
    osc(f"state={'done' if rc == 0 else 'error'}:app={app}")
    sys.stderr.flush()
    return rc


if __name__ == "__main__":
    raise SystemExit(main())
