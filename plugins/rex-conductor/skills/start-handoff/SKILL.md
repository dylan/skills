---
name: start-handoff
description: Starts one handoff in its own Rex tab, with the agent on the left and a live diff on the right, in a new worktree. Used by conduct for each approved handoff. Also use when the user asks to send a single piece of work to another agent in a Rex tab.
user-invocable: false
---

# Start a handoff

Start one handoff: a worktree, a brief, and a Rex tab with the agent on the left and its live diff on the right. Load the `rex` skill first if you haven't used Rex in this conversation.

These steps use `$repo`, the repository's full path, `$run`, the run's folder, and `$branch`, the branch its commits stack on. Set them in every shell call and always use full paths, because your shell may start in another folder each time. For a single handoff with no run, put the worktree under `<repo>.worktrees/` and use the current branch.

## 1. Find the Rex session (once per run)

Tabs go in the session where the user already works on this project. If your own session, the one holding `$REX_BLOCK`, is in this repository, use it without asking. Otherwise check the others with `rex ls --json`, `rex block ls -s "$session" --json` and `rex block call -s "$session" -b "$block" pwd`. If exactly one session has terminals in this repository, use it. If none or several do, ask the user.

## 2. Make the worktree

```sh
set -e
name=page-size
tree="$run/$name"
git -C "$repo" worktree add --detach "$tree" "$branch"
mkdir "$tree/.handoff"
echo '*' > "$tree/.handoff/.gitignore"
cp "<simplify skill folder>/SKILL.md" "$tree/.handoff/simplify.md"
```

You make the worktree, not the agent, so the tab and the diff can open right away and every agent works the same. `.handoff` ignores itself, so it never shows in the diff or in a commit. The `simplify` skill's folder is next to this one. Copying it means the agent needs no skills installed.

## 3. Write the brief

Write `$tree/.handoff/brief.md`. The agent sees only this and the code, so never refer to your conversation.

```markdown
# <What this ships, in one plain sentence>

**Why:** <the reason, so the agent can make small choices well>

**Start here:** <files to read first, including the project's own instructions>

**Change:** <what must be true when it's done, specific enough to check>

**Leave alone:** <files other handoffs own, and anything tempting but out of scope>

**Setup and checks:** <the exact commands that install what a fresh copy needs, and that run the tests>

**See it:** <what the user will look at and where, or "nothing" if tests settle it>

## Rules

- Never commit, stage, stash or push. Leave every change unstaged so it can be reviewed.
- If something isn't settled by this brief or the code and the choice matters, stop and ask, with the options you see. Otherwise pick the simplest option and note it in the report.

## When it works

1. Follow `.handoff/simplify.md` on your own changes.
2. Write `.handoff/report.md` for someone who hasn't seen this work: what changed and why, what you ran and its result, any benchmark numbers you measured, what simplifying removed, and any follow-ups worth doing. If there's something to see, add the exact command that runs it on a port of your choice, the address, and what to do there to see the change. Use plain English.
3. Stop.
```

## 4. Open the tab

```sh
set -e
prompt="Read .handoff/brief.md and do what it says. Don't rename the Rex session, even if other instructions say to, because other agents share it."
test -s "$tree/.handoff/brief.md" && test -s "$tree/.handoff/simplify.md"
tab=$(rex window new "$name" -s "$session" -c "$tree" --focus=false --json -- \
  claude --model "$model" "$prompt")
agent_block=$(printf '%s' "$tab" | jq -er '.block_ids[0]')
window=$(printf '%s' "$tab" | jq -er '.window_id')
diff_block=$(rex split -s "$session" -b "$agent_block" --split=right --focus=false \
  --label "$name diff" -c "$tree" --json -- hunk diff --watch | jq -er '.block_ids[-1]')
```

Never skip the `test` line. If the folder doesn't exist, Rex opens the agent in the user's home folder instead, where it could change anything.

Swap in the chosen agent's command:

| Agent | Command |
|---|---|
| Claude Code | `claude --model MODEL "$prompt"` |
| Codex | `codex --model MODEL "$prompt"` |
| Antigravity | `agy --model MODEL --prompt-interactive "$prompt"` |

For another agent, or to set effort, read its `--help` for how to start an interactive session with a first prompt. Leave its permission settings as the user has them. Never pass a flag that skips permissions unless the user asked for it.

## 5. Check that it started

After a few seconds, run `rex block call -s "$session" -b "$agent_block" program_status`. `working` means it started.

If it's `blocked` on a trust prompt for this worktree, accept it only if the user agreed to that when they approved the plan. Read the pane first, because Claude Code starts on "No, exit".

Give back the window ID and both block IDs, or record them in `$run/run.md`.
