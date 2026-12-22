---
name: deepen
description: Use for /deepen, or when asked to deepen, sharpen or level up a prompt or task, or how an expert would approach it. Also use when the user wants expert-grade work rather than a longer answer. Rewrites the prompt around the steps, raw sources, methods and outside checks a top professional in the field would use, without making the task bigger.
argument-hint: <the prompt, task or question to deepen>
---

# Deepen

Make the task deeper without making it bigger. Change how the work is done and what counts as done. Keep the goal and scope, and add no deliverables.

## Input

Deepen the skill's argument. With no argument, use the most recent rewritten prompt in this conversation, such as one `narrow` produced, and leave out what it put out of scope. If there is none, use the task the user most recently asked for. If it's unclear which one, ask.

**If the task has three or more deliverables that could each stand alone,** deepen only the one the others depend on. That is often the goal behind the request, even if the user didn't list it. Keep the rest in the prompt as later steps, in the user's words. Deepening them all turns one request into a program of work.

## Step 1: Look first

Read what the task touches before prescribing anything: the files, docs, data and tools it names or depends on. Check whether something installed or already in the project does part of the job. Looking is read-only and doesn't count as starting the task. Stop when you can point to real files, commands and numbers. Never prescribe a change to something you've only seen the name of. Mark anything you name but didn't check as "not checked".

Then work out what the user wants, from the whole conversation. Later corrections replace earlier requests. When they point at an idea or a design, work from what they want it to become. An audit of what's already built answers a different question.

## Step 2: Answer four questions

Pick the narrowest field whose standards will judge the result, and answer as a named practitioner in it, such as a forensic accountant or a senior SRE who runs incident reviews. "An expert" is too vague to have methods. If the task spans fields, pick the one where a mistake would cost the most.

1. **What would they do that the prompt doesn't ask for?** Look for a routine step it skips, such as checking the base rate or ruling out the simplest explanation. If a higher target is within reach, name it: a performance engineer might aim to load a page in 200 ms when the prompt asks for five seconds. If the prompt already has the routine steps, keep its method. If nothing in the task suggests a number, don't invent one.

2. **What raw material would they start from?** Go upstream of what someone has already digested: the dataset behind the chart, the source code behind the docs, the transcript behind the summary. Name it and where to get it. If it's out of reach, name the closest substitute.

3. **What methods and tools would they use?** Name the technique, instrument, library or procedure: "`git bisect` with a scripted repro", "a Kaplan-Meier curve with R's `survival` package". "Research it", "analyze the data" and "follow best practices" don't count.

4. **What outside the model and the user would show the work is on track?** Pick a check the agent can run itself, and say which result means keep going and which means change course. It must be able to catch the likely mistake: a test that repeats the code's wrong assumption will miss it. Self-review and another model's opinion don't count. If the task is an experiment, its result is the check. If quality is a matter of taste, check the parts that aren't, such as facts and constraints, and say the rest needs a person.

## Step 3: Rewrite the prompt

Name the starting material, the method and target, and the result that counts as success. The user must be able to start now, so replace any missing fact with a stated assumption. A rewrite that makes them wait for data, access or a decision has failed.

Keep the prompt under 200 words, or twice the original's length if that's longer. Later steps in the user's words don't count. Then compare it with the original: restore any goal, constraint or exclusion that dropped out, and remove any deliverable you added.

## Output

1. **What I think you want:** one sentence, so the user can correct it.
2. The rewritten prompt in a fenced block.
3. Up to four bullets, under 120 words in all: what you found in step 1 that changes the approach, why the check would catch the likely mistake, and anything not checked. If you split off later steps, say here that `narrow` would help. Don't repeat what the prompt says.
4. One line offering to run it.

**For a question,** or when the user wants to think something through, skip this format. Lead with the answer, keep it under 350 words, and end by offering a first step. A request to build or do something is a task, even if it ends with a question. Let the four questions shape the answer without listing them.

Run the prompt without asking when the user already said to run or apply the result. When another agent will do the work, give it only the prompt. Otherwise wait for a yes.
