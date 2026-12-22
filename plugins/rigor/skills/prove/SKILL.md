---
name: prove
description: Required when the user asks whether something is right, fixed, done, or safe to ship, merge or close, and for /prove and "how do we know this works". Never answer these from reading alone, even when the answer looks obvious, because a passing test may never touch the problem. Splits a result, claim, fix or answer into testable claims, runs a check for each that could show it wrong, and reports passed, failed or unverified.
argument-hint: <the result, claim or change to check>
---

# Prove

Show whether a result is right with a check that could have shown it wrong. The skill produces evidence, not a review. Rereading the work, by the model or the user, isn't evidence, because neither can disagree with it the way running code or a primary source can.

## Input

The skill's argument names the result to check: a claim, a diff, an answer, a document or a number. With no argument, check the most recent result in this conversation, including the agent's own. If there is nothing to check, ask what to check.

## Step 1: State the claims

Rewrite the result as a short list of testable claims, splitting compound ones. Nobody can check "the fix works". Anyone can check "the request that returned 500 now returns 200, and the existing suite still passes".

Mark the load-bearing claims, whose failure would make the result wrong or harmful, and check those first. Leave out any claim whose failure wouldn't change what the user does next.

## Step 2: Pick a check for each claim

Pick the strongest check that can run from here. Roughly from strongest to weakest:

1. **Execute:** run the test suite, the program, the query or a scripted repro.
2. **Measure:** time it, count it, diff the output or profile it.
3. **Known-answer case:** feed it an input whose correct output is already known.
4. **Primary source:** the spec, dataset, filing or source code, quoted with its location.
5. **Independent second source:** one that didn't come from the first.

Write the pass condition next to each check before running anything: the exact output, number, status or quote that counts as a pass. Never change it after seeing the result.

The check must not share the result's source of error. A test written from the same misunderstanding as the code will agree with the mistake. So will a mock that stands in for the thing being checked, or the same model working out its own answer again.

**When the claim is that something was fixed, the check must fail on the version before the fix and pass after it.** If it passes on both, it never touched the bug, so pick another check. Claims that nothing else broke only need to pass on the new version. Run the old version in a separate worktree or copy, so the user's changes stay where they are. If the old version can't run here, a recorded failure of the same check counts, such as the error the user reported. With neither, mark the claim unverified.

## Step 3: Run the checks

Run every check that can run here, and capture the command and the relevant output. A check that is only described proves nothing. Some checks need credentials, hardware, production data or a person. Mark those claims unverified and say exactly what would run the check.

Then delete every test, script and worktree you made for these checks, because the user would have to maintain whatever is left. Never delete anything that was there before you started.

## Output

Keep the reply under 250 words, plus 30 for each claim after the third. The user wants the verdict and the evidence, and a long report hides both.

1. **Verdict:** one line saying whether the result holds, and how many load-bearing claims passed, failed or remain unverified.
2. **Claims:** a table with one row per claim, giving the check, the pass condition and the result, with failures first. For a fix, the result covers both versions.
3. **Evidence:** for each failure and each unverified claim, the command and the lines of output that decide it, or the quote and where it came from. Make it enough to run the check again, since the repro is gone.

Don't fix failures or add tests unless the user asks. End with one line offering to fix what failed, or to add a repro as a permanent test if it guards against a likely regression that the existing checks would miss.

## Failure modes

- A check that can't fail, such as asserting that a function returns something, testing a mock, grepping for code that was just written, or a repro that passes with and without the fix.
- Unverified reported as passed. If a check didn't run, its claim didn't pass.
- Checking the easy claims: verifying three trivial ones and skipping the claim the result depends on.
- Self-agreement: any check that comes down to the model's judgment or the user's approval.
