---
name: prove
description: Use for /prove, when asked to prove, verify or check that something is right, or "how do we know this works". Also use when the user wants evidence about finished work instead of reassurance. Splits a result, claim, fix or answer into testable claims, runs a check for each that could show it wrong, and reports passed, failed or unverified.
argument-hint: <the result, claim or change to check>
---

# Prove

Show whether a result is right with a check that could have shown it wrong. The skill produces evidence, not a review.

## What makes this work

- Testable claims. Nobody can check "the fix works". Anyone can check "the request that returned 500 now returns 200, and the existing suite still passes".
- An outside check. Neither the model rereading its own work nor the user eyeballing it can disagree with the result. Running code, taking a measurement, reproducing a number or reading the primary source can.
- Pass conditions written first. Writing down what counts as a pass before seeing the outcome keeps the goalposts from moving to fit it.
- Running the check. A check that is only described proves nothing, so an unrun check leaves its claim unverified.

## Input

The skill's argument names the result to check: a claim, a diff, an answer, a document or a number. With no argument, check the most recent result in this conversation, including the agent's own. If there is nothing to check, ask what to check.

## Step 1: State the claims

Rewrite the result as a short list of testable claims, splitting compound ones. Mark the load-bearing claims, whose failure would make the result wrong or harmful. Check those first and skip trivia.

## Step 2: Pick a check for each claim

Pick the strongest check that can run from here. Roughly from strongest to weakest:

1. **Execute:** run the test suite, the program, the query or a scripted repro.
2. **Measure:** time it, count it, diff the output or profile it.
3. **Known-answer case:** feed it an input whose correct output is already known.
4. **Primary source:** the spec, dataset, filing or source code, quoted with its location.
5. **Independent second source:** one that didn't come from the first.

Before running anything, write the pass condition next to each check: the exact output, number, status or quote that counts as a pass.

The check must not share the result's source of error. A test written from the same misunderstanding as the code will agree with the mistake. So will a mock that stands in for the thing being checked, or the same model working out its own answer again.

**When the claim is that something was fixed, the check must fail on the version before the fix and pass after it.** If it passes on both, it never touched the bug, so pick another check. Claims that nothing else broke only need to pass on the new version. Run the old version in a separate worktree or copy, so the user's changes stay where they are. If the old version can't run here, a recorded failure of the same check counts, such as the error the user reported. With neither, mark the claim unverified.

## Step 3: Run the checks

Run every check that can run here, and capture the command and the relevant output. Some checks need credentials, hardware, production data or a person. Mark those claims unverified and say exactly what would run the check.

Then delete every test, script and worktree made for these checks, because each one left behind is something the user has to maintain. Keep a new test only if it meets the project's own rules for tests. If the project has none, keep it only when you can name a likely regression that the existing checks would miss. Never delete anything that was there before you started.

## Output

Lead with the verdict in one line: how many load-bearing claims passed, failed or remain unverified. Then give a table with one row per claim, listing the claim, the check, the pass condition and the result, with failures first. Under the table, give the evidence for each failure and each unverified claim: the command and output, or the quote and where it came from. For a fix, show the result on both versions. Include the key lines of any deleted repro so it can be run again. End the evidence by naming each new test you kept and why, or say that you kept none.

Don't fix failures unless the user asks. End with one line offering to.

## Failure modes

- A check that can't fail, such as asserting that a function returns something, testing a mock, grepping for code that was just written, or a repro that passes with and without the fix.
- A moved goalpost: rewriting the pass condition after seeing the result.
- Unverified reported as passed. If a check didn't run, its claim didn't pass.
- Checking the easy claims: verifying three trivial ones and skipping the claim the result depends on.
- Self-agreement: any check that comes down to the model's judgment or the user's approval.
