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
make link vet
make status deepen prove
make validate vet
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

Splits work into reviewable commits and hands each one to an agent in its own [Rex](https://www.superlogical.com/rex) tab. It checks what it can itself, and asks you to look only at what needs your eyes, with it already running.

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

1. **Approve the plan.** It lists each handoff, what it ships, what it waits for, what you'll look at, and its agent and model.
2. **Look at what only you can judge,** such as how a page looks or reads. You get a link that's already running, what to try and what you should see. To ask for changes, write a reply, tell the lead agent, or press `c` in the diff to leave a comment.
3. **Say when to push.** Nothing is pushed until you do.

Between those, the lead agent answers routine questions, starts follow-ups and keeps an inbox of what needs you. When tests or the diff settle whether a handoff is right, the lead checks it and commits it without asking. The plan tells you which ones those are, and the final report lists them.

Agents never commit. Each one works in its own Git worktree and leaves its changes unstaged. Finished work stacks on one new branch, so your own checkout isn't touched.

The inbox is a pane beside the lead agent, so nothing you need to act on scrolls away. Questions and problems that hold up an agent come first, then work that's ready to review. Use the mouse or the keyboard to pick an answer or write your own, then send it. `v` opens the page you're asked to look at, and `o` jumps to the item's tab. The pane refuses a review whose page doesn't load, and wakes the lead if the page stops loading later. If the lead has finished its turn, your answer starts the next one. Items are saved with the run, so closing the pane loses nothing. You can still answer in the conversation instead.

The pane is a Rex custom block, which needs Rex 1.1.0 (in preview as of December 2026) and may change, because Rex hasn't documented custom blocks yet. The first time, `/conduct` asks before adding it to your Rex config: one line in `init.lua`, plus a `conductor` folder beside it. To remove it, delete both and run `rex config reload`. Without it, the inbox stays in the conversation.

`/conduct` uses four other skills: `plan-handoffs`, `start-handoff`, `simplify` and `commit-handoff`. You can also run `/simplify` on any diff yourself. Installed with `npx skills`, it replaces the `/simplify` that comes with Claude Code. The other three stay out of Claude Code's `/` menu.

| Skill | What it does |
|---|---|
| `plan-handoffs` | Splits work into commits that build on each other, and marks which can be done at the same time |
| `start-handoff` | Makes the worktree, writes the brief and opens the tab |
| `simplify` | Looks for ways to end up with less code. Every handoff gets this pass before you see it |
| `commit-handoff` | Commits a finished handoff with a plain English message, runs the tests, then closes the tab |
| `challenge-pr` | Reviews a pull request or branch by trying to prove it wrong |

Run `/challenge-pr` with a pull request or branch, with or without a run. It checks a copy, so your checkout isn't touched. It tests what the change could break, measures its performance claims and looks for improvements it missed. The report marks each finding as confirmed by running it or likely from reading the code. It never edits the pull request or comments on it.

## License

[MIT](LICENSE)
