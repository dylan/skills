Review one change and report what you find. Don't change the project, commit, push, post comments or start other agents.

- **Repository:** <absolute path of the checkout or worktree>
- **Diff:** `git diff <base commit>`, plus the untracked files that `git status --short` lists
- **Goal of the change:** <one or two sentences>
- **Written from:** <path of the spec or brief the author worked from>
- **Your area:** <the whole diff, or the one concern this reviewer covers and the ID prefix to use in place of R>
- **Out of scope:** <what to leave alone>
- **Checks already run:** <each command and its result, including failures that predate the change>

Read the code around the diff, including its callers. Look for behavior that misses the goal, callers the change breaks, and code the goal doesn't need. Report a style problem only when it hides a bug. Ask for a new test only when you can name the regression it would catch and why the existing checks would miss it.

Give each finding one severity:

- **must-fix:** the change misses its goal, or breaks something that worked before.
- **should-fix:** people will hit this bug in normal use.
- **optional:** everything else, including rare cases and style.

Write the result in this form, most severe first:

```text
Verdict: clear | changes needed
R1 [must-fix] path/to/file:12 What goes wrong, and when. Fix: the smallest change that solves it.
R2 [optional] path/to/file:40 ...
```

The verdict is `clear` when no finding is must-fix or should-fix. With no findings at all, write the verdict and "No findings." An ID belongs to its finding for good: in later rounds keep the old IDs and continue the numbering for new findings.

If you reach a decision you can't make from this brief and the code, stop and ask. Use your tool for asking the user a question if you have one; otherwise ask in plain text, with the options you see, and end your turn. Don't guess, and don't do the rest of the work first.

Write your result to `$REX_WORKER_OUT`, then stop.
