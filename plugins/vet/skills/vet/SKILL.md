---
name: vet
description: Use for /vet, or when the user asks for a second opinion, wants other models to review something, or wants several models' views on a change, plan or question. Sends a neutral brief to a model from another vendor, or to several when asked, tests every finding that comes back, and reports which are confirmed and which are wrong. Changes nothing unless the user asks for fixes.
argument-hint: "[change, plan or question; defaults to the current diff] [fix]"
---

# Vet

A second opinion helps only if the reviewer forms it independently and someone tests what it says. Never skip either.

## Step 1: Settle the target

The skill's argument names the target. With no argument, use the current branch's changes against its base, including uncommitted and untracked files. If there is nothing to review, ask.

For code, run the project's checks for the changed area first. If one fails because of the change, stop and report that, because a reviewer would only find the same failure.

Don't edit the target until every reviewer has finished.

## Step 2: Pick the reviewer

A reviewer can be any agent or model, including a subagent, that starts without this conversation, can read the project but not change it, and has a known vendor.

Use the models the user names. Otherwise pick **one** that is already available, from a vendor other than your own. Pick two or three only when the user asks for several views or says a mistake would be costly. Take each from a different vendor, because running the same model again finds little that's new. A list of installed agents is a choice to pick from, not a request to use them all.

`reviewers.md`, next to this file, has tested commands for some agents. For any other agent, find in its help how to run one prompt with writes blocked, then test it, because saved settings can override those options. In an empty temporary folder, ask it to create a file with every tool it has, including the shell. If a file appears, don't use that agent.

- Leave the model and effort at the agent's default unless the user names one or the command needs one. Never name a model from memory.
- Never install an agent, sign in or change its settings.
- Leave out any vendor the project's instructions rule out.
- If your own sandbox blocks the launch, ask the user to allow it.

If only your own vendor is available, run one fresh session and call it a second look, not an independent review.

Before launching, tell the user in one line which models will receive the work.

## Step 3: Write one brief

Write the brief to a temporary file outside the project and send every reviewer the same one. Leave out your opinion, the parts you're unsure about and anything another reviewer said, because a reviewer told where to look stops looking elsewhere. Never include secrets.

```text
Review the work below and report what you find. You may read any file in this
directory. Change nothing and start no other agents.

Goal: <what the work should achieve, in the user's words>
Constraints: <decisions already made, and what is out of scope>
Checks already run: <each command and its result>

Report a problem only if you can say what triggers it and what goes wrong.
Skip style. Ask for a test only if you can name the regression it would catch.
Write each finding as:

[must-fix or should-fix] <location>: <what goes wrong, and when>
Evidence: <the line, source or reasoning that shows it>

must-fix: the work misses its goal or breaks something that worked before.
should-fix: people will run into it in normal use.

If you find nothing, write "No findings". Always end with "Read:" and the files
or sources you opened, then "Not checked:" and what you couldn't check.

<the full diff with new files, or the full plan>
```

**For a question,** write down your own answer first. Then send only the question and its constraints, and ask for an answer, the evidence for it and what would change it. Keep the first paragraph and the "Read:" and "Not checked:" lines.

If the diff is over 100 KB, ask the user which part matters most.

## Step 4: Collect the answers

Launch all the reviewers at once. For several command-line agents, use one shell command that starts each in the background and ends with `wait`. Never sleep for a fixed time. Stop any reviewer still running after 10 minutes, but no sooner, because high effort settings are slow. Read nothing until all of them have finished.

A reviewer that fails, times out or doesn't say what it read gave **no answer**. Retry a failure once, but never a timeout. If nobody answered, try another vendor. Never count a missing answer as finding nothing, and never fill its place with your own view.

Then check that the project's files are as you left them.

## Step 5: Test every finding

Treat each finding, and each claim an answer depends on, as if only one reviewer had raised it. Agreement isn't evidence, because models can be wrong together.

- **Confirmed:** a run, a measurement, a primary source or a path from a real caller shows it.
- **Rejected:** evidence shows it's wrong. Cite the line or the output. "Unlikely" isn't evidence.
- **Open:** neither could be shown. Say what would settle it.

If you wrote the work, you will want to reject findings, so hold a rejection to the same standard as a confirmation. Set the severity yourself from the brief's definitions. When the disagreement is a judgment call, give the user both sides and your pick.

Delete every file you made for these tests.

## Step 6: Report

Keep it under 250 words, plus 30 for each finding after the third.

1. **Verdict:** one line saying what must be fixed, and how many findings are confirmed, open and rejected. If none are confirmed, say no problems were found. Never say the work is ready, safe or correct, because reviewers miss real bugs.
2. **Findings:** a table of confirmed and open findings, most severe first, with the evidence and who raised each one.
3. **Rejected:** one line each with the evidence, so the user can overrule you.
4. **Reviewers:** each model, and whether it answered.

For a question, replace the first two with your answer and the evidence that decides it, then where the reviewer differed and who was right. Say so if it changed your mind.

Never ask for or report scores, because nobody can check a 7. End with one line offering to fix the confirmed findings. Post to a pull request only if the user asks.

## Fixing

Fix only when the user asks. Make the smallest change that resolves each confirmed finding, and never add a test, helper or option only to satisfy a reviewer.

Then send the new diff and the findings you fixed, and ask only whether each is resolved and whether a fix broke anything. A full review every round turns up new nits forever. Test the answers as in step 5.

Stop at whichever comes first:

- No confirmed finding is left.
- Three rounds have run, counting the first. Report what is still open, because running out of rounds isn't a pass.
- The fixes have grown the diff by more than 50 lines or a quarter, whichever is larger. Ask the user before going on.
