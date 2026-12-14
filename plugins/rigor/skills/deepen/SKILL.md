---
name: deepen
description: Deepens a task prompt before it runs. It names what a top professional in the field would do that the prompt doesn't ask for, the rawest material they would start from, the methods and tools they would use, and a check outside the model and the user that would show the result is right. Then it rewrites the prompt to ask for exactly that. Use when the user runs /deepen, asks to deepen, sharpen or level up a prompt or task, asks how an expert would approach something, or wants expert-grade work rather than a longer answer.
argument-hint: <the prompt or task to deepen>
---

# Deepen

Make the task deeper without making it bigger. The skill produces a better prompt; it doesn't do the work.

## What makes this work

Each part of the method closes a gap between an amateur request and professional work.

- Depth, not breadth. The rewrite keeps the goal and scope and adds no deliverables; it changes how the work is done and what counts as done.
- Diagnosis first. The four answers show the user where the rewrite's target and method came from.
- A named professional. A top practitioner sees room to aim higher and knows the steps the user didn't think to ask for.
- Raw material. Digests carry someone else's framing and errors. Starting upstream finds what they dropped.
- Named methods and tools. A method with a name can be run, checked and repeated; "analyze it carefully" can't.
- An outside check. Fast, independent feedback lets the agent see what worked, adjust and try again without waiting for the user to inspect each attempt.

## Input

The prompt to deepen is the skill's argument. With no argument, deepen the most recent rewritten prompt in this conversation, such as one narrow produced, and leave out what it deferred. If there is none, use the task the user most recently asked for. If it's unclear which prompt to deepen, ask. Don't start the task.

## Step 1: Name the field and the professional

Pick the narrowest field whose standards will judge the result, and name the practitioner: "a forensic accountant", "a senior SRE who runs incident reviews", "a structural editor at a literary press". "An expert" is too vague. If the task spans fields, pick the one where a mistake would cost the most. Answer the rest as that person.

## Step 2: Answer the four questions

Make every answer concrete enough to act on now. Name the sources, files, techniques and tools the professional would use. Give numbers when they help set a target or judge the result.

1. **What would they do that the prompt doesn't ask for?** Name the target they'd set for the same goal, one that sounds unreasonable but is within reach. A performance engineer might aim to load a page in 200 ms when the prompt asks for five seconds. Look for a routine step the prompt skips, such as checking the base rate or ruling out the simplest explanation. If the prompt already includes the professional's routine steps, say so and keep its method rather than inventing an extra step.

2. **What raw material would they start from?** Go upstream of what someone has already digested: look for the dataset behind the chart, the filing behind the news story, the source code behind the docs or the transcript behind the summary. Name the source and where to get it. If it's out of reach, name any close substitute you can use. When you lack a source or a number, put the assumption you're working from in the rewrite.

3. **What methods and tools would they use?** Name the technique, instrument, library, standard or procedure: "a Kaplan-Meier curve with R's `survival` package", "`git bisect` with a scripted repro", "a five-whys pass on the incident timeline". "Research it", "analyze the data" and "follow best practices" don't count.

4. **What outside the model and the user would show whether the work is on track?** Prefer a tool or test the agent can run itself for quick feedback. Say what result would tell it to keep going or change course. Self-review, "looks correct" and another model's opinion don't count. Choose a check that can catch the work's likely mistake. A test that repeats the code's wrong assumption will miss it. When the task explores a hunch or builds the thing that tests a hypothesis, the experiment is the check. A quick result that says to pursue the idea or drop it is a full answer. Name the check here. Running it is prove's job.

## Step 3: Rewrite the prompt

Write a prompt the user can start now. Sharpen the user's direction and keep their goal, scope, constraints and voice. If the user lacks information, state a working assumption so they can begin. Draw on the four answers.

- Name the starting material (answer 2).
- Set the target and describe how the professional would reach it (answers 1 and 3).
- Say what result counts as success or settles whether to keep going (answer 4).

Cut whatever the answers made obsolete. Keep the prompt as short as it can be; a paragraph or a short list is usually enough.

Then compare the finished rewrite with the original. Restore any goal, constraint or exclusion that dropped out, and remove any deliverable it added.

## Output

Name the field and professional in one line. Then give the four answers, numbered, as briefly as the specifics allow. Put the rewritten prompt in a fenced block so the user can copy it, and end with one line offering to run it. Don't run it until the user says to.

## Before you finish

- Replace generic advice like "validate the results" with the specific step, source or check.
- Keep the higher target within the original deliverable.
- Trace a digest back to its source, or call it a digest if that's what you have.
- Ask whether the check could catch a mistake both the model and the user missed.
- If the rewrite would start work later than the original prompt, it has failed. Replace the delay with an assumption the user can start from.
