# Changelog

## rex-conductor v1.2.0 — 2026-12-30

- **Changed:** `/conduct` no longer asks you to approve every handoff. When tests or the diff settle whether work is right, the lead checks it and commits it. The plan marks which handoffs need you, and the final report lists what you didn't look at. Nothing is pushed until you say so
- A review now comes with a link that's already running, what to try and what you should see. The inbox pane refuses one without them, or whose page doesn't load, and wakes the lead if the page stops loading
- `v` in the inbox opens the page in your browser
- You're asked again only when what you saw has changed
- Approving the plan also lets the lead allow setup and test commands that its briefs name

## rex-conductor v1.1.0 — 2026-12-30

- Answering in the inbox now starts the lead's next turn. Before, an answer reached the lead only while it was still working or waiting, so one given after its turn ended went unnoticed
- When only you can move things on, the lead ends its turn instead of waiting in a loop

## rex-workers removed — 2026-12-29

- **Removed:** `rex-workers` was no longer maintained. `rex-conductor` is a new take on running agents in Rex, not a drop-in replacement. The last version is in the Git history at `5358ecd`

## rex-conductor v1.0.0 — 2026-12-29

- **New plugin:** `conduct` runs work as handoffs to agents in Rex tabs, each with a live diff beside it, and commits the ones you approve. What needs you stays in an inbox pane beside the lead agent. It loads `plan-handoffs`, `start-handoff`, `simplify` and `commit-handoff`. You can also run `simplify` on its own
- `challenge-pr` reviews a pull request or branch by trying to prove it wrong, measures its performance claims and writes a report

## vet v1.0.0 — 2026-12-28

- **New plugin:** a skill that sends a change, plan or question to another vendor's model, tests every finding that comes back and reports which hold up

## rigor v1.2.0 — 2026-12-22

- `narrow`, `range` and `deepen` read the files, docs and tools a task touches before rewriting it, and mark anything they didn't check
- Each opens with one line on what it thinks you want, puts the result before the reasoning and keeps the prompt under 200 words, or twice the original's length if that's longer
- Give them a question and they answer it instead of writing a prompt. They run the result without asking when you already said to
- `narrow` can cut any deliverable, even one you asked for outright, but never a constraint
- `deepen` and `range` work on one deliverable when a request holds three or more, and suggest `narrow`
- `range` can add a second approach when it fixes where the first one breaks, and gives each alternative one line
- `prove` now loads for questions such as "is it safe to close this?", which smaller models used to answer without it
- `prove` deletes every test it writes and offers to add one worth keeping. Its reports are shorter
- Add evals for `prove` in `plugins/rigor/evals`, for `claude plugin eval`

## rex-workers v0.8.0 — 2026-12-22

- **Unmaintained:** this is the last planned version. It gets no more features or fixes.
- Give reviewers a fixed brief, `review-brief.template.md`, with defined severities, a verdict and finding IDs that stay the same across rounds.
- Stop reviewing after three rounds unless the user asks for more. Running out of rounds never counts as approval.
- Limit later rounds to open findings and the code changed since the last one. Leave optional findings as follow-ups.
- Stop and ask the user when review fixes grow the diff by more than 50 lines or a quarter, whichever is larger, or reach files outside the brief's scope.
- Start the skill description with its triggers, so an agent that shortens its skill list still sees them.

## rigor v1.1.1 — 2026-12-22

- When the claim is that something was fixed, `prove` also runs the check on the version before the fix. It must fail there and pass after, or the claim stays unverified
- `prove` deletes the tests, scripts and worktrees it made, keeps a new test only if it meets the project's rules for tests, and reports which it kept
- All four skill descriptions start with their triggers, so an agent that shortens its skill list still sees them

## sitrep v1.0.0 — 2026-12-21

- **New plugin:** a skill that gets you back into paused work by checking the thread against what is true now and recommending one next step

## rex-workers v0.7.0 — 2026-12-18

- Support `timeout=0` explicitly in `op=wait` (with safe validation rejecting `false`, `NaN`, `inf`, and negatives) and require active wait recovery after timeouts in `SKILL.md`.
- Keep `op=list` and `op=resume` compact by omitting task briefs larger than 240 bytes by default in favor of UTF-8-safe `brief_summary`, `brief_bytes`, and `brief_file` (pass `brief=true` to include full briefs).
- Add `headless-stream.py` to turn headless agent JSON streams into concise pane progress lines and OSC 7501 `working` / `done` / `error` status updates, and fold output-file / git-worktree activity into the watchdog's stall checks.
- Reject non-boolean `worktree=` values before launching RPCs and catch regular-file paths mistakenly passed to `brief=` instead of `brief_file=`.
- Include actionable recovery command hints in detached watchdog terminal alerts without altering desktop notifications or OSC records.

## rex-workers v0.6.1 — 2026-12-16

- Hash worker results with Python so the skill no longer needs `openssl`.

## rex-workers v0.6.0 — 2026-12-16

- Keep tasks and follow-up separate from worker receipts. Recover open tasks across sessions, transfer ownership explicitly and inspect interrupted actions before retrying.
- Track output revisions by SHA-256. Record intent before launching, replying or closing.
- Rotate settled history automatically in a bounded local catalog. Use `op=runs` to see usage. This version requires Python 3.9+ with SQLite and `openssl`. Finish older runs with v0.5.

## rex-workers v0.5.0 — 2026-12-16

- Keep successes and failures pending until the coordinator inspects them and calls `op=ack`. Normal cleanup now protects uncollected results and unanswered prompts.
- Report pending workers across waits and recovery, and remind the coordinator about uncollected results after the supervision timeout.
- Recheck output files during waits so a late `out.md` can resolve a previously reported question.

## rigor v1.1.0 — 2026-12-15

- `/range` traces a task to its purpose and borrows methods from fields that face the same problem
- For each candidate, `/range` shows how the method fits, what it changes and where it breaks. It offers a prompt the user can run now and keeps the original framing when it fits best

## rigor v1.0.1 — 2026-12-14

- With no argument, `deepen` works on the most recent rewritten prompt (such as one from `narrow`) and leaves out what it deferred
- `deepen` names the higher target a professional would aim for, even if it sounds unreasonable, and keeps the prompt's method when it already covers the routine steps
- The outside check gives quick feedback and can catch the work's likely mistake. `deepen` favors a tool or test the agent can run itself
- For a hunch, the experiment is the check. A result that says whether to pursue the idea or drop it is enough
- The user can start the rewrite now. When a source is missing or a number is unknown, `deepen` states a working assumption
- `deepen` compares the finished rewrite with the original, restoring dropped goals, constraints and exclusions and removing added deliverables
- The four answers are as brief as the specifics allow, with no fixed sentence count

## rex-workers v0.4.0 — 2026-12-14

- Keep coordination in the current conversation and follow the caller’s workflow and review policy
- Follow live Rex placement after manual moves and check the observed status before sending native paste and key events
- Restore missing monitoring with `op=resume` and surface watchdog issues through Rex Activity
- Protect active nested workers and report cleanup failures

## rex-workers v0.3.1 — 2026-12-14

- The watchdog runs in a detached Rex terminal, keeping the tab bar clear while alerts and log capture continue to work

## rex-workers v0.3.0 — 2026-12-14

- A background Lua watchdog now monitors new workers, even when the orchestrator stops waiting. It alerts on prompts, failures, missing waits and possible stalls, then exits after cleanup
- Configure notifications and warning thresholds per worker, disable monitoring with `watchdog.enabled: false` or restart a missing watcher with `op=watchdog`

## rex-workers v0.2.0 — 2026-12-14

- The orchestrator supervises each batch by default, surfaces prompts and checks for earlier results when resuming interrupted runs
- Choose `execution: detached` to take over monitoring after launch, and optionally set Codex sandbox and approval flags for workers and reviewers
- A partial `wait all=true` timeout sets `timed_out: true` and exits 5 unless failure or attention takes priority

## rex-workers v0.1.3 — 2026-12-12

- Before starting workers, the agent consults the installed Rex guide and checks server access from its own shell
- In shared agent processes, the agent verifies the target session and pane and uses their full IDs throughout the run

## rex-workers v0.1.2 — 2026-12-11

- Removed the `rows` placement; workers run in floating panes (the default) or background tabs, and `start` refuses any other placement
- `start` refuses to run without a brief, and a failed `start` closes what it opened and removes the worktree and branch it created
- `reply` with keys alone keeps `out.md`; only typed text starts a new turn
- `reply` sends text with several lines as one paste, so the agent gets one message
- `wait all=true` no longer waits out its timeout on a worker an earlier `wait` already reported
- `wait` no longer undoes a `close` or `reply` made while it ran
- An agent that goes idle, works again and goes idle once more no longer counts as idle too early
- A worker with no terminal on record reports as failed instead of stopping the script
- `wait` no longer reports a worker's last state again right after a `reply`, returns an error instead of hanging when it fails, and counts `done` without `out.md` after the agent exits as `failed`

## rex-workers v0.1.1 — 2026-12-11

- The review round uses a fresh worker, preferring a different agent when one is installed, so a setup with one agent can still review

## rex-workers v0.1.0 — 2026-12-11

- **New plugin:** runs coding agents such as Claude Code, Codex and Copilot as interactive workers in Rex terminals
- `rex-worker.lua` starts, waits on, replies to, shows, hides and closes workers with `rex do`, and prints JSON
- Workers start from a command line the orchestrator writes, with the brief and result paths in `REX_WORKER_BRIEF` and `REX_WORKER_OUT`; the script holds no per-agent flags
- `placement` runs workers in minimized floating panes over the orchestrator's window (`floating`, the default), in background tabs (`windows`) or hidden with status rows (`rows`); a floating pane or tab shows the agent's own status, `show` restores the pane or switches to the tab, `hide` minimizes the pane, and nested workers inherit the placement
- `window_close: manual` makes `close` stop tracking a windows or floating worker and leave its tab or pane open for the user; `auto`, the default, closes it
- In rows placement, each worker appears as a status row under the orchestrator's pane in Rex's tab popover, mirrored from the status the agent reports with OSC 7501 and kept current by a watcher that follows Rex events
- `wait` follows the same events and returns when a worker finishes, asks a question, shows a prompt or fails, with the end of its screen
- `reply` types an answer, or keys for a picker, into the worker's terminal, and the worker continues in the same session
- The script never answers trust or permission prompts; the orchestrator asks the user
- In rows placement, `show` puts a worker's terminal in a split below the orchestrator's pane, and `hide` takes it out again
- Saying "rex workers init" asks about placement, closing, worktrees, trust, the timeout and context, and writes the project or user file from `config.template.yaml`
- Optional git worktree per worker for parallel writers
- Any worker can start its own workers one level down, which inherit its placement, and roll up to its parent; closing a worker closes what it left open
- The agent reads saved preferences from `~/.config/rex-workers/config.yaml` and the project's `.rex-workers.yaml`: the agent, model and effort for workers and reviewers, worktree use, session-only trust for new worktrees, the `wait` timeout and free-text context. It offers to save an answer the user gives, or the agent, model or effort the user names, and saves only with their yes
- The agent builds each worker's command line from the saved agent, model and effort, maps them to that agent's flags, and picks any missing field to fit the job
- The skill covers worker names, briefs, command lines for several agents, prompts and a review round by a different agent

## Marketplace — 2026-11-09

- Every skill also installs into Codex, Cursor and other agents with `npx skills add dylan/skills`; each marketplace entry lists its skills so the `skills` CLI groups them by plugin
- The README covers both ways to install and says which parts stay Claude Code only
- Removed the `map`, `gpu-expert` and `interface-design-expert` plugins

## c64 v1.2.2 — 2026-11-09

- `c64-hardware` quotes its description, so `npx skills` no longer skips it with a YAML parse error

## nato-name v1.0.1 — 2026-11-09

- Finds `names.txt` next to the skill instead of through `${CLAUDE_PLUGIN_ROOT}`, which only exists inside a Claude Code plugin

## c64 v1.2.1 — 2026-11-09

- `c64-hardware` locates its references next to the skill, so it works when installed with `npx skills`
- `sid.md`: paddle conversion time; the 6581 datasheet's 512-cycle pot update, and a 1,024-cycle wait before trusting a reading after changing the `$DC00` pot selection

## rigor v1.0.0 — 2026-11-09

- **New plugin:** holds tasks and results to a professional's standard
- `/deepen` rewrites a prompt around four answers: what a top professional would do that the prompt leaves out, the raw material they would start from, their methods and tools, and a check outside the model and the user
- `/narrow` cuts a prompt to its real question and the smallest result that settles it, and lists every deferred part
- `/prove` splits a result into testable claims, writes each pass condition before running its check, and reports passed, failed or unverified with evidence

## c64 v1.2.0 — 2026-09-30

- The `c64` agent weighs formats and memory maps by their bytes: per-record overhead, fixed-size entries and duplicate representations, every VIC-II bank and the RAM under the ROMs and I/O, and a measured cost before a design rests on it

## c64 v1.1.0 — 2026-09-23

- `llvm-mos.md`: on zig-mos 0.17, a callee holding inline assembly moves its callers onto the soft stack; a measured case where that cost more than the faster loops saved
- `llvm-mos.md`: four inline-assembly traps found while prototyping a backdrop decoder: out-of-range branches that link silently to a wrapped address, a pinned input dropped when also clobbered, tables named by an assembly symbol, and self-modified operands
- `llvm-mos.md`: corrected the zig-mos clobber syntax to a struct of flags
- The `c64` agent prototypes a hand-written routine in a scratch copy and compares the whole frame and its callers' sizes before a plan commits to it

## c64 v1.0.0 — 2026-09-23

- **New plugin:** Commodore 64 demoscene optimizer and hardware reference
- `c64` agent plans and reviews 6502/6510 code on any toolchain: cycle budgets, raster timing, memory layout, real-hardware resilience; read-only, with concrete rewrites
- `c64-hardware` skill: opcode tables, VIC-II, CIA, SID and memory-map references, interrupt procedures, code patterns, measured algorithms and modern tooling, loaded on demand
- `llvm-mos.md`: imaginary registers, zero page, static stack and reentrancy, calling convention, interrupt attributes, C64 start-up and restart, linker scripts, constructs that compile badly, and the pitfalls of rebuilding the SDK for zig-mos
- Practical lessons from a C64 game project: a pure core with the hardware at the edges, a VICE test harness, RESTORE through a ROM `rti`, once-per-frame waits, keyboard scanning
- The agent preloads the skill and takes every number from it rather than from memory

## nato-name v1.0.0 — 2026-09-06

- **New plugin:** placeholder project namer
- `/nato-name` picks an unused NATO reporting name for a new project, alphabetical so A-names go first
- Checks the current directory and skips any name already used as a whole word in an entry
- Name list covers Wikipedia's NATO reporting names for aircraft, missiles, and Soviet/Russian submarine and ship classes

## interface-design-expert v1.1.0 — 2026-06-07

- Named a third principle posture — **opportunities** (tools applied when they help) alongside floors (always hold) and dials (tune to intent); an opportunity's absence is never a defect
- Motion: added continuity / shared-element transitions (e.g. a card expanding to fill the screen) as an explicit usability *opportunity* — reach for it when it helps, with a reduced-motion fallback
- Reframed every lens's review checklist so optional techniques are judged "would this help here?" rather than as presence/absence checkboxes

## interface-design-expert v1.0.0 — 2026-06-07

- **New plugin:** general-purpose interface design & review expert
- Nine design dimensions as self-contained, independently-loadable lens files, plus a cognitive & perceptual foundations file; the orchestrator SKILL.md stays lean and loads lenses on demand
- Works on any interface — web, native desktop (macOS/Windows/Linux), mobile, games, terminal/TUI, voice, spatial — with per-surface value guidance
- Two modes: multi-dimensional **review** (of a screenshot, concept, or live code) and intent-first **design** (spec + rationale)
- **Floors-vs-dials** tradeoff model: weight dimensions by the design's intent, hold accessibility/safety/performance floors, tune the rest
- Built to **hand off to review agents** — one lens per agent in parallel — with a paste-ready briefing template
- **Value-resolution rule:** never invent a number; resolve by user override → platform default → most-inclusive fallback
- Aesthetics & visual composition lens with evidence-vs-craft tagging and an anti-masking discipline

## swift-api-design v1.1.0 — 2026-03-19

- Added full Guidelines Reference with good/bad code examples from the official source
- Added worked example showing three findings end-to-end in the finding format
- Added two-mode behavior: proactive when writing new code, checklist-based when reviewing
- Added guidance for weighing guideline feedback against the user's primary request
- Added accepted exception recognition (sin(x), Array over List, fluency after first two args)
- Added framework API awareness — don't flag UIKit/SwiftUI/Combine patterns the user can't change
- Added enum case conventions to the checklist (was in scope but missing)
- Trimmed checklist parenthetical examples now covered by the reference section

## swift-api-design v1.0.0 — 2026-03-19

- **New plugin:** Swift API Design Guidelines enforcer
- Always-on during any Swift work — writing, reviewing, or designing at any scope level
- Full checklist covering naming, argument labels, fluency, conventions, documentation, and overloads
- Every finding cites the specific guideline broken with a concrete suggested rewrite
- Guidelines-scoped only: naming and API surface, not language features or architecture opinions

## gpu-expert v1.0.0 — 2026-03-15

- **New plugin:** GPU & Metal expert consultant
- Researches GPU/Metal topics via Apple docs (sosumi MCP) and NotebookLM knowledge base
- Reviews `.metal` shaders and Metal API usage in Swift/ObjC
- Confidence/citation system: T1 (Apple official), T2 (well-supported external), T3 (external opinion), Novel (own reasoning)
- Hybrid NotebookLM strategy: discovers existing notebooks, creates focused ones for deep dives
- Agent team patterns for parallel research and review
- Graceful degradation when sosumi or NotebookLM unavailable

## 1.1.1

- Added CLAUDE.md scaffold guidance: auto-memory usage, keeping architecture doc lean, update frequency
- Added authoring guidelines section to architecture doc catalog (lean doc, use `file:line` refs)

## 1.1.0

- Removed all hooks (PreToolUse Grep gate, UserPromptSubmit, SubagentStart, SessionStart, Stop)
- Removed all enforcement shell scripts (check-architecture-doc.sh, check-arch-doc-updated.sh, record-session-baseline.sh, lib/has-source-changes.sh)
- Plugin is now generation-only — no runtime enforcement overhead
- Architecture doc guidance now lives in auto-memory instead of hooks

## 1.0.10

- Fixed Stop hook firing 3x per turn — added `stop_hook_active` guard and proper `$ARGUMENTS` input
- Fixed PreToolUse Grep hook parse error caused by stray `}` in prompt string
- Both agent hooks now use correct `{"ok": true/false}` response format per docs

## 1.0.9

- Removed `docs/codebase-architecture.md` from version control (generated file, now gitignored)
- Added `statusMessage` to Stop agent hook for visible progress feedback

## 1.0.8

- Added PreToolUse agent hook for Grep — checks architecture doc before grepping to avoid redundant searches
- Replaced Stop shell hook (`check-arch-doc-updated.sh`) with agent-based hook for contextual architecture doc verification

## 1.0.7

- Removed `has_source_changes` gate from UserPromptSubmit — reminder now fires before changes, not only after
- Added `record-session-baseline.sh` to record HEAD on SessionStart(startup) for committed change tracking
- Stop hook now detects committed changes across the session (not just uncommitted) using baseline comparison
- Added `has_source_changes_since()` function to shared utility for baseline-aware change detection

## 1.0.6

- Added git change detection gate to UserPromptSubmit hook (no reminder in clean repos)
- Extracted shared `has-source-changes.sh` utility for consistent change detection
- Added SessionStart(startup) hook for one-time reminder at session start
- Refactored Stop hook to use shared change detection utility

## 1.0.5

- Widened SubagentStart matcher to include Explore and Plan agents
- Added SessionStart compact hook to re-inject arch doc context after compaction
- Added Stop hook to check if arch doc was updated when source files change
- New script: `check-arch-doc-updated.sh`

## 1.0.4

- Fixed UserPromptSubmit hook matcher (matchers are silently ignored for this event per docs)
- Moved action-verb regex filtering into the shell script itself
- Added SubagentStart hook so general-purpose subagents also get the architecture doc reminder
- Hook script now detects event type and outputs appropriate format (plain text vs JSON additionalContext)

## 1.0.3

- Trimmed map skill from 210 to 89 lines for lower token cost with same output quality
- Added `docs/codebase-architecture.md` for this repo

## 1.0.2

- Simplified CLAUDE.md scaffold to avoid duplicating hook reminders
- Added purpose note to architecture reference so Claude checks it before grepping
- Added `.gitattributes` for consistent LF line endings
- Added `CHANGELOG.md`
- Added `.claude` to `.gitignore`
- Improved markdown formatting in map skill

## 1.0.1

- Fixed map hook to use yes/no prompt instead of nagging on every submit
- Added per-project opt-out for architecture doc reminders

## 1.0.0

- Initial marketplace with plugin registry
- Added map plugin for generating codebase architecture docs
- Added `/map` skill with auto-detection of project tech stack
- Added prompt hook to remind Claude to consult architecture docs
