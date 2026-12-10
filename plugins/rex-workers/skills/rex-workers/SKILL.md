---
name: rex-workers
description: "Runs Claude Code and Codex workers in hidden Rex terminals from inside a Rex terminal, each shown as a status row under the agent's pane. The agent writes a brief per job, starts each worker with rex-worker.lua, waits on their exits without polling, answers workers that stop with a question, has a different model review the work, and closes the workers when done. Use when the user asks to hand work to workers, fan out or parallelize jobs, get a second model's review, run Codex or Claude in the background, or orchestrate agents in Rex."
argument-hint: <the work to split across workers>
---

# Rex workers

The agent acts as the orchestrator. It splits the work into jobs, writes a brief for each, starts one worker per job in its own hidden Rex terminal, collects the results, has the work reviewed, and closes every worker it started. Workers run headless: each reads its brief, does the job, writes a final message to a file and exits. The orchestrator never types into a worker's terminal.

This skill needs a Rex terminal (`REX_BLOCK` is set) and the `rex` CLI. Each worker also needs its harness, `claude` or `codex`, on the PATH.

## The script

`rex-worker.lua` sits next to this file. In Claude Code its path is `${CLAUDE_SKILL_DIR}/rex-worker.lua`; in other agents, use the directory this `SKILL.md` was loaded from. Run it with `rex do`:

```sh
W="${CLAUDE_SKILL_DIR}/rex-worker.lua"
rex do "$W" op=start name=review-api harness=codex brief=briefs/review-api.md mode=read
rex do "$W" op=wait 2>/dev/null
rex do "$W" op=close
```

Every op prints one JSON object on stdout. `wait` also prints a `listening:` line on stderr, so parse stdout only. Pass arguments as `key=value`, or as JSON with `--args @args.json` when a value contains spaces or quotes.

| Op | Arguments | What it does |
| --- | --- | --- |
| `start` | `name harness brief` and optionally `cwd mode model effort images worktree branch base run session` | Starts the worker in a hidden terminal and adds its status row. |
| `wait` | optionally `names timeout` | Blocks until the named workers, or all uncollected ones, finish. |
| `resume` | `name` and `answer` or `answer_file` | Continues a finished or questioning worker's session with a new prompt. |
| `show` | `name` and optionally `anchor` | Shows the worker's terminal as a split below the orchestrator's pane, or below the `anchor` block. |
| `hide` | `name` | Hides the worker's terminal again. It keeps running. |
| `close` | optionally `names all force` | Closes finished workers' terminals and removes their status rows. |
| `list` | none | Shows every worker in the run with its live state, and whether its terminal is open and shown. |

`start` arguments:

- `name` is lowercase kebab case, at most 32 characters, and unique among open workers. See [Name workers](#name-workers).
- `harness` is `claude`, `codex` or `shell`. `shell` runs `sh <brief>`, for testing or non-agent jobs.
- `mode` is `read` (the default) or `write`. Read-mode workers cannot edit files. Write-mode workers can edit and run commands without permission prompts, and anything their harness won't approve on its own is denied, never waited on.
- `cwd` defaults to the current directory. `model` and `effort` pass through to the harness. `images` (Codex only) takes a comma-separated list of screenshots.
- `worktree=true` creates a git worktree beside the repository, `<repo>-<name>`, on branch `rex-workers/<name>` (or `branch=`), from `base=` or `HEAD`, and runs the worker there.
- `session=` puts the worker's terminal in another Rex session. Its status row still goes under the orchestrator's pane, and `show` then needs `anchor=` naming a block in that session. `run=` overrides the run directory.

The run directory defaults to `$TMPDIR/rex-workers/<session id>/`. Each worker gets `<run>/<name>/` with a copy of its brief, `out.md` (its final message), earlier turns as `out.N.md`, and `meta.json`. Read `out.md` for the result.

`wait` returns one entry per worker with `state` set to `done`, `failed`, `question` or `timeout`, plus `exit_code`, `out` and, for a question, the `question` text. Its exit status is 0 when every worker finished cleanly, 3 when any failed, 4 when one asked a question and none failed, and 5 on a timeout. The default timeout is 540 seconds, which fits under a 10-minute shell-tool limit; on `timeout`, run `wait` again. Workers reported once aren't reported again.

## Name workers

Name each worker for what it's doing, in two to four plain lowercase words joined by hyphens, such as `review-api`, `checkout-copy` or `fix-focus-rings`. Names are labels for people; nothing in the script depends on them. Number parallel variants of the same job (`banner-option-1`, `banner-option-2`), and never reuse a name in the same run while its terminal is open.

## Where workers show up

Each worker runs in a hidden terminal that belongs to no window, so starting one opens no tab and never takes focus. The user sees the worker as a status row nested under the orchestrator's pane in Rex's tab popover:

- **The row** is titled with the worker's name. It shows a spinner while the worker runs, then done, an error with the exit code, or Rex's blocked "question" symbol with the question's first line. Claude and Codex workers carry their own icons; shell workers take the pane's icon.
- **A finished row** marks the orchestrator's tab as done until the user looks at it.
- **The terminal** is labeled with the worker's name, so `rex capture -b review-api --trim` shows its screen. `op=show name=review-api` puts it in a split below the orchestrator's pane for the user to watch, and `op=hide` takes it out again. Show a worker only when the user asks to watch it, or to show them a failure.

The script adds and removes the rows; don't write status records for workers yourself.

## Choose the harness

- **Codex** for headless review and research, for jobs that take screenshots (`images=`), and as the reviewer of work Claude wrote.
- **Claude** for work that depends on Claude Code skills, agents or plugins in the project, such as framework-specific editors, and as the reviewer of work Codex wrote.
- **The other model reviews.** A review by the model that wrote the code catches less. Pick the reviewer's harness to differ from the author's.
- Pass `model=` and `effort=` when the user asks for a specific model or effort, or when the job is trivial enough for a cheap one.

## Write the brief

A worker knows only its brief and the files it reads. Write each brief to a file, then pass its path. Every brief covers:

1. **Goal.** One or two sentences on what to produce and why.
2. **Where.** The repository or worktree, the branch, and the files to read first, such as `AGENTS.md` and a spec.
3. **Scope.** The files or areas it owns, and what it must not touch. When workers run in parallel on one checkout, name the boundary explicitly.
4. **Constraints.** Project rules that apply: no commits, no pushes, test commands, style rules.
5. **Output.** Exactly what the final message must contain, such as a list of findings with file and line, or a summary of changed files and test results. The final message is all the orchestrator reads.
6. **Questions.** Include this paragraph verbatim:

   > If you reach a decision you can't make from this brief and the code, stop. Make your final message start with `QUESTION:` followed by one specific question and the options you see. Don't guess, and don't do the rest of the work first.

Keep briefs self-contained. Don't write "as discussed" or refer to this conversation.

## Run the work

1. **Split the work.** Run independent jobs in parallel. Run dependent jobs in order, one fresh worker per step, such as one per task group of a spec; the files carry context between them.
2. **Isolate parallel writers.** Give each parallel `write` worker `worktree=true`, unless the briefs give them disjoint files. Read-only workers can share a checkout.
3. **Start** every worker, then tell the user in one line which workers started and what each is doing.
4. **Wait** with `op=wait`. Don't sleep, and don't capture the screen in a loop.
5. **Handle each result:**
   - `done`: read `out.md`.
   - `question`: answer it from the brief, the code or the conversation if you can. If the decision belongs to the user, ask them. Then run `op=resume name=<n> answer="..."` and wait again. The worker keeps its full context.
   - `failed`: read `out.md`, and the end of the worker's screen with `rex capture -b <name> --trim`. Its terminal stays open and its row shows the error until you close it. Fix the brief and start a new worker, or report the failure.
   - `timeout`: run `wait` again. If a worker looks stuck, check its screen before closing it with `force=true`.
6. **Review** the work. See [Review round](#review-round).
7. **Close** with `op=close`. Finished workers close and their rows disappear. Failed workers stay open until the user has seen them or you pass `all=true`. Every worker the orchestrator started must be closed before it reports success.
8. **Report** to the user: what each worker produced, the review findings and what was done about them, and anything left open, such as failed workers, worktrees or branches.

## Review round

After any `write` job, start a read-only reviewer with the other harness:

- Point it at the diff (`git diff <base>...<branch>` in the worktree, or the changed files) and the spec or brief the author worked from.
- Ask for findings only: each with file, line, what's wrong, and a concrete fix, ranked by severity. Ask it to say plainly when it finds nothing.
- For a large change, split the review by concern into parallel reviewers, such as API, call sites and visuals, as long as each has a clear area.

Then merge the findings yourself: drop duplicates and anything the code disproves, and verify each remaining one before acting. Send the real findings to a new worker that fixes them, or resume the author with them when its context helps. Review once more after a fix only if the fix was substantial.

## Workers that run their own workers

Any worker can start workers of its own, one level down. Use this when one part of the job is big enough to crowd your context, such as one spec's implement, review and fix loop while you coordinate several specs. For anything smaller, start the workers yourself; every extra level loses detail in the handoff.

To hand off a part this way, write its brief as an orchestrator's brief, and tell the worker to load this skill and run the script as `rex do "$REX_WORKERS_SCRIPT" …`. The script gives every worker its session, its own run directory and that path, so the worker's calls need no `session=` or `run=`. It also passes down your pane, so the worker's own workers appear as rows under its row, as `<worker>/<name>`, on your pane.

- **Depth is capped.** Your workers can start workers; theirs can't, and the script refuses if they try.
- **Questions travel up.** A worker that can't answer its own worker's question stops with its own `QUESTION:`. You answer it or ask the user, then resume it, and it resumes the worker below.
- **Cleanup cascades.** Closing a worker also closes anything it started and left open, and removes their rows.
- **The final message is a rollup.** Ask for exactly these sections, so you can act on it without opening its workers' output:
  1. **Result:** what was done, in two or three sentences.
  2. **Changes:** files changed, and any worktrees and branches, with paths.
  3. **Decisions:** choices it made that the brief didn't settle, each with a reason.
  4. **Review:** findings from its review round, and what was fixed or left.
  5. **Open:** anything unfinished, failing or waiting on someone.

## Several workers on one brief

Start several workers on the same brief only on purpose: to compare models, or to get different design options. Give each a numbered name, compare their outputs side by side for the user, and say which you'd pick and why. Never start duplicates to retry a worker; resume or restart it instead.

## Worktrees

The script creates worktrees and never removes them, because they hold the work. After the work is merged into the target branch or discarded, remove each one with `git worktree remove <path>` and delete its branch. If the user wants to review first, leave them and list the paths in the report.

## Gotchas

- **Workers report status on the orchestrator's pane, not their own.** Programs post status rows by writing OSC 7501 sequences to their terminal, the way Rex's Program Status Protocol describes. A worker runs in a different terminal, so the script looks up the tty of the pane's foreground process at `start` and writes each worker's sequences there, with an `id` per worker. It never touches the pane's own record, which has no `id`.
- **Rows belong to the orchestrator's process.** Rex drops running and question rows when the pane's foreground program exits, so they vanish if the orchestrating agent quits while workers run. Done and error rows stay until cleared. `wait` and `list` read the workers' state from their terminals and files, not from the rows.
- **Claude workers can rename the Rex session.** Claude Code running with `REX_*` variables set renames the whole session after its own title. The script strips `REX_BLOCK`, `REX_SERVER` and `REX_BIN_DIR` from Claude and Codex workers. Don't add them back with your own wrapper.
- **Closing a running worker's terminal by other means**, such as `rex block close`, counts as `failed`, with a note saying the terminal closed before the worker exited. Its row shows an error until `close` removes it.
- **Codex resume** keeps the original sandbox mode and working directory.
- Warnings that a harness prints on stderr, such as an organization marketplace notice, show in the worker's terminal but not in `out.md`. They're harmless.
