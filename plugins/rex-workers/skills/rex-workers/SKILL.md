---
name: rex-workers
description: Use when asked to hand work to workers, fan out or parallelize jobs, or get a second agent's review. Also use to run another agent in the background, to orchestrate agents in Rex, or to save preferences with "rex workers init", "/rex-workers init" or "set up rex-workers". Runs coding agents such as Claude Code, Codex and Copilot as interactive workers in Rex terminals from a brief per job, follows their status, answers their questions, collects their results and closes them. Needs to run inside a Rex terminal.
argument-hint: <the work to split across workers>
---

# Rex workers

**Supervise by default.** A launch announcement is a progress update. Immediately call `op=wait` (use `timeout=0` when running `wait` inside a background shell call so it settles without expiring) and keep handling results in this turn. Never send a final answer with outstanding workers unless the user chose detached execution or you need their input to proceed. After a finite `op=wait` timeout (`exit 5`), never end your turn until a replacement `op=wait` is running and confirmed. If interrupted, [resume the run](#resume-a-run) before launching replacements.

The current agent coordinates the work. Keep orchestration in this conversation. Follow the user's or project's plan, dependencies, acceptance criteria and review policy. A unit of work can come from a conversation, ticket, spec or file. Give each worker a concrete task in its own Rex terminal. Use Rex for visibility and interaction, and the Lua watchdog for monitoring. Never launch another agent just to manage workers.

A worker is an ordinary interactive agent session, such as `claude` or `codex`, started with the brief as its first prompt. The agent reports its own state with Rex's Program Status Protocol (OSC 7501): working, done, blocked on a question or a permission, idle, or failed. Rex shows those reports on the worker's pane or tab. `rex-worker.lua` follows them through Rex events and returns from `wait` when a worker needs the orchestrator. The orchestrator answers by typing into the worker's terminal with `reply`, and the worker carries on in the same session.

This skill needs a reachable Rex server, the `rex` CLI, Python 3.9+ with standard-library SQLite and each worker's agent on the PATH. It was tested with Rex 1.0.1 and Claude Code, Codex and Copilot workers. An agent that doesn't report Program Status still runs, but `wait` only sees it when its program exits, and `close` needs `force=true` while it runs, since it stays `starting`.

## Check Rex before running workers

Do this once per run, before writing briefs or creating worktrees. Skip it for configuration-only requests such as `init`.

1. Load the installed `rex` skill and follow its guidance on session context. If the skill isn't installed, read `rex skill show`. If the CLI is missing, report that and stop.
2. From the shell that will run workers, run `rex --autostart=false --timeout 3s ls --json`. This checks access without starting a server. If it fails, stop and report the error. A socket permission denial means this shell lacks access. Report the denial without restarting Rex or seeking broader permissions.
3. Honor an explicit target. For nested workers, start with `REX_WORKERS_SESSION` and `REX_WORKERS_PANE`. When Rex identifies your pane reliably, you can also look up its session with `rex --autostart=false session inspect "$bid" --json`. If Rex warns about a shared process or the pane is uncertain, neither `REX_BLOCK` nor `rex whoami` establishes which pane is yours. Use the session list and `rex --autostart=false session inspect "$sid" --json` to match the user's request to a window and pane. Use focus only if the user asked for the focused pane. If the intended target is still unclear, ask which to use.
4. Verify that the full block ID (`bid`) belongs to the intended session (`sid`) in the inspection result. Pass both IDs to every `rex do` call as below. If either disappears, resolve the target again before continuing. For nested runs, preserve the parent worker's inherited session, pane and run directory (see [Workers that run their own workers](#workers-that-run-their-own-workers)).

## The script

`rex-worker.lua` sits next to this file. In Claude Code its path is `${CLAUDE_SKILL_DIR}/rex-worker.lua`; in other agents, use the directory this `SKILL.md` was loaded from. The example assumes `sid` and `bid` hold the verified full IDs. In a fresh shell, supply those values again.

```sh
W="${CLAUDE_SKILL_DIR}/rex-worker.lua"
codex_bin=$(command -v codex) || exit 1
rex do -s "$sid" -b "$bid" "$W" op=start name=review-api cwd=. brief_file=briefs/review-api.md \
  cmd='exec "'"$codex_bin"'" --add-dir "$(dirname "$REX_WORKER_OUT")" "$(cat "$REX_WORKER_BRIEF")"'
rex do -s "$sid" -b "$bid" "$W" op=wait names=review-api
# Copy expected from the worker entry in wait. Verify the question before replying.
rex do -s "$sid" -b "$bid" "$W" op=reply name=review-api "expected=$expected" text="Use option B."
rex do -s "$sid" -b "$bid" "$W" op=wait names=review-api
# Read the result and copy the latest expected value from this worker.
rex do -s "$sid" -b "$bid" "$W" op=ack name=review-api "expected=$expected" disposition=resolved
rex do -s "$sid" -b "$bid" "$W" op=close names=review-api
rex do -s "$sid" -b "$bid" "$W" op=list
```

Every op prints one JSON object on stdout. `wait` also prints a `listening:` line on stderr, so parse stdout only. Pass arguments as `key=value`, or as JSON with `--args @args.json` when a value holds quotes that are hard to nest.

| Op | Arguments | What it does |
| --- | --- | --- |
| `start` | `name cmd`, `brief` or `brief_file`, and optionally `task placement window_close cwd worktree branch base run session execution` and [watchdog options](#watchdog) | Starts the worker's command in a minimized floating pane or a background tab. |
| `wait` | optionally `names timeout all` | Returns pending results until collected or answered. |
| `ack` | `name expected`, optional `disposition followup` | Collects one revision and optionally records acceptance or a child task. |
| `resolve` | `task reason`, optional `outcome` | Records a decision after cleanup. Outcomes are `resolved` (default), `failed` and `cancelled`. |
| `runs` | none | Lists retained runs, project paths, owners and sizes on this host. |
| `claim` | `run epoch reason` | Explicitly transfers a run to this coordinator and advances the epoch. |
| `reconcile` | `attempt rev action reason`, plus `block_id` to confirm launch | Records the verified outcome of an interrupted action without repeating it. |
| `reply` | `name expected` and `text`, `text_file` or `keys` | Types into the worker's terminal: text and Enter, or named keys for pickers. |
| `show` | `name` | Restores the current floating pane or focuses the worker’s tiled block. |
| `hide` | `name` | Minimizes a floating layer that contains only this worker. |
| `close` | optionally `names force` | Closes collected workers. Returns unresolved workers in `kept`. |
| `list` | optionally `all brief` | Shows every open worker, or every worker with `all=true`. Long task briefs (>240 B) are omitted unless `brief=true`; summary/file fields stay present. |
| `resume` | optional `run cwd brief` | Inspects work and restores a missing watcher (`brief=true` includes full task briefs). Can discover a run from a new session. |
| `watchdog` | original `run` and `session` overrides if set | Restarts a missing watchdog for open monitored workers or returns the existing block ID. |

## Start a worker

`start` arguments:

- `name` is lowercase kebab case, at most 32 characters, and unique among open workers. See [Name workers](#name-workers).
- `cmd` is the command line that starts the agent. The script runs it with `sh -c` in the worker’s terminal using the host login environment. The script adds nothing to it, so the orchestrator chooses the agent, model, permission mode and every other flag.
- `brief` holds the brief's text; `brief_file` names a file that holds it. One of them is required. The script saves it as `<attempt directory>/brief.md`, with every `$REX_WORKER_OUT` replaced by the result file's path.
- `placement=floating` (the default) runs the worker in a minimized floating pane over the orchestrator's window; `placement=windows` runs it in its own background tab. See [Where workers show up](#where-workers-show-up).
- `window_close=auto` (the default) lets `close` close a windows worker's tab or a floating worker's pane; `window_close=manual` leaves it open.
- `cwd` defaults to the current directory.
- `worktree=true` (strictly `true` or `false`) creates a git worktree beside the repository, `<repo>-<name>`, on branch `rex-workers/<name>` (or `branch=`), from `base=` or `HEAD`, and starts the worker there.
- `session=` puts the worker's terminal in another Rex session. A floating pane then opens in that session's active window, so the session needs one. Pass the same `session=` to every later op on that worker. `run=` overrides the run directory. Workers in the same session share the default session run until a batch reaches `complete=true` (which archives it); pass an explicit shared `run=` across related waves so a single `op=wait timeout=0` monitors the whole multi-wave batch.

A new `start` creates a task and reserves its attempt before creating a worktree or terminal. Use `task=<id>` to retry an open task or perform recorded follow-up. Wait for an earlier attempt to close first. The response identifies `task`, `attempt`, `run`, `run_id` and `epoch`. If a launch fails partway, inspect the run and any worktree before retrying. Never start a duplicate to recover from a lost response.

The worker's environment has `REX_WORKER_BRIEF`, the path of `brief.md`, and `REX_WORKER_OUT`, the path of `out.md`, the file its result goes in. Pass the brief to the agent as its first prompt with `"$(cat "$REX_WORKER_BRIEF")"`. Resolve the CLI in the coordinator's shell on the Rex host with `command -v`. Prefer its quoted absolute path, including any version manager shim. A noninteractive worker shell can have a different PATH. Only agents that control Rex need the Rex socket. Keep sandbox and approval settings in force.

Adapt these example commands to the task.

```sh
claude --model sonnet --add-dir "$(dirname "$REX_WORKER_OUT")" --permission-mode acceptEdits "$(cat "$REX_WORKER_BRIEF")"
codex --add-dir "$(dirname "$REX_WORKER_OUT")" "$(cat "$REX_WORKER_BRIEF")"
copilot --model auto --add-dir "$(dirname "$REX_WORKER_OUT")" -i "$(cat "$REX_WORKER_BRIEF")"
```

`out.md` sits outside the project, so give the agent write access to its directory, as `--add-dir` does above. Without it, the worker stops at a permission prompt when it writes its result.

### Headless workers

When starting non-interactive one-shot workers (`claude -p`, `codex exec`), wrap the command with `headless-stream.py` sitting next to `SKILL.md` (`${CLAUDE_SKILL_DIR}/headless-stream.py` in Claude Code, or `"$(dirname "$REX_WORKERS_SCRIPT")/headless-stream.py"` for nested workers). It streams JSON events as compact pane progress lines, emits Rex OSC 7501 (`working` only when output arrives, plus `done`/`error` on exit), and preserves the child's exit code:

```sh
python3 "${CLAUDE_SKILL_DIR}/headless-stream.py" --format claude --app claude-worker -- \
  "$claude_bin" -p --output-format stream-json --verbose --model sonnet \
  --add-dir "$(dirname "$REX_WORKER_OUT")" -- "$(cat "$REX_WORKER_BRIEF")"

python3 "${CLAUDE_SKILL_DIR}/headless-stream.py" --format codex --app codex-worker -- \
  "$codex_bin" exec --json --add-dir "$(dirname "$REX_WORKER_OUT")" "$(cat "$REX_WORKER_BRIEF")"
```

Without streaming JSON flags, `--format auto` still passes plain text through safely. Use `--ask-for-approval` only on interactive `codex`, not `codex exec`.

### Pick the agent, model and effort

The agent builds each worker's `cmd` when it starts the worker, from the saved `work` preference, or `review` for a reviewer. Each holds up to three optional fields: `agent`, `model` and `effort`. The agent turns `model` and `effort` into that agent's own flags from what it knows of the agent's CLI, such as `--model` and `--effort` for Claude Code, `-m` and `-c model_reasoning_effort=<level>` for Codex, and `--model` and `--reasoning-effort` for Copilot. Then it adds what every worker needs: `--add-dir` for the result directory, the permission mode the job calls for, and the brief as the first prompt.

For every field the preference leaves out, the agent picks a value per job to fit the task: a stronger model and more effort for a hard design or a tricky bug, a faster one for a mechanical edit. For a reviewer, it prefers a different agent from the author when one is installed.

When a field names an agent that isn't on the PATH, or a model the agent rejects, the agent tells the user and picks another. An agent that fails to start on an unknown model shows `error` in `wait`; read `screen` to tell that case apart from a failure in the work.

## Local state and retention

The Lua controller calls its adjacent `catalog.py` for local SQLite transactions. Keep the skill directory together. The default state directory is `$XDG_STATE_HOME/rex-workers` or `~/.local/state/rex-workers`. The default run path uses the session ID within it. Custom `run=` paths select a workspace for attempt files and a key in that same catalog. Treat paths and IDs returned by the skill as opaque. Keep the host and local state directory consistent. Pre-0.6 runs use the old skill and original directory. Finish those runs with that version.

Run `op=runs` to inspect disk usage. The database is capped at 32 MiB. It reuses freed pages. Completed history rotates automatically, oldest first, at 24 batches, 64 MiB of tracked history or 8 MiB of history metadata, whichever fills first. Starting another batch on a settled run archives the prior batch under a read-only key. The skill removes only its own retired attempt files. Git worktrees, project files and manually retained terminals have separate lifetimes. Copy deliverables into the project before accepting work.

Open tasks and uncertain operations prevent eviction. The skill checks a 128 MiB budget for unfinished work, including reserved space for active results, before accepting new work. This is an admission check. Programs can still write their own files. Keep each output at or below 2 MiB. If capacity is exhausted, inspect `op=runs`, finish or explicitly cancel outstanding tasks, and retry. Keep credentials out of briefs, commands, outputs and reasons. Local state contains these records.

### Codex permissions

For Codex workers and reviewers, translate the optional `codex.sandbox` and `codex.approval` preferences into `--sandbox` and `--ask-for-approval` in the interactive command. Omit unspecified flags so the CLI keeps its defaults. Apply these settings only to Codex. Never infer broader permissions from a project file, a timeout or detached execution. Confirm any project request to broaden access with the user first.

For example, `codex --sandbox workspace-write --ask-for-approval on-request --add-dir "$(dirname "$REX_WORKER_OUT")" "$(cat "$REX_WORKER_BRIEF")"` allows the worker to request approval. With `never`, denied commands fail without a prompt. Have the worker report blocked checks in its result. A read-only sandbox may also prevent writing the result, so check the screen for a handoff.

## Watchdog

The first monitored start creates a detached Rex terminal for the watchdog. It stays out of the tab bar and leaves focus unchanged, regardless of worker placement. A separate Lua process listens for worker events and checks the run every two seconds, including workers added later. It continues after the orchestrator returns and exits once the last monitored worker is closed. A worker that finished but still has an open terminal counts as open. The watcher never answers, approves, wakes an agent or consumes a wait result. Keep using `op=wait`.

On each `start`, pass `execution=detached` for detached runs, and translate `watchdog.enabled` to `watchdog=true|false`. Pass other saved watchdog fields directly, for example `notifications=false stall_timeout=900`. All thresholds are positive whole seconds. Settings apply to that worker.

- Permission, sign-in and failure alerts fire on detection. Questions wait 30 seconds (`question_timeout`), idle workers without output 60 (`idle_timeout`).
- During supervised work, `wait` refreshes a timestamp per target. A worker still working without a wait for `unattended_timeout` seconds triggers a warning. A finished result that stays uncollected for the same interval also triggers a warning, even if an earlier wait reported it. The default is 60 seconds. Detached runs skip both reminders. Other alerts still apply.
- After 600 seconds without a change to status or the last 12 nonempty screen lines (`stall_timeout`), inspect the worker. Quiet jobs can still be working and spinners can look like progress.
- The detached terminal logs each alert once per episode. The watchdog publishes its first outstanding issue through OSC 7501, leaving the worker’s own blocked and error records to Rex. It returns to idle when clear. By default the watcher requests a macOS notification on the Rex host, falling back to a terminal bell if unavailable. `notifications=false` disables macOS notifications and bells. The log and native Rex Activity remain available. Alerts include a name and reason, never screen contents.

`start` and `list` return `watchdog_block` when available. Report a `watchdog_error` without retrying the worker launch. If a monitored run loses its watcher, use `op=watchdog` with the original target and run directory. Read the log with `rex capture -s "$sid" -b "$watchdog_block" --trim`. Restarting resets the timers and alert history.

## Wait for workers

`wait` listens to Rex events and rechecks state and output files every two seconds. It checks again before returning because `out.md` can arrive after `done`. Without `names`, it covers every open worker in the run. By default it wakes for the first unresolved result. With `all=true`, it waits until all outstanding workers have results or the deadline passes. If all results are collected, it returns immediately with an empty `pending` list.

`wait`, `list` and `resume` include `pending`, the names of workers still working, waiting for input or awaiting collection in that operation's scope. A result stays pending if the wait response is lost. Another wait returns it again. When waiting on a subset, check the whole run with `op=list` before concluding.

Each worker entry includes the following fields.

- `reported` means a wait prepared this result for delivery. `collected` records an explicit acknowledgement. `closed` means the skill stopped tracking the worker. These are independent of whether the terminal still exists.
- `expected` identifies the worker block, turn, status and SHA-256 digest of the observed output when present. Copy it verbatim when acknowledging or replying.

- `result` says what to do next: `finished`, `attention`, `failed`, or `working` for a worker that hasn't settled yet.
- `state`, `kind` and `msg` come from the worker's own report. `state` is `working`, `done`, `blocked`, `idle` or `error`, or `starting` before its first report, `exited` after its program ends, and `closed` once its terminal is gone.
- `out` and `out_exists` say where the result goes and whether the worker wrote it.
- `screen` holds the last 40 non-empty lines of the worker's terminal, so the orchestrator can read a question asked in plain text or a prompt the agent drew.

| `result` | When |
| --- | --- |
| `finished` | `done` with `out.md` written, or the program exited 0 after writing it. |
| `attention` | `blocked`, `idle` for more than 3 seconds, or `done` without `out.md` while the agent still runs, which usually means the worker asked something in plain text and is waiting. |
| `failed` | `error`, the program exited without a result, or the terminal closed. |

Read the JSON even on a nonzero exit. Exit 3 means failure, 4 means attention, 5 means timeout, 0 means success and 1 means a script error. Failure and attention take priority over timeout. If the deadline expires before the wait condition is met, `timed_out: true` is present even with partial results under `all=true`. Handle those results before waiting again. The default is 540 seconds; `timeout=0` disables the deadline and waits until the workers settle (recommended when invoking `op=wait` inside a background shell call while the watchdog handles stall detection). If a finite `op=wait` exits 5, inspect progress or launch a replacement `op=wait` before ending your turn.

## Acknowledge a result

Read the delivered `evidence` or `out` of a `finished` worker, or investigate a `failed` worker. Use `op=ack name=<worker> "expected=$expected"` with the current token. A plain acknowledgement leaves the task open for a decision. A new wait can replace the provisional delivery copy. The receipt points to the collected revision.

- When the brief is satisfied, add `disposition=resolved`. Normal close of that same revision finalizes the task.
- When work remains, add `disposition=followup "followup=Fix the findings in the review"`. The receipt and open child are saved together. Repeating the same acknowledgement returns the same child. Conflicting retries fail. Use the child's ID as `task=` on a new start or handle it directly. Decide the child before the parent.
- After closing a collected attempt, use `op=resolve task=<id> "reason=Verified against the brief"` for a separate decision. Use `outcome=failed` or `outcome=cancelled` and give the reason when appropriate. Force-closing a pane leaves the decision open.

A changed token requires reading the latest evidence. A failure receipt alone cannot complete the task. Normal close can leave tasks open after the last pane disappears.

Only `finished` and `failed` accept acknowledgement. Answer a prompt with `reply` or let the user respond directly. Leave unanswered prompts out of subsequent waits for other workers until you can act on them. Never acknowledge another coordinator’s workers. A watchdog reminder cannot wake an agent that has ended its turn.

## Resume a run

Recheck the target and use `op=list run=<path>` when known. If the path was lost, `op=runs` lists candidates. From a fresh session `op=resume cwd=<original project>` can find a single unfinished match. If several runs match, inspect the candidates and select the right `run=`. Match names, directories and briefs. Ask if ownership is unclear. Keep passing the chosen `run=` to subsequent operations.

Inspection and watcher repair never transfer ownership. The initial coordinator is identified by its Rex block. A successor must first confirm responsibility and use `op=claim run=<path> epoch=<observed> "reason=Previous coordinator stopped"`. Pass the new `epoch=` on all subsequent mutations. A stale epoch is refused. Processes sharing a coordinator pane and epoch share authority. Nested workers inherit their own scope.

Inspect `uncertain` first. It includes active operations, so check whether the original invocation is still running. If it stopped, inspect the terminal, Git and output files. Use `op=reconcile attempt=<id> rev=<revision> action=confirm "reason=<observed effect>"` for an established effect. Confirming launch also needs the verified full `block_id=`. Use `action=absent` only after establishing absence. If still ambiguous, keep it pending and ask. A confirmed paste may still need Enter. Never replay uncertain input, launch a second worker or remove a possibly used worktree.

Handle pending workers before waiting again. Use the attempt's session ID and block for inspection. Then inspect `tasks`, including the recorded next action, evidence and nested scopes. An empty `pending` says nothing about open tasks. Root `list` and `resume` expose `open_tasks`, `uncertain`, `cleanup` and `complete`. A successful run requires `complete=true`. Failed or cancelled tasks are terminal but prevent success. The watchdog alerts while workers are present. Returning to the run is how someone discovers work after the last pane closes.

## Reply to a worker

Use the worker’s `expected` value from `wait`, `list` or `resume` with every reply. Verify the current screen before sending input, especially if the user may have replied directly. The token identifies the block, turn and Rex status. A screen change without a status update can go undetected. If the status changed or delivery failed, inspect the terminal again. Never blindly replay input. Without a token, the script checks the last reported wait status when available.

`reply name=<n> expected=<token> text="..."` sends a native paste event followed by Enter. `text_file=` reads the text from a file.

`reply name=<n> expected=<token> keys=down,enter` sends keys for pickers and prompts: `up`, `down`, `left`, `right`, `enter`, `esc`, `tab`, `space`, `backspace` and `ctrl-c` by name, and anything else, such as `1` or `y`, as typed. Read `screen` first to see which option is selected.

Rex encodes paste and key events for the terminal’s current mode. Send multiline input only when the program supports bracketed paste. Queuing input does not prove the program acted on it.

Acknowledge finished work before starting another turn. When `out.md` exists, a text reply archives it as `out.N.md`. A reply with only keys leaves the file in place.

## Name workers

Name each worker for what it's doing, in two to four plain lowercase words joined by hyphens, such as `review-api`, `checkout-copy` or `fix-focus-rings`. Names are labels for people; nothing in the script depends on them. Number parallel variants of the same job (`banner-option-1`, `banner-option-2`), and never reuse a name in the same run while its terminal is open.

## Where workers show up

The agent passes the saved `placement` to every `start` as `placement=`. In every placement, starting a worker never takes focus, the worker's terminal is labeled with its name, and `rex capture -s "$sid" -b "$worker_block" --trim` shows its whole screen. Rex shows the agent's own icon and state on the pane or tab and lists it in the tab popover. `wait`, `reply`, `list`, worktrees and nested workers work the same in each.

**Floating** (`placement=floating`, the default). Each worker runs in a floating pane over the orchestrator's window, labeled with its name and minimized at once to a chip in the window's bottom-right corner. `op=show` restores the pane, and `op=hide` minimizes it again. Neither moves focus.

**Windows** (`placement=windows`). Each worker runs in its own tab, labeled with its name and opened in the background. `op=show` switches to the worker's tab; `op=hide` refuses, since the user switches tabs instead.

**User changes.** Respect manual layout changes. `list`, `show` and `hide` use live placement. A tiled worker reports `windows` even when sharing a tab. A detached worker remains detached. Showing a tiled worker focuses that block. Hiding a shared floating layer is refused to protect other panes.

**Closing tabs and panes.** Normal cleanup keeps workers with unfinished work, unresolved prompts or uncollected results. Read `kept` and resolve each entry. Use `force=true` only for intentional cancellations. With `window_close=manual`, closing stops tracking the worker and leaves its terminal available. `list all=true` shows `closed=true` and `left_open=true` in that case. A terminal left open keeps its label. Choose another name until the user closes it.

Nested workers inherit their parent's `placement` and `window_close` unless their `start` passes others.

## Write the brief

A worker knows only its brief and the files it reads. Write each brief to a file and pass it with `brief_file=`. Every brief covers:

1. **Goal.** One or two sentences on what to produce and why.
2. **Where.** The repository or worktree, the branch, and the files to read first, such as `AGENTS.md` and a spec.
3. **Scope.** The files or areas it owns, and what it must not touch. When workers run in parallel on one checkout, name the boundary explicitly.
4. **Constraints.** Project rules that apply: no commits, no pushes, test commands, style rules.
5. **Output.** Exactly what the result must contain, such as a list of findings with file and line, or a summary of changed files and test results. End the brief with: "Write your result to `$REX_WORKER_OUT`, then stop." The script puts the real path in its place. The result file is all the orchestrator reads.
6. **Questions.** Include this paragraph verbatim:

   > If you reach a decision you can't make from this brief and the code, stop and ask. Use your tool for asking the user a question if you have one; otherwise ask in plain text, with the options you see, and end your turn. Don't guess, and don't do the rest of the work first.

Keep briefs self-contained. Don't write "as discussed" or refer to this conversation.

## Saved preferences

Two YAML files hold the choices the user doesn't want to make on every run:

- `~/.config/rex-workers/config.yaml` holds the user's defaults.
- `.rex-workers.yaml` at the repository root holds the project's choices. A team can commit it.

The agent reads both before it plans the work. A key in the project file wins over the same key in the user file, and what the user says in the conversation wins over both. Every key is optional; without one, the agent does what the rest of this skill describes. The script never reads these files, so the agent passes each value on itself, such as the saved timeout as `timeout=` to `wait`.

```yaml
# Who monitors workers: supervised | detached
execution: supervised
watchdog:
  enabled: true
  notifications: true
  unattended_timeout: 60
  stall_timeout: 600
  question_timeout: 30
  idle_timeout: 60
# Optional flags for Codex workers and reviewers
codex:
  sandbox: workspace-write
  approval: on-request
# Where workers run: floating | windows
placement: floating
# Whether close closes the worker's tab or pane: auto | manual
window_close: auto
# Agent, model and effort for workers. Each field is optional.
work:
  agent: claude
  model: sonnet
  effort: medium
# Agent, model and effort for the review round. Each field is optional.
review:
  agent: codex
  effort: high
# When a worker gets its own git worktree: always | parallel-writers | never
worktrees: parallel-writers
# How to answer a folder trust prompt in a new worktree: ask | session
trust: ask
# Default timeout= for wait, in seconds (0 waits until settled).
timeout: 540
# Anything else, in plain text.
context: |
  Use Codex to review anything in Rust.
```

| Key | What the agent does with it |
| --- | --- |
| `execution` | `supervised` (default) follows the run through review and cleanup. `detached` hands monitoring to the user after launch. Only detach on a user request or a preference the user chose. |
| `watchdog` | Enabled by default. See [Watchdog](#watchdog) for flags, thresholds and notifications. |
| `codex` | Optional `sandbox` (`read-only`, `workspace-write`, `danger-full-access`) and `approval` (`on-request`, `never`). See [Codex permissions](#codex-permissions). |
| `placement` | Passes it as `placement=` to every `start`: `floating` (the default) or `windows`. See [Where workers show up](#where-workers-show-up). |
| `window_close` | Passes it as `window_close=` to every `start`: `auto` (the default) or `manual`. |
| `work` | Builds each worker's `cmd` from its `agent`, `model` and `effort`, and picks any field it leaves out to fit the job. See [Pick the agent, model and effort](#pick-the-agent-model-and-effort). |
| `review` | Builds each reviewer's `cmd` the same way. |
| `worktrees` | `always` gives every worker that edits files `worktree=true`. `parallel-writers` follows step 3 of [Run the work](#run-the-work). `never` starts every worker in the checkout, so the agent gives parallel writers disjoint files or runs them in order. |
| `trust` | `ask` leaves every trust prompt to the user. `session` lets the agent answer a folder trust prompt in a new worktree with the agent's session-only option. See [Prompts](#prompts). |
| `timeout` | Passes it as `timeout=` to every `wait` (`0` waits until workers settle; default `540`). |
| `context` | Follows it while planning, as standing instructions from the user. |

When a file has a key this table doesn't list, or a value outside the ones listed, the agent tells the user and ignores that value. When a file doesn't parse, the agent tells the user and ignores the file.

`config.template.yaml`, next to this file, lists every key with its allowed values and default. [Set up with init](#set-up-with-init) walks the user through it.

When the agent has to ask the user one of these choices, it offers to save the answer: to `.rex-workers.yaml` when the choice is about this project, otherwise to the user file. It saves only after the user says yes, and creates the file if needed. It changes only that one key and keeps every comment and other key.

The agent never asks for `work` or `review`. When the user says which agent, model or effort to use for workers or for review, during a run or after it, the agent offers to save it to `work` or `review` the same way. It saves only the fields the user named, such as `review.agent` alone, and keeps the map's other fields.

## Set up with init

When the user says "rex workers init", "/rex-workers init" or "set up rex-workers", the agent runs this flow instead of starting workers:

1. **Ask where to save:** the project, as `.rex-workers.yaml` at the repository root, or the user's defaults, as `~/.config/rex-workers/config.yaml`. Outside a git repository, only the user file applies.
2. **Read both files**, if they exist, for the current values.
3. **Ask about each key** in the order of `config.template.yaml`: `execution`, watchdog and notification preferences, optional Codex sandbox and approval settings (offer to keep CLI defaults), `placement` (`floating` or `windows`), then `window_close`, `worktrees`, `trust` and `timeout`, and `context` if the user wants to add standing instructions. Offer the current value, or the default, with the allowed values. Ask several keys in one message where the agent's question tool allows it. The user can skip any key.
4. **Write the file.** For a new file, copy `config.template.yaml` and uncomment each answered key with its answer. Leave skipped keys commented out, since a set key in the project file overrides the user file even when it holds the default. For an existing file, change or add only the answered keys, and keep every comment and other key. Create `~/.config/rex-workers/` if needed.
5. **Check the result** against the template: every set key is known and every value allowed. Then show the user the whole file.

Init doesn't ask about `work` or `review`. The user can set them by hand in the file, or the agent offers to save them later, when the user names an agent, model or effort. Without them, the agent picks per job.

Init never starts a worker, and the agent doesn't commit the project file; the user decides whether the team shares it.

## Run the work

[Check Rex before running workers](#check-rex-before-running-workers), including when resuming a run from a new shell.

1. **Read the saved preferences.** See [Saved preferences](#saved-preferences).
2. **Confirm scope.** Follow the caller’s units of work. Run independent jobs in parallel and respect dependencies.
3. **Isolate parallel writers.** Give each parallel worker that edits files `worktree=true`, unless the briefs give them disjoint files. Read-only workers can share a checkout. A saved `worktrees` value replaces this rule.
4. **Start** every worker, with a `cmd` built from the saved `work` fields and the agent's own picks for the rest, and with the saved `placement` and `window_close` when there are any. Pass the [watchdog options](#watchdog) and keep the session, block, run directory and worker names. Announce the batch as progress with jobs, agents and models. If a launch fails, continue supervising the workers already started.
   - **Detached only:** hand off the names, session, run path and how to resume. Explain that the watchdog can alert but only the user can handle prompts while detached. Report only launch status, leave the workers open and stop here.
5. **Immediately wait** with `op=wait names=one,two` (or omit `names` across a shared multi-wave `run=`) and `timeout=0` when supported in background shell execution, or the saved `timeout=` if set. Omit `all=true` so a single prompt wakes you. If the shell tool yields a running command, continue that command to completion. Never start competing waits, and after any timeout (`exit 5`) never end your turn without an active `op=wait` confirmed running. Repeat steps 5–6 for every batch, including reviewers, until each worker has a result or a reported failure.
6. **Handle each result** before waiting again. Skip previously collected results. Answer prompts, and [acknowledge](#acknowledge-a-result) each inspected success and failure. Keep workers you replied to in the next wait until their new turns settle.
   - For `finished`, check the evidence against the brief. Use the current `expected` with `op=ack` and record acceptance or follow-up as described above. Keep the task open for a decision when needed.
   - `attention` with `kind=question`, or `done` without `out.md`: read `msg` and `screen` for the question. Answer it from the brief, the code or the conversation if you can. If the decision belongs to the user, ask them. Then `reply`, and wait again.
   - `attention` with `kind=auth`: ask the user to sign in directly in the worker pane. Never send credentials through `reply`.
   - `attention` with `kind=permission`, or `idle`: the agent shows a prompt, such as a folder trust prompt or approval for a command. Surface the worker name, requested action and reason immediately. Follow [Prompts](#prompts). While awaiting a user decision, supervise other workers if possible. If you must pause, identify outstanding workers and the decision needed.
   - For `failed`, inspect the screen, exit status and available logs. Record the failure and next action, then acknowledge it. Resolve the problem or report the failure.
   - `working`: keep it in the next wait. On timeout inspect `screen` for missed prompts first. A timeout alone never justifies force-closing a worker.
   - Script or connection error: [resume the run](#resume-a-run). If access remains blocked, report which workers need supervision.
7. **Check** the result against the brief. For requested independent review, use a `cmd` built from the saved `review` fields when there are any. See [Review round](#review-round).
8. **Reconcile and close.** Use root `op=list` across all batches. Inspect uncertain operations, collect results and run `op=close names=...` for collected workers. Check `kept`. Handle outstanding tasks, resolve decisions and recheck the run. Report success only with `complete=true`. Surface failed tasks or any decisions still needed.
9. **Report** to the user: what each worker produced, the review findings and what was done about them, and anything left open, such as worktrees or branches.

## Prompts

Agents ask before they trust a new folder, run a hook, or take an action their permissions don't cover. The script never answers a prompt on its own.

- **Read the prompt** from `screen`. Codex reports its startup prompts as records with ids such as `startup/trust` and `startup/hooks`, which show up in `msg`.
- **Ask the user** about anything that grants trust or permission, unless they already decided in the conversation. Then `reply` with the keys for their choice.
- **Answer a trust prompt without asking only under `trust: session`.** When the saved preferences set it, the agent answers a folder trust prompt in a new worktree itself, with the option that trusts the folder for this session only. It never picks an option that remembers the folder. When the prompt offers no session-only option, the agent asks the user.
- **Prefer the narrowest option**, such as "Yes" for this session over "Yes, and remember this folder", unless the user chose otherwise.
- **Expect a trust prompt in every new worktree**, since it's a folder the agent hasn't seen. Some agents report it as `blocked` with `kind=permission`; Copilot reports it as `idle`.

## Review round

When the user or project calls for independent review, assign it to a fresh worker. The saved `review` fields set its agent, model and effort. Without them, prefer a different agent when one is installed, since it catches different things; a fresh session of the same agent also works.

**Write the brief** from `review-brief.template.md`, next to this file. Copy it, fill in every `<...>` and pass the copy as `brief_file=`. It defines the severities and the result format, so findings from different reviewers can be compared.

- For the base commit, use `git merge-base HEAD <target branch>`, which keeps commits that landed later out of the diff.
- Run the project's checks first and fix what they catch. A reviewer's time is wasted on failures a command can find.
- For a large change, split the review by concern into parallel reviewers, such as API, call sites and visuals, as long as each has a clear area. Together they make one round. Give each its own ID prefix, such as `api-1`.
- Record `git diff --shortstat <base commit>` before the first round.

**Handle each round's findings** yourself. Verify each one against the code before acting. Drop duplicates and anything the code disproves, and set each severity from the template's definitions, whatever label it arrived with.

- **must-fix and should-fix:** send them to the author with `reply` when its context helps, or to a new worker. Ask for the smallest fix, and prefer removing or narrowing code to adding it.
- **optional:** don't fix these. List them for the user as follow-ups.

**Stop and ask the user when the fixes outgrow the change.** After each set of fixes, compare `git diff --shortstat <base commit>` with the first record. If review fixes added more than 50 changed lines or a quarter of the original diff, whichever is larger, or touched a file outside the brief's scope, start no more fixes. Each fix looks cheap alone, and together they become a change nobody asked for.

**Run another round only if behavior changed to fix a must-fix or should-fix finding.** Acknowledge the reviewer's result without a disposition, then `reply` to the same reviewer. If its terminal is gone, give a new one the original brief and the message. The message lists each earlier finding by ID as fixed, with the files changed, or declined, with the evidence. Ask the reviewer to check only those findings and the code changed since its last round, and to mark each ID `resolved` or `open` with a reason.

**Finish** in one of two ways:

- **Approved:** the latest round covers the current behavior, and no must-fix or should-fix finding is open.
- **Not approved:** three rounds ran without approval, or you stopped because the fixes outgrew the change. Continue only if the user asks. Give both sides of each open finding in two or three lines, name any fix no reviewer has seen, and let the user decide. Running out of rounds is never approval.

Report the number of rounds, the outcome, the size of the diff before and after review, and the findings declined or left as follow-ups.

## Nested workers

Keep coordination in the original conversation. If a worker explicitly needs to delegate a concrete subtask, it can use the inherited session, pane, `REX_WORKERS_SCRIPT` and nested run directory. Depth is limited to one extra level. The worker remains responsible for collecting those results and surfacing questions.

Normal cleanup keeps a parent open while a descendant is working, waiting for input or awaiting collection. Inspect the nested run before intervening. `force=true` cascades through descendants, so use it only for an intentional cancellation. If a close fails, recheck the live terminals before trying again.

## Several workers on one brief

Start several workers on the same brief only on purpose: to compare agents or models, or to get different design options. Give each a numbered name, compare their results side by side for the user, and say which you'd pick and why. Never start duplicates to retry a worker; reply to it or start a fresh one instead.

## Worktrees

The script leaves worktrees in place, including on interrupted starts. Inspect them before cleanup and list retained paths in the report. Remove a worktree only after the work has been merged or explicitly discarded.

## Gotchas

- **`done` doesn't mean finished.** An agent reports `done` at the end of every turn, including a turn that ends with a question in plain text. Check `out_exists`, and read `screen` when it's false.
- **Agents report `idle` for a moment at startup.** `wait` counts `idle` only after it has held for 3 seconds.
- **Records outlive the agent.** `done` and `error` stay on the worker's terminal after its program exits, so an agent that failed to start, such as on an unknown model, shows `error` until the worker is closed.
- **Closing a worker's terminal by other means**, such as `rex block close`, counts as `failed` with `state=closed` until `close` stops tracking it.
- **Text with a trailing newline** is sent without it; `reply` presses Enter itself.
