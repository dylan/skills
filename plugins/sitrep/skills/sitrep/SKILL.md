---
name: sitrep
description: Required for "catch me up", "where was I", "where were we", "what's left here" and /sitrep. Never answer these from the conversation alone, even when it seems to hold the answer, because the work may have been merged, replaced or outdated since. The skill checks the thread against what is true now, decides whether the work is still worth doing, and recommends one next step in a 15-second read, changing nothing until the user agrees. Also use when the user comes back to an old thread, branch or pull request, or asks whether paused work is still needed.
argument-hint: "[branch, pull request or topic; defaults to this thread]"
---

# Sitrep

The user has forgotten the details, and the world may have moved while they were away. Tell them what is true now and what to do next.

Catching up is read-only. The user is asking because they don't remember the state, so they can't yet agree to change it. Never push, rebase, close, comment, delete, stop a process or edit a file before step 5. Fetching from a remote is fine.

## Step 1: Recover the thread

From the conversation, or from the branch, pull request or topic the user named, collect:

- **Goal:** what the user wanted, in their terms. Later corrections replace earlier requests.
- **Last state:** what was finished, what was half done, and what was only planned.
- **Loose ends:** questions the user never answered, promises the agent made, and anything it started that may still be running.

With no history to read, work from the current branch, uncommitted changes, recent commits, open pull requests and notes in the project. Call the goal inferred in the report. If several threads fit equally well, list up to three and ask which one.

## Step 2: Check it against now

Treat everything in the thread as a claim with a date on it. Recheck each fact the verdict depends on at its source, because a passing test or an open pull request from last week proves nothing today.

- **Code:** fetch, then compare with the current default branch. Is the work merged, closed or superseded? Does the problem still exist there? Has someone else opened a fix? Did the code it relies on change? A merge without conflicts doesn't prove the approach still fits, so read what changed in the files and interfaces it touches.
- **Reviews and builds:** read the live status and any comments that arrived since the last turn.
- **Everything else:** reopen the document, ticket, message, data or deadline the work depends on.
- **Loose ends:** check whether each process, job or temporary resource from step 1 is still there, using its recorded ID. A matching name or port can belong to something else.

If a source can't be reached, say so in the report. Never fill the gap from the thread.

## Step 3: Pick one verdict

Take the first that fits:

1. **Done:** this thread's own work met the goal where it counts, such as merged, sent or published. Only cleanup is left. If someone else's work met it, that's Drop.
2. **Drop:** the need is gone, or someone else's work already covers it. This needs evidence you can cite. Age and lost momentum are not evidence.
3. **Waiting:** the next move belongs to someone or something else. Name who or what, and since when.
4. **Rethink:** the goal holds, but the approach no longer fits what changed. Name the change that broke it and the smallest approach that would work.
5. **Continue:** everything else, including a close call on Drop. Finished work thrown away costs more than one more look.

## Step 4: Report

The report is the reply itself. Never end the turn by announcing it. Write for someone who remembers nothing. Stay under 120 words, in plain English, with no history of who did what when. Use this shape:

> **<Verdict>:** <the reason, in one sentence>
>
> **What this is:** <the problem and why it matters, in one sentence>
> **Where it is:** <what exists now, with a link or path>
> **Changed since:** <only what affects the next step; leave the line out if nothing does>
> **Left:** <one to three items; leave the line out if nothing is>
>
> **Next:** <one recommended action, as a yes-or-no question>

Put an unanswered question in **Next** when it blocks the work. Mark anything you couldn't check as "not checked". When **Next** would change something, name every change and its target, so a yes covers exactly that.

## Step 5: Act on the answer

A yes covers the actions named in **Next** and nothing else. Recheck the state right before acting, then:

- **Closing your own work in favor of someone else's:** link theirs in the closing reason. Leave the shared issue open until theirs lands. Never close or merge another person's work.
- **Updating a branch:** leave uncommitted changes alone and use a separate worktree if there are any. Confirm the diff still does what it did before, run the checks for the area it touches, and push only if the remote branch hasn't moved.
- **Cleaning up:** remove only what this thread started and can identify by ID. List anything uncertain and leave it.

Finish with a one-line receipt. If a step fails, stop and say what did and didn't happen.
