# Recovering unfinished work in Rex Workers

**Reviewed draft · 16 December 2026 · v0.5.0 (`a31dfbc`)** · [Independent review](task-recovery-review.md) · [Response and open decisions](#response-and-open-decisions) · [Implemented behavior](#implemented-behavior)

A reviewer finishes, reports three defects, and gets acknowledged. The coordinator
loses its context before assigning the fixes. On resume there are no pending
workers. Where do the three defects show up?

Today that depends on the conversation or the caller's tracker. The skill
[asks the coordinator to record follow-up](https://github.com/dylan/skills/blob/a31dfbc/plugins/rex-workers/skills/rex-workers/SKILL.md#acknowledge-a-result).
Lua [records collection](https://github.com/dylan/skills/blob/a31dfbc/plugins/rex-workers/skills/rex-workers/rex-worker.lua#L399-L413)
and [omits collected workers from pending](https://github.com/dylan/skills/blob/a31dfbc/plugins/rex-workers/skills/rex-workers/rex-worker.lua#L1120-L1150).
This is a failure sequence inferred from the code. It illustrates how a working
watchdog can coexist with forgotten work.

> Every accepted delegation stays discoverable until someone explicitly resolves
> or cancels it. After an interruption, a returning coordinator can identify the
> owner, inspect the evidence and determine the next action.

Keep one conversational coordinator, ordinary interactive workers and the Lua
watchdog. Keep workflow policy with the caller. An OpenSpec change, issue or
brief can supply a reference and acceptance criteria. The skill never needs to
understand the caller's workflow. This proposal requires no Rex changes, hooks,
management agents, new UI or service.

## What a coordinator would see

Keep `start`, `wait`, `ack`, `reply`, `list`, `resume` and `close`. These examples
show proposed arguments, unavailable in v0.5.0.

```sh
# Accept the reviewed work.
op=ack name=review expected="$token" disposition=resolved

# Alternatively, collect the review and record its follow-up together.
op=ack name=review expected="$token" disposition=followup followup="Fix the three defects in review r7"
```

The second call stores the receipt and creates one open child referencing the
review in one transaction. Retrying the same request returns the same child.
The parent stays open. A plain `ack` records collection and leaves the decision
open. A later `resolve task=…` records an explicit outcome and reason, including
failure or cancellation. Only the caller can decide whether the brief was met.

After a restart, `resume` could return this summary even with the review pane closed.

```text
pending workers   none
open tasks        T1  Review change     waiting for T2
                  T2  Fix findings      assign or handle directly, see T1/r7
uncertain actions none
run complete      no
```

Use `start task=T2` to attach an attempt to existing work. A normal new `start`
creates its task implicitly. Preserve the worker-level `pending` field for
existing callers. Return outstanding tasks, uncertain operations and cleanup
separately. A wait on a subset can never certify the whole run.

## Minimum state

Give each run a stable ID and each task at most one parent. Keep attempts as
history. A worker name is a reusable label. A block ID identifies one terminal.
Neither identifies the obligation across retries.

| Record | Legal changes | Guard |
| --- | --- | --- |
| Task | Open → resolved with a success or failure outcome, or cancelled | Record the decision and evidence. Check required descendants and outstanding operations in the same transaction. |
| Attempt | Reserved → active → ended or lost. Uncertain → a verified state after inspection | Reserve before any external work. Retry with a new attempt ID. Never infer death from silence. |
| Result | Unavailable → available → collected, per revision | Bind the receipt to the attempt, turn and immutable revision. Deliver repeatedly until collected. |
| Ownership | Owned → handoff requested → owned by successor. Unowned work requires explicit adoption | Mutations check the scope, owner generation and record version. Heartbeat expiry only prompts investigation. |
| Operation | Intended → confirmed, known failed or uncertain. Uncertain → reconciled with evidence | Persist a unique operation ID before dispatch. Block conflicting actions while the outcome is unknown. |

Keep current activity, prompt state, wait heartbeat and watchdog health as
observations. Derive the next action from these observations and the records.
A program can exit while its result still needs review. Closing a pane releases
a resource. It cannot erase a task. A failed attempt may lead to another attempt,
and acknowledging a failure alone never signifies success.

### Rules that must hold after every transition

1. Every accepted task has a durable ID, brief, owner or explicit need for adoption,
   and either a decision or a recoverable next action. Every attempt belongs to one task.
2. Collecting one revision cannot collect a different turn, replacement worker or
   changed output. Replaying a receipt cannot duplicate a follow-up.
3. A required descendant blocks parent success until it succeeds or the caller
   explicitly changes the requirement with a recorded reason. Nested workers use
   the same task tree even if their parent process dies.
4. Reject stale owners and stale observations. Serialize conflicting mutations.
   An ownership transfer preserves unresolved operations for the successor.
5. A successful run requires a complete scan, successful required tasks, no
   unreviewed results, no outstanding operations and an explicit cleanup outcome
   for each attempt. Report failed and cancelled work separately. Missing evidence
   or an unreadable registry prevents a success claim.

## One reconciliation function

Follow the [controller pattern](https://kubernetes.io/docs/concepts/architecture/controller/).
Use Rex events to refresh observations promptly. Also rescan periodically, on
resume, before mutation and before reporting completion. The current watcher and
wait already poll. Share the decision logic across them, list, resume and close.

```text
registry snapshot + Rex observations + artifact observations + time
                              ↓
                    pure Lua reconciliation
                              ↓
       outstanding tasks, proposed actions, alerts, cleanup
```

For identical inputs the function gives identical answers. Keep reading Rex,
committing decisions and dispatching actions outside it. Check versions again
before committing. The watchdog may alert. Only the coordinator can answer,
accept, cancel, delegate or retry work. A missing watchdog can be restored on
resume. A missed event cannot be the sole evidence for any required transition.

| Interruption or race | Recovery and limits |
| --- | --- |
| Lost wait response or restarted coordinator | Rebuild outstanding work from the registry. Redeliver uncollected revisions and surface collected tasks awaiting decisions. |
| Crash around worktree creation or terminal launch | Record the target, attempt, worktree path and launch intent first. Inspect Git and Rex before acting. Bind only a verified attempt. Escalate ambiguous matches and leave possible work intact. |
| Worker missing, crashed or moved | Check process and program status plus `session.list_blocks`, including detached blocks. A layout change proves little. Distinguish an unreachable server from a confirmed loss. Keep the task open. |
| Late or rewritten output | Snapshot the bytes and digest when observed. Changed bytes under an unchanged status create a new revision. Recheck before collection and close. If attribution to a turn is ambiguous, require inspection. |
| Human answers or coordinator crashes during paste | Recheck the prompt immediately before input. Record uncertainty if delivery cannot be established. Inspect before any further paste or Enter. |
| Two coordinators or a nested worker | Give one coordinator write authority per scope. Delegate only the child's subtree. Reserve conflicting operations transactionally. Require explicit handoff and reconcile outstanding effects before acting again. |
| Coordinator never returns | Alerts can draw attention while the watcher runs. The registry must remain discoverable after the last terminal closes. Progress requires a returning coordinator or human. |

### Rex and storage boundaries

On Rex 1.0.1 API revision 31, `rex api describe` advertises `idempotency_key`
for `session.new_window`, `session.new_layer` and `session.new_block`. Use one key
per creation intent. Rex describes a short retry interval for the same method
and principal. It gives no durable deduplication guarantee. After an ambiguous
launch, never recreate solely because a label is missing. Today
[launch precedes saving metadata](https://github.com/dylan/skills/blob/a31dfbc/plugins/rex-workers/skills/rex-workers/rex-worker.lua#L840-L841).

`block.event` has no equivalent key. [Paste and Enter are separate actions](https://github.com/dylan/skills/blob/a31dfbc/plugins/rex-workers/skills/rex-workers/rex-worker.lua#L1019-L1064).
A local transaction cannot cover terminal input, user actions, Git or Rex.
A local owner generation can reject stale writes to the registry. It cannot
revoke an input already sent to Rex. The design makes no exactly-once claim for
external effects. A result that appears and vanishes between observations can
also escape detection. Define the last verified snapshot at explicit close as
the end of monitoring, including when the caller keeps the pane open manually.

Prefer one private [SQLite database per run](https://www.sqlite.org/lang_transaction.html)
under a discoverable user state directory outside temporary storage. Store owner
and version fields on tasks, with separate attempts, results and operations.
Use short transactions and unique constraints. Persist immutable result snapshots
before committing references. Keep the registry and evidence on one host with
a shared, persistent local filesystem. Preserve open runs across session loss.
Retain closed evidence until explicit cleanup. Avoid storing terminal transcripts
or credentials.

SQLite adds a dependency. Verify CLI availability, safe parameter passing from
Rex Lua and contention behavior on supported hosts before committing to it.
A single versioned snapshot under an exclusive writer lock is a viable alternative
if it passes the same crash and concurrency tests. Defer a full event log,
dependency graph and independent scheduler.

## How to falsify the design

Start with an independent Python model of obligations, decisions and observable
effects. Use [Hypothesis stateful testing](https://hypothesis.readthedocs.io/en/latest/stateful.html)
to generate and shrink action sequences. Compare the model with the Lua decisions
after every step. Give them the same observations. Keep the model independent of
Lua's status classifications and storage layout.

1. Generate starts, waits, human input, replies, acknowledgements, follow-ups,
   retries, nested delegations, handoffs and closes. Drop, duplicate and reorder
   events. Rewrite output under the same status. Vary clocks and process exits.
2. Interrupt before and after each commit, launch, paste, Enter, snapshot and
   close. Restart with only persisted state. Race two owners on the same task.
3. Check identities of open tasks, receipt versions, child counts and actual
   external calls. After observations settle, repeated scans must converge
   without duplicate effects. An unknown outcome must remain visible.
4. Replay minimized counterexamples in disposable Rex sessions alongside the
   [existing integration suite](https://github.com/dylan/skills/blob/a31dfbc/tests/rex_workers_test.py). Inspect actual
   blocks, files and received input independently of the skill's report.

For the first acceptance test, collect a review with follow-up, drop all conversational
context and close the review pane. Resume from a new session. The same follow-up
must appear exactly once with its evidence and next action. A stale coordinator
must be unable to resolve it.

Build the reference model and that test first. Then add persistence, consolidate
reconciliation and exercise real crash recovery. Ship only when the invariants
hold across interruption points and the ordinary single-worker path still fits
the existing workflow.

## Response and open decisions

A fresh `agy` session running `gemini-4-neon-xhigh` at `xhigh` reviewed the
proposal against the skill, Lua, integration tests and Rex API descriptions.
Its [full report](task-recovery-review.md) is preserved verbatim. **The verdict
was revise.** Line references in the report refer to the draft above. The
following responses are the author's assessment. They have yet to be tested.

| Finding | Recommendation for the next draft | Evidence required |
| --- | --- | --- |
| 1. Finding a run | Give each run its own directory in the user's persistent state directory. Enumerate open runs by project and working directory. List ambiguous matches without taking ownership. Record the Rex session on each attempt. | Destroy the original session and resume from a new one without a run path. Repeat with two matching runs and with an unreachable server. |
| 2. Recovering ownership | Replace the handoff sequence with an explicit claim that advances a generation. Require the previous generation to match before a claim succeeds. Mutations must present the generation issued to that coordinator. Scope nested access to the delegated subtree. | Race two claims after a crash. Only one may win. Inspection and watchdog repair must never transfer ownership. Reject the former owner's writes. |
| 3. Resolving uncertainty | Store the pending action and its phase on each attempt. After inspection, let the owner record a confirmed outcome or a verified absence of effect with supporting evidence. Keep unresolved effects visible. Deduplicate follow-up by attempt, turn and revision. Reject conflicting retries. | Crash between paste and Enter. Recover without retyping. Retry an acknowledgement after losing its response and check that exactly one child exists. |
| 4. Choosing storage | Start with one versioned snapshot and compare-and-swap. Choose its storage only after testing atomicity, crash recovery and host support. A single SQLite row is one option. | Race writers and interrupt commits. Every reader must see a complete version. No stale writer may erase another's work or leave a permanent lock. |
| 5. Collecting evidence | Snapshot at settled delivery, recheck the digest at collection and close, and keep ordinary scans free of writes. Allow explicit retention of panes and worktrees. Bound stored output and surface oversized or incomplete evidence. | Rewrite output during collection, close the final pane externally and recover an uncollected result. Verify that intentionally retained worktrees survive cleanup. |
| 6. Testing effects | Exercise the same Lua code that dispatches actions through replaceable Rex and filesystem adapters. Generate short traces in a persistent runner. Reserve live Rex for independent checks of minimized failures. | Inject a crash on both sides of each external call. Assert the received input and number of actual launches alongside the registry contents. |

Two distinctions matter before implementation. The review raises a portability
risk for SQLite. The existing tests exercise concurrent starts, but they contain
no SQLite implementation to establish incompatibility. Also, the absence of open
attempts alone cannot certify success. A recorded follow-up may still have no
worker. Keep the task-level completion check even if cleanup becomes simpler.

### What happened during this review

The first wait expired after 180 seconds. The worker later exited successfully,
and the next wait returned its report. A shell quoting error prevented the first
acknowledgement. The skill kept the result pending and refused to close the
worker until a valid acknowledgement arrived. This exercised delivery and
collection. No coordinator crashed during the review.

The missing guarantee starts one step later. If the conversation vanished after
collection, the six decisions above would need a durable home. The first recovery
test should use that exact sequence.

## Implemented behavior

The draft above records the design reviewed against v0.5.0. The
[v0.6 skill guide](../../plugins/rex-workers/skills/rex-workers/SKILL.md#local-state-and-retention)
describes the local implementation. Three decisions changed during implementation.

- All sessions on a host share one bounded catalog. Each run occupies one
  versioned SQLite row. Lua owns task transitions and reconciliation. A local
  Python standard-library helper commits snapshots, checks output digests and
  rotates settled history. It runs on demand and keeps no background service.
- Initial ownership uses the coordinator's Rex block. A recorded claim advances
  its generation. `op=resume` can find open work across sessions without claiming
  it. A worker retains its own session ID. External actions remain uncertain
  after a lost response until someone verifies what happened.
- Acknowledging with `disposition=resolved` accepts a particular revision.
  Normal close verifies it again and finalizes the decision. An ordinary
  acknowledgement leaves the task open. Follow-up creates a child in the same
  commit as evidence collection. Old revisions cannot accept rewritten output.

### Retention limits

| Resource | Limit | When full |
| --- | ---: | --- |
| SQLite file | 32 MiB | SQLite rejects a write that would grow the file beyond its page limit. Freed pages are reusable. |
| Settled runs | 24 batches, 64 MiB of metadata and managed files, 8 MiB of metadata alone | Evict the oldest settled runs until all limits hold. A settled batch can include explicitly failed or cancelled work. |
| Unfinished runs | 128 runs, 128 MiB admission budget with space reserved for active workers | Stop admitting work under pressure. Pending tasks remain visible. |
| One result | 2 MiB | Return attention for oversized output. The coordinator must inspect the worker and request or prepare a smaller result. |

`op=runs` reports actual file size and separate tracked byte totals for live and
settled work. The SQLite size includes its metadata pages, so adding the totals
would count some bytes twice. The database limit excludes transient SQLite
journals. Admission checks cannot constrain files a separate process writes.
The catalog is a recovery aid. Keep long-lived deliverables in the project.

### Verification

From the repository root, use Python 3.9 or later for the catalog and Rex
suites. The model suite runs in a separate test environment with Hypothesis
and Lupa. Only the integration suite needs a live Rex server.

```sh
make validate
python3 tests/rex_workers_catalog_test.py
uv run --script tests/rex_workers_model_test.py
python3 tests/rex_workers_test.py
```

The model generates task, receipt and ownership sequences and checks Lua against
an independent set of outstanding obligations. The catalog tests exercise the
SQLite page ceiling, crash rollback, writer races, digest verification and
automatic rotation. The Rex suite uses disposable sessions. It interrupts real
launch and paste calls after the external effect and before the caller gets a
response. It also destroys the original session before recovering a review.
These tests sample failure windows. An agent still has to return to act on
unfinished work.
