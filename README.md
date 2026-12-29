# dylan/skills

Plugins and agent skills by Dylan. Each plugin installs into Claude Code from this marketplace, and its skills also install into Codex, Cursor and the other coding agents that the [`skills` CLI](https://github.com/vercel-labs/skills) supports.

## Install

In Claude Code, add the marketplace once, then install plugins by name:

```sh
/plugin marketplace add dylan/skills
/plugin install rigor@dylan
```

In any agent, install skills with `npx skills`. Name a skill with `--skill`, or leave it out to pick from a list:

```sh
npx skills add dylan/skills --skill deepen
```

The `skills` CLI installs skills only. A plugin's agents stay in the Claude Code version, and each section below says when a plugin depends on one.

## Develop skills locally

From this checkout, run `make link` with Python 3.9+ and Make. It links each marketplace skill in `~/.agents/skills` to its source here. It also links Claude Code’s entry in `~/.claude/skills` to the agents entry. If you set `CLAUDE_CONFIG_DIR`, it uses `$CLAUDE_CONFIG_DIR/skills` for Claude Code. Restart a session if it cached the old instructions.

Pass one or more skill names after any command. Omit names to operate on all skills. Unknown names stop the whole batch before any links change.

```sh
make link rex-workers
make status deepen prove
make validate rex-workers
make unlink deepen prove
```

Use skill names from `make status`, such as `deepen` and `prove` for the `rigor` plugin. Targeted validation checks only the named skills. Run `make validate` without names for the full test suite and marketplace checks.

- `make status` shows the state of each skill in both folders.
- `make link` saves existing copies and any Claude links it replaces separately under `~/.agents/local-skill-backups` before linking. Run it again after adding a skill to the manifest.
- `make unlink` removes the links it created and restores saved entries. It preserves existing Claude links that already pointed to the skill and leaves edits in this checkout intact.
- `make validate` runs the link tests and checks the marketplace and skill directories with the Claude Code CLI.

Run `make unlink` before moving this checkout, switching to a branch that removes skills, or reinstalling with `npx skills`. The development commands leave the CLI lockfile and agent-specific configuration alone. If another tool replaces a managed link, check `make status` and preserve any edits before restoring the link.

## swift-api-design

Enforces the [Swift API Design Guidelines](https://www.swift.org/documentation/api-design-guidelines/) whenever you write, review or design Swift code.

```sh
/plugin install swift-api-design@dylan    # Claude Code
npx skills add dylan/skills --skill swift-api-design    # any agent
```

The skill applies the guidelines at every scope, from public APIs down to internal helpers, local functions, closures and tuple members. For each violation, it names the guideline broken and gives a concrete rewrite, without hedging. It checks:

- Naming: clarity at the call site, names that state a role instead of a type, fluent call sites, and Boolean names that read as assertions.
- Argument labels: prepositional and grammatical phrases, and the dropped first label on value-preserving conversions.
- Conventions: casing, factory methods, mutating and nonmutating pairs, and protocol names.
- Documentation: whether doc comments exist and say enough.
- Overloads: ambiguous overload sets involving `Any` or unconstrained generics.

The skill stays within the guidelines, so it doesn't judge protocol-oriented design, generics architecture, performance or memory management.

## nato-name

Picks an unused NATO reporting name as a placeholder project name, so you can start building before you've named the thing.

```sh
/plugin install nato-name@dylan    # Claude Code
npx skills add dylan/skills --skill nato-name    # any agent
```

The `/nato-name` skill lists every NATO reporting name (Flanker, Akula, Atoll, Kitchen and so on) that the current directory doesn't already use, and offers the first one. Because the list is alphabetical, it offers A-names first and moves to the next letter as you use them up. Ask for a letter to filter the list.

## sitrep

Gets you back into paused work in a 15-second read, or tells you it's no longer needed.

```sh
/plugin install sitrep@dylan    # Claude Code
npx skills add dylan/skills --skill sitrep    # any agent
```

Run `/sitrep` or say "catch me up" in an old thread. The skill recovers the goal and loose ends, then checks them against the current state: the default branch, live reviews and builds, or whatever documents and deadlines the work depends on. It gives one of five verdicts (done, drop, waiting, rethink or continue) and a short report ending in one recommended action. It works for research and writing as well as code.

Catching up changes nothing. The skill closes, pushes or cleans up only what you agree to after reading the report.

## c64

A Commodore 64 demoscene optimizer and hardware reference for any C64 project and toolchain: hand-written assembly (ca65, ACME, KickAssembler, 64tass, DASM), C through cc65 or llvm-mos, or Zig through zig-mos.

```sh
/plugin install c64@dylan    # Claude Code
npx skills add dylan/skills --skill c64-hardware    # any agent
```

The `c64` agent, which comes only with the Claude Code plugin, plans and reviews 6502/6510 code the way a demo group reviews a routine before the party deadline. Before you write a hot routine, a raster or interrupt scheme, a memory map or an effect, it picks the approach that fits a cycle and byte budget. After a change, it reviews cycle counts, raster timing, memory layout and how the code holds up on real hardware, and returns findings with concrete rewrites. It reads each project's toolchain and memory map from the project's own briefing, and it never edits files.

The `c64-hardware` skill gives exact numbers instead of recalled ones. The agent preloads it, any session can use it, and `npx skills` installs it without the agent. It holds these references:

| Reference | Covers |
|-----------|--------|
| `6510.md` | All 256 opcodes with cycle counts, grouped by stability; NMOS quirks |
| `vic-ii.md` | Registers, banks, display modes, raster-line cycle timing, badlines, sprites, border tricks |
| `cia.md`, `sid.md` | Timers, interrupts, keyboard and joysticks; SID registers, pitch and chip differences |
| `memory-map.md` | Banking, vectors, KERNAL interrupt costs, zero-page use, decruncher footprints |
| `interrupts.md` | Raster interrupt setup, acknowledging, missed lines, NMI ownership, stable-raster methods |
| `patterns.md` | Raster chains written as one routine, protothreads, long work inside interrupts |
| `algorithms.md` | Measured crunchers, loaders, multiply, random numbers, multiplexer sorts, and open opportunities |
| `llvm-mos.md` | llvm-mos and zig-mos: zero page, static stack, calling convention, interrupts, start-up, what compiles badly |
| `modern-practice.md` | Host-side cycle tests, headless VICE, a VICE test harness, Ultimate 64 REST API, build-time assertions |

## rigor

Holds tasks and their results to a professional's standard. Use `/narrow` to set the question, `/range` to find a better approach and `/deepen` to ask for the steps a professional would take. Once the work runs, use `/prove` to check the result.

```sh
/plugin install rigor@dylan    # Claude Code
npx skills add dylan/skills --skill narrow    # any agent
npx skills add dylan/skills --skill range    # any agent
npx skills add dylan/skills --skill deepen    # any agent
npx skills add dylan/skills --skill prove    # any agent
```

`/narrow`, `/range` and `/deepen` start by reading what the task touches, so the result names real files and tools instead of guesses. Each opens with one line on what it thinks you want, gives you a short prompt to run and asks before running it. Ask a question instead of giving a task, and you get an answer instead of a prompt. Tell them to apply the result, and they run it without asking.

The `/narrow` skill cuts a sprawling request down to the question that matters and the smallest result that would settle it. It can cut anything you asked for except your constraints, and the prompt ends with a list of every cut, so you can put any of them back.

The `/range` skill asks what the task should make possible and who in another field faces the same decision. It picks one approach, says why it wins and where it breaks, and gives each alternative one line. You choose between its version and your original. Its moves draw on *The Art of Innovation* by Tom Kelley and Jonathan Littman, Edward de Bono's lateral thinking, and Felix Rieseberg's *How to be more ambitious: a tutorial for humans with models*.

The `/deepen` skill makes the work more rigorous without making it bigger. It asks what a professional whose standards apply would do that you didn't ask for, the raw material they would start from, the methods and tools they would use, and which check outside you and the agent would show the work is on track. When a request holds several separate deliverables, it deepens the one the rest depend on and suggests `/narrow`.

The `/prove` skill tests finished work. It splits a result into testable claims and picks a check for each that can fail: running the code, taking a measurement, a known-answer case or the primary source. It writes down each pass condition before running the check. When the claim is that something was fixed, the check must also fail on the version before the fix. Each claim comes back passed, failed or unverified, and a check that didn't run never counts as a pass. It cleans up after itself and leaves fixes and new tests to you.

## vet

Gets a second opinion from another vendor's model, and tests what it says before you act on it.

```sh
/plugin install vet@dylan    # Claude Code
npx skills add dylan/skills --skill vet    # any agent
```

Run `/vet` to review your current changes, or name a plan, document or question. The skill sends a brief to one model from a different vendor, without your agent's opinion in it. Your agent then tests every finding and marks it confirmed, rejected or open, with the evidence. Ask for several models and it uses up to three, each from a different vendor. None sees another's answer, and two of them agreeing doesn't count as evidence. A reviewer that fails or times out is reported as no answer, never as approval.

One reviewer is the default because more add little. On six real bugs from an open-source project, one reviewer found four, three runs of the same model found the same four, and three vendors found five. Six bugs is a small sample, so ask for more reviewers when a mistake would be costly.

The reviewers can't edit files, and nothing changes unless you ask for fixes. Say `/vet fix` and the agent fixes the confirmed findings, then asks for a check of only those fixes. It stops after three rounds, or earlier if the fixes start to outgrow the change.

The skill works from any agent, and any agent can be a reviewer if it can run a single prompt with file writes blocked. It uses what you already have installed and signed in. Tested commands for Antigravity, Claude Code, Codex and Copilot come with it, and it checks that any other agent really can't write files before using it. Your work goes to each vendor it uses, under your account with them, and your agent names the models before it starts. To rule out a vendor for a project, say so in the project's agent instructions.

## rex-conductor

Splits work into reviewable commits and hands each one to an agent in its own [Rex](https://www.superlogical.com/rex) tab. You approve each result before it's committed.

```sh
/plugin install rex-conductor@dylan    # Claude Code
npx skills add dylan/skills --skill conduct    # any agent
npx skills add dylan/skills --skill plan-handoffs    # any agent
npx skills add dylan/skills --skill start-handoff    # any agent
npx skills add dylan/skills --skill simplify    # any agent
npx skills add dylan/skills --skill commit-handoff    # any agent
npx skills add dylan/skills --skill challenge-pr    # any agent
```

It needs a Rex terminal, `jq`, [`hunk`](https://github.com/modem-dev/hunk) for the diffs and at least one coding agent, such as Claude Code, Codex or Antigravity. Run `/conduct` with the work you want done. You step in at three points:

1. **Approve the plan.** It lists each handoff, what it ships, what it waits for, and its agent and model.
2. **Approve each handoff.** Its tab has the agent on the left and its diff on the right, updating as it works. To ask for changes, tell the lead agent or press `c` in the diff to leave a comment.
3. **Say when to push.** Nothing is pushed until you do.

Between those, the lead agent answers routine questions, starts follow-ups and keeps an inbox of what needs you. Agents never commit. Each one works in its own Git worktree and leaves its changes unstaged. Approved work stacks on one new branch, so your own checkout isn't touched.

The inbox is a pane beside the lead agent, so nothing you need to act on scrolls away. Questions and problems that hold up an agent come first, then work that's ready to review. Use the mouse or the keyboard to pick an answer or write your own, then send it. `o` jumps to the item's tab. Items are saved with the run, so closing the pane loses nothing. You can still answer in the conversation instead.

The pane is a Rex custom block, which needs Rex 1.1.0 (in preview as of December 2026) and may change, because Rex hasn't documented custom blocks yet. The first time, `/conduct` asks before adding it to your Rex config: one line in `init.lua`, plus a `conductor` folder beside it. To remove it, delete both and run `rex config reload`. Without it, the inbox stays in the conversation.

`/conduct` uses four other skills: `plan-handoffs`, `start-handoff`, `simplify` and `commit-handoff`. You can also run `/simplify` on any diff yourself. Installed with `npx skills`, it replaces the `/simplify` that comes with Claude Code. The other three stay out of Claude Code's `/` menu.

| Skill | What it does |
|---|---|
| `plan-handoffs` | Splits work into commits that build on each other, and marks which can be done at the same time |
| `start-handoff` | Makes the worktree, writes the brief and opens the tab |
| `simplify` | Looks for ways to end up with less code. Every handoff gets this pass before you see it |
| `commit-handoff` | Commits an approved handoff with a plain English message, runs the tests, then closes the tab |
| `challenge-pr` | Reviews a pull request or branch by trying to prove it wrong |

Run `/challenge-pr` with a pull request or branch, with or without a run. It checks a copy, so your checkout isn't touched. It tests what the change could break, measures its performance claims and looks for improvements it missed. The report marks each finding as confirmed by running it or likely from reading the code. It never edits the pull request or comments on it.

## rex-workers

> [!WARNING]
> **Unmaintained.** v0.8.0 is the last planned version, with no more features or fixes to come. It still installs, but an update to Rex or to a worker's agent could break it.

Run coding agents such as Claude Code, Codex and Copilot in [Rex](https://www.superlogical.com/rex). Your current conversation coordinates the work. Workers start in minimized floating panes or background tabs. You can answer them directly or let the coordinator handle questions, collect results and arrange independent review when requested.

```sh
/plugin install rex-workers@dylan    # Claude Code
npx skills add dylan/skills --skill rex-workers    # any agent
```

The skill needs a reachable Rex server, the `rex` CLI, Python 3.9+ with standard-library SQLite and each worker's agent on the PATH. It was tested with Rex 1.0.1 on macOS, with Claude Code, Codex and Copilot as workers.

When you ask to run workers, the agent loads the installed `rex` skill (or reads `rex skill show`) and checks server access from the shell it will use. A shared process can inherit another pane's ID. If the intended session or pane is unclear, the agent asks you to choose before starting workers. A sandbox that blocks the Rex socket stops the run before any workers or worktrees are created. This works the same way for plugin and standalone installs and adds no startup hooks.

The `rex-workers` skill drives `rex-worker.lua`, a script it runs with `rex do`. Each worker is an ordinary interactive agent session, started in its own terminal from a command line the orchestrator builds from the agent, model and effort you saved, or that it picks to fit the job. The agents report their own state through Rex's Program Status Protocol (OSC 7501): working, done, waiting on a question or a permission, or failed. The script follows Rex events and rechecks terminal status and output files every two seconds during a wait.

The orchestrator supervises workers by default. It announces the launch, waits for the first worker that needs attention or finishes, and checks the results and handles cleanup. Ask the same agent or a new conversation to resume a run. It checks live terminals and results and restores missing monitoring without relaunching the workers. With `execution: detached`, you take over monitoring after launch. The watchdog keeps listening even if the orchestrator returns.

A task can outlive its worker. The coordinator can accept a result or record follow-up in the same acknowledgement. Open tasks survive terminal closure and session loss. A returning coordinator can find them with `op=runs` and `op=resume`. See [recovery and ownership](plugins/rex-workers/skills/rex-workers/SKILL.md#resume-a-run).

The local SQLite catalog has a 32 MiB ceiling. [Completed history rotates automatically](plugins/rex-workers/skills/rex-workers/SKILL.md#local-state-and-retention) after at most 24 batches or 64 MiB. Unfinished work is protected. Capacity pressure pauses new launches. Copy deliverables out of worker directories before accepting them. Finish older v0.5 runs using the previous version.

The first monitored worker starts one **Rex watchdog** per run in a detached terminal. It runs in the background without adding a visible tab or pane. It alerts on permissions, sign-in requests and failures, unanswered questions (30 seconds), idle workers without output (60 seconds), missing supervision or uncollected results (60 seconds) and unchanged status and screen output (10 minutes). Detached runs skip the missing supervision and collection reminders. An alert is a reason to check the pane. The watchdog never answers prompts or restarts the orchestrator.

Alerts are logged in the detached terminal and use macOS notifications on the Rex host when available, with a terminal bell as fallback. The watchdog also publishes outstanding issues in its own Rex Activity record. Set `watchdog.notifications: false` to silence notifications and bells or `watchdog.enabled: false` to opt out. Close the monitored workers to end the watcher. Ask the agent to read the log with `rex capture` using the `watchdog_block` ID from `op=list`, or to restart a missing watcher with `op=watchdog`.

For Codex workers and reviewers, `codex.sandbox` sets `--sandbox` and `codex.approval` sets `--ask-for-approval`. Omit them to keep your CLI defaults. With `approval: never`, a sandbox denial fails without asking for permission. Detached execution leaves permissions unchanged.

By default each worker runs in a floating pane over the orchestrator's window, minimized to a chip, and Rex's tab popover lists it with the agent's own status. With `placement: windows` it gets its own background tab instead.

When a worker asks something or shows a prompt, `wait` returns with the question and the end of its screen; the orchestrator answers it or asks you, then types the answer into the worker's terminal, and the worker carries on in the same session. You can move a worker or answer it directly. The skill follows the block in its current location and checks for a changed status before sending native paste and key events. It never answers a trust or permission prompt on its own. The agent can restore a worker's floating pane when you want to watch it, and minimize it again. With `window_close: manual`, closing a worker leaves its tab or floating pane open for you to read, keep talking to, and close yourself. Parallel workers that write code can each get their own git worktree. The skill also covers writing a brief a worker can follow and running a review with a fresh agent. A review stops after three rounds, or earlier if its fixes start to outgrow the change, and hands anything unresolved to you.

You can save your choices in YAML so the agent stops asking: your defaults in `~/.config/rex-workers/config.yaml`, and a project's choices in `.rex-workers.yaml` at its repository root, which a team can commit. The agent reads both before it plans, and the project file's keys win. Every key is optional. When the agent asks you one of these choices, it offers to save your answer, and saves only if you say yes. Say "rex workers init" and the agent asks whether to save to the project or your defaults, walks through supervision, optional Codex permissions, placement, closing, worktrees, trust, the timeout and any context, writes the file from `config.template.yaml` and shows it to you. Init doesn't ask about `work` or `review`: set them by hand, or tell the agent which agent, model or effort to use and it offers to save what you named. Every field in them is optional, and the agent picks a missing one per job, with a fresh reviewer that prefers a different agent. The script never reads these files.

```yaml
execution: supervised         # supervised | detached
watchdog:
  enabled: true
  notifications: true
  unattended_timeout: 60
  stall_timeout: 600
  question_timeout: 30
  idle_timeout: 60
codex:
  sandbox: workspace-write    # read-only | workspace-write | danger-full-access
  approval: on-request        # on-request | never
placement: floating           # floating | windows: a minimized floating pane or a background tab
window_close: auto            # auto | manual: manual leaves a worker's tab or pane open after close
work:                         # agent, model and effort for workers; each field optional
  agent: claude
  model: sonnet
  effort: medium
review:                       # agent, model and effort for the review round
  agent: codex
  effort: high
worktrees: parallel-writers   # always | parallel-writers | never
trust: ask                    # ask | session: session lets the agent answer a new worktree's trust prompt for this session only
timeout: 540                  # default wait timeout, in seconds (0 waits until settled)
context: |
  Use Codex to review anything in Rust.
```

Any worker can also start workers of its own, one level down, and hand back one rollup: results, changes, decisions, review findings and anything still open. The script caps the depth there, and closing a worker also closes whatever it started. Worker names are plain descriptions of the job; nothing depends on them.

## License

[MIT](LICENSE)
