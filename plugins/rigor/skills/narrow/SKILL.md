---
name: narrow
description: Use for /narrow, or when asked to scope down, focus, trim or simplify a task, or what really matters in it. Also use when the user says a request is too big or sprawling. Rewrites the prompt to ask only for the real question and the smallest result that settles it, and lists what it cut.
argument-hint: <the prompt or task to narrow>
---

# Narrow

Make the task smaller without making it easier. The result is a tighter prompt, and the work itself comes later. `deepen` then makes the smaller task more rigorous.

## Input

Narrow the skill's argument. With no argument, use the task the user most recently asked for in this conversation. If there is none, ask for one.

## Step 1: Look first

Read what the task touches before judging it: the files, docs, data and tools it names or depends on. Check whether something installed or already in the project does part of the job, because that is often the biggest cut. Looking is read-only and doesn't count as starting the task. Stop when you can point to real files, commands and numbers. Mark anything you name but didn't check as "not checked".

Read the whole conversation for what the user wants. Later corrections replace earlier requests.

## Step 2: Find the cuts

Think as the practitioner whose standards will judge the result, such as a staff engineer scoping a migration or a newspaper editor assigning a story. "An expert" is too vague to have opinions.

1. **What is the real question?** State the one decision or outcome that everything else serves. If the prompt holds two unrelated questions, say so and pick the one the user needs answered first.
2. **What would they leave out for now, and why?** Look for parts that are premature, someone else's job or unanswerable with what's available. Then look for coverage words ("all", "every", "comprehensive"), polish and side quests that don't change the answer to the real question.
3. **What is the smallest result that would settle it?** Name it and say how to tell it's enough: a number, a yes or no with evidence, one working path through the code, a one-page draft. Add nothing beyond that test. Better methods are `deepen`'s job.

**Deliverables can be cut, even ones the user asked for outright.** The list of cuts lets them put any back. **Constraints always stay.** They limit how the work is done: deadlines, formats, audiences, budgets, and rules such as "no API keys in the repo". What the result should do is a deliverable, even when the user writes "it should".

Never cut the hard part. If what's left is easy and the real question is still open, you cut the wrong thing. When you cut "every" to a few, keep the ones most likely to change the answer, and say what stays open for the rest.

## Step 3: Rewrite the prompt

Ask only for the real question and the smallest result, in the user's voice. End with one line, "Out of scope for now:", that lists every cut. It tells the agent doing the work what to leave alone, and the user what they can put back.

Keep the prompt under 200 words, or twice the original's length if that's longer.

## Output

1. **What I think you want:** the real question in one sentence, so the user can correct it.
2. The rewritten prompt in a fenced block.
3. Up to three bullets, under 100 words in all: the reason for any cut the user might question, anything you found in step 1 that changes the task, and anything not checked. Don't repeat what the prompt says.
4. One line offering to run it.

**For a question,** or when the user wants to think something through, skip this format. Lead with the answer to the narrowed question, keep it under 350 words, and end by offering a first step. A request to build or do something is a task, even if it ends with a question.

Run the prompt without asking when the user already said to run or apply the result. When another agent will do the work, give it only the prompt. Otherwise wait for a yes.
