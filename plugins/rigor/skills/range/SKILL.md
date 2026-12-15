---
name: range
description: Rewrites a task prompt before the work starts. It traces the task to its purpose, looks for methods in fields that face the same problem, and tests which approach fits. Use when the user runs /range, asks to reframe a task, bring in another field or discipline, think laterally, look at the bigger picture or the goal behind a task, or find a more novel approach.
argument-hint: <the prompt or task to reframe>
---

# Range

Find another way to reach the user's goal. Offer a rewritten prompt alongside the original task. The user chooses which to run.

## Input

Use the skill's argument as the prompt. With no argument, use the most recent rewritten prompt in this conversation, such as one narrow produced, and leave out what it deferred. If there is none, use the task the user most recently asked for. If it's unclear which prompt to use, ask. Leave the work itself for later.

## Step 1. Go up to the purpose and come back down

Ask what should happen after someone uses the result. Keep asking what that enables until you can name who needs to do what. State that purpose in one line.

In *How to be more ambitious: a tutorial for humans with models*, Felix Rieseberg uses a quarterly business review as his example. Leaders use the slide deck to catch problems early and move money and people where they will help. What else would let them make that decision?

Come back down to one possible change in the work. A review could open with the staffing decision and compare two ways to fill the gap. If the user needs slides, put that comparison in the deck. If the format is open, a decision memo could serve the same purpose.

## Step 2. Look across fields

Use the moves that fit. Each move, including the climb to the purpose, can yield at most one candidate.

- **Replace the nouns with verbs.** Use Tom Kelley and Jonathan Littman's move from *The Art of Innovation*. Strip out the labels and describe what people have to do. In the review, busy people have half an hour to judge what caused a change and decide where to act. Who else does that? A newsroom editor uses a story budget to decide which leads get reporters before deadline.
- **Assemble the crew.** Name practitioners who each bring a method. Include someone with a reason to challenge the premise. A short seller tests a growth claim by looking for the increase in shipments it predicts. A forensic accountant reconciles reported sales with cash receipts. Give the agent a specific step from their practice. Imitating their voice leaves the work untouched.

## Step 3. Try a lateral move

Use Edward de Bono's lateral thinking moves where they expose a choice the prompt hides.

- **Challenge assumptions.** List what the task takes for granted. Drop one assumption at a time and see which change opens a workable route. Keep the user's explicit constraints.
- **Reverse the direction.** Flip the goal or the sequence. What would a review do if it aimed to hide trouble? Bury a missed target in an average. Turn that finding into a step the user can use.
- **Use a provocation.** Make a deliberately impossible statement, such as “We already have next quarter's final sales figures.” Move from it to a practical idea. Which number would make leaders move staff? Put that threshold in the review now. Drop the provocation if it leads nowhere.

## Step 4. Test the transfer and pick

Apply the same test to every candidate, including a change of framing within the field.

1. Map it piece by piece. Match the people, inputs and decisions it depends on to their counterparts in the actual task.
2. Say what someone would do differently. Name the method, the tool it uses and the step it changes.
3. Say where the comparison breaks and whether the method still helps there.

For the newsroom idea, leads map to troubled projects, reporters to available staff, and the story budget to a table of staffing choices. The review would compare where the next available person could help. Reporters can switch stories overnight. Project staff may need weeks to get up to speed, so each choice needs to show that cost.

Pick the candidate that best serves the purpose within the user's constraints. Give the reason. If none improves on the original, say why the original framing holds.

## Step 5. Rewrite the prompt

Keep the original goal visible in the prompt. Preserve the user's requirements and voice. Ask for the one approach you picked. If the original wins, write the prompt around it.

Make the first step possible now. State an assumption wherever information is missing. A hunch or an experiment already in progress is enough to start. Discard any change that would make the user wait for evidence, access or another decision before starting.

## Output

- Give the purpose in one line.
- For each candidate, name the move and briefly show the mapping, what changes in the work and where it breaks. Skip a move that yields nothing or give it one line.
- Name the pick and give the reason in one sentence. The original task can win.
- Put the rewritten prompt in a fenced block. Keep the original task available as the user's choice.
- End with one line offering to run the rewrite. Wait until the user says to.
