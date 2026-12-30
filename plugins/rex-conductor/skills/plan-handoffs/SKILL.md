---
name: plan-handoffs
description: Splits work into commits that build on each other and are each easy to review. Used by conduct to plan handoffs. Also use when the user asks to break a change, plan or existing diff into incremental commits.
user-invocable: false
---

# Plan handoffs

Split the work into commits that build on each other. Each one ships something that works by itself, and someone reading it months later should understand it without the others.

## Size each commit

A commit is the right size when one plain sentence says what it does and why.

- **Too small:** a reviewer can't tell why it's there until they see the next one. Join them.
- **Too big:** the sentence needs "and" to join two things that could ship separately. Split them.

Keep a change together with its tests and docs, since a reviewer needs all of them to judge it. When existing code has to move or be renamed first, make that its own commit, so the change in behavior isn't buried in moved lines.

The project's checks must pass after every commit. If they can't, the split is in the wrong place.

If the whole job is one commit, say so. Don't invent more.

## Order them

Put first what the others build on. Then mark what each commit waits for:

- It waits for another commit when it uses something that commit adds, or when both edit the same file.
- Otherwise it waits for nothing and can be worked on at the same time as the others.

Prefer a split that leaves more commits waiting for nothing, but never at the cost of one that's harder to review.

## Say what the user will look at

Most commits need nothing from the user, because tests or the diff show whether they're right. Name something only when it comes down to how it looks, reads, sounds or feels to use, or when it can't be undone. Say where they'd see it.

## Give back

| Commit | What it ships | Main files | Waits for | User looks at |
|---|---|---|---|---|
| `page-size` | Search loads 50 results at a time, so large accounts open quickly | `src/search.js` | nothing | nothing |
| `empty-search` | A search with no results suggests what to try next | `src/results.js` | `page-size` | the wording, on the search page |

Name each one in two to four plain words joined by hyphens.

For a diff that already exists, use the same table and list the files or parts of files that go in each commit. Don't commit anything unless asked.
