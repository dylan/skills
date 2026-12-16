## Verdict: Revise

The proposal targets real gaps confirmed in v0.5.0: `ack` clears `pending` (`plugins/rex-workers/skills/rex-workers/rex-worker.lua:399-413,1138`), closed panes vanish from default `list`/`resume` (`:1126`), `start` creates worktrees and blocks before saving metadata (`:807-841`), `token` ignores rewritten `out.md` bytes (`:368-371`), and state classification drifts across `watch`, `wait`, and `list` (`:653,889-904,1128`). Separating durable tasks from terminals, recording launch intent first, hashing output revisions, and unifying pure Lua reconciliation are the right core choices. Revise before implementing to fix blocking protocol and storage gaps and trim avoidable complexity.

## Prioritized Findings

### 1. Cross-session discovery and multi-session attempts are unspecified
- **Evidence:** `docs/rex-workers/task-recovery.md:45,144-149,179-182` require resuming from a new session with no context. Today `rex-worker.lua:203-215` derives `RUN` from `$TMPDIR` and `SID`, rejects `m.session_id ~= SID`, and binds all probes to one `SID`.
- **Sequence:** `T1` spawns `T2` in session `S1`, its pane closes, context drops, and `op=resume` runs in `S2`. `S2` cannot find `S1`'s database; if `S1` died or still holds a sibling worker, single-`SID` probing fails or blocks `start task=T2`.
- **Mitigation:** Index open runs under a user state dir (`repo_root`, `cwd`, `status`) so `resume` finds matches (listing ambiguous ones). Bind `session_id` per Attempt, distinguishing gone sessions from unreachable Rex servers.
- **Test:** Create `T2` in `S1`, close its pane, kill `S1`; run `op=resume` in `S2` without `run=`/`session=` and launch `start task=T2`.

### 2. Ownership and handoff lack a CLI contract and deadlock on crash
- **Evidence:** `task-recovery.md:28-58,71,89-90,124,181-182` mandate `Owned → handoff requested → owned by successor`, non-authoritative heartbeat expiry, and stale-owner rejection, yet define no `owner`/`generation`/`handoff`/`adopt` ops. Each `rex do` is transient (`rex-worker.lua:1152-1154`) and Rex's `session.own_block` is connection-scoped, giving no persistent coordinator identity.
- **Sequence:** Coordinator C1 (`gen=1`) creates `T2` and crashes. C2 runs `op=resume`. Line 71 has no transition out of `Owned` without C1 requesting handoff; making `resume` auto-increment breaks read-only inspection.
- **Mitigation:** Replace multi-state handoff with one monotonic `lease_epoch` per run. Keep `resume`/`list` read-only, add explicit `op=claim` (`force=true` after crash), and require `epoch=` on mutations. Scope nested workers to their parent subtree (fixing `rex-worker.lua:1125`, where root `list` hides `<dir>/run` children).
- **Test:** C1 starts `T1`, C2 runs `op=claim`, then C1's `epoch=1` `ack`/`resolve` fails while `resume` preserves `epoch`.

### 3. Uncertain operations have no recovery op, and `ack` deduplication is ambiguous
- **Evidence & hypothetical race:** `task-recovery.md:36-40,68,72,120-123` block conflicting actions on `uncertain` operations and deduplicate retried `ack ... disposition=followup`. In `rex-worker.lua:1044-1056`, paste and Enter are separate `block.event` calls with no `idempotency_key` (Rex API rev 31). A crash between them leaves an un-clearable `uncertain` operation blocking `reply`/`resolve`. Keying `ack` solely on `expected` either prevents parallel follow-ups from one review (`plugins/rex-workers/skills/rex-workers/SKILL.md:285`) or hides mismatched retry payloads.
- **Mitigation:** Track only `reserved` launch and `reply_pending` on Attempt plus `op=reconcile attempt=… action=confirm|abort`. Key `ack` on `(attempt_id, revision)` rejecting payload mismatches, and allow multiple follow-ups explicitly.
- **Test:** Fault-inject a crash between paste and Enter; assert `reply`/`resolve` fail until `op=reconcile` runs.

### 4. SQLite-via-CLI conflicts with Rex Lua and existing concurrency
- **Evidence & unknowns:** `task-recovery.md:68,144-156` favor per-run SQLite via CLI, while `tests/rex_workers_test.py:376-380` runs parallel `start`s and `rex-worker.lua:66-72` uses an unsynced fixed `.tmp` file. Linux `sqlite3` CLI availability is unverified; one-shot `rex.exec` cannot hold transactions open across Lua logic, forcing invariants into fragile generated SQL (quoting/dot-command risks). A plain JSON snapshot lacks kernel-released locks on macOS (no `flock` CLI; `mkdir` locks stick after `SIGKILL`).
- **Mitigation:** Persist one pure-Lua versioned JSON snapshot—either in a single-row SQLite blob via hex stdin (`BEGIN IMMEDIATE`, `WHERE version=?`, `busy_timeout`) or behind a small `fcntl.flock` + `fsync` + unique-tmp rename helper—after verifying host support.
- **Test:** Run 5 concurrent `start`/`ack` calls with mid-write `SIGKILL`; verify intact state and no wedged lock.

### 5. Snapshot timing, watchdog exit, and cleanup rules clash with current behavior
- **Evidence & hypothetical race:** `task-recovery.md:91-94,122,125,147-150` vs `rex-worker.lua:692-717` and `SKILL.md:178,334`. Snapshotting `out.md` on every poll makes `watch`/`list` stateful, risks partial-write capture, and grows unboundedly outside `$TMPDIR`. `ops.watch` exits when `not any_open` (`:712`), losing Activity alerts when the last worker externally closes and leaving post-close follow-ups unalerted. Per-attempt cleanup outcomes (`task-recovery.md:92`) clash with leaving worktrees for review (`SKILL.md:334`).
- **Mitigation:** Hash `out.md` on read, snapshot only at settled report/`ack`/close with size/prune limits, keep the watchdog alive while uncollected results exist (documenting closed-pane tasks rely on `resume`), and gate completion on open attempts only.

### 6. Falsification misses imperative crash seams and subprocess speed limits
- **Evidence:** `task-recovery.md:161-177`; `tests/rex_workers_test.py:33-38`. Comparing a Python model only against pure reconciliation misses crash races across `worktree`, `launch`, `paste`, `enter`, and commit; live `rex do` subprocesses are too slow for Hypothesis shrinking.
- **Mitigation:** Split pure reconciliation and an imperative shell over an injectable `rex`/FS adapter (paths relative to `SKILL.md` per `AGENTS.md:35`) so Hypothesis drives both with seam fault injection in a persistent Lua runner, replaying shrunk counterexamples in live Rex.

## Complexity to Cut Without Losing the Core Goal

- **Ownership/handoff state machine (`task-recovery.md:71,124`):** Replace with `lease_epoch` + `op=claim`.
- **Generic `Operation` table (`:72`):** Fold into Attempt `reserved`/`reply_pending` + `op=reconcile`.
- **Required-vs-optional child policy & per-attempt cleanup verdicts (`:86-87,92`):** Block parent resolution while any child is `open`; gate completion on open attempts.
- **Multi-table SQLite schema (`:145-147`):** Use one locked versioned JSON snapshot.
- **Two-step `ack` + `resolve` overhead (`:41-43`):** Keep `ack disposition=resolved` as the single-worker closeout path so normal runs stay four ops (`start`, `wait`, `ack`, `close`).
