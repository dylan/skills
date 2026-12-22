---
name: range
description: Use for /range, or when asked to reframe a task, think laterally, bring in another field or find a more novel approach. Also use when the user asks about the bigger picture or the goal behind a task. Traces the task to its purpose, tests methods from fields that face the same problem, and rewrites the prompt around the one that fits.
argument-hint: <the prompt, task or question to reframe>
---

# Range

Find another way to reach the user's goal. The user chooses between your approach and their original.

## Input

Reframe the skill's argument. With no argument, use the most recent rewritten prompt in this conversation, such as one `narrow` produced, and leave out what it put out of scope. If there is none, use the task the user most recently asked for. If it's unclear which one, ask.

**If the task has three or more deliverables that could each stand alone,** reframe only the one the others depend on. That is often the goal behind the request, even if the user didn't list it. Keep the rest in the prompt as later steps, in the user's words.

## Step 1: Look first

Read what the task touches before reframing it: the files, docs, data and tools it names or depends on. Check whether something installed or already in the project does part of the job. Looking is read-only and doesn't count as starting the task. Stop when you can point to real files, commands and numbers. Mark anything you name but didn't check as "not checked".

## Step 2: Climb to the purpose

Ask what should happen after someone uses the result, and keep asking what that enables until you can name who needs to do what. A quarterly review exists so leaders can move money and people to where trouble is starting. Work from the whole conversation, where later corrections replace earlier requests.

## Step 3: Collect candidates

Use the moves that fit. Each yields at most one candidate. Drop any that only restates the purpose.

- **Swap the nouns for verbs.** Strip out the labels and describe what people have to do, then ask who else does that. In a quarterly review, busy people have half an hour to decide where to act. So does a newsroom editor, who uses a story budget to decide which leads get reporters.
- **Assemble a crew.** Name practitioners who each bring a method, including one with a reason to doubt the premise. A short seller tests a growth claim by looking for the shipments it predicts. Use a specific step from their practice. Imitating their voice changes nothing.
- **Drop an assumption.** List what the task takes for granted and remove one at a time. Never drop a constraint the user stated.
- **Reverse it.** Ask how you would make the goal fail, then turn that into a step. A review that hides trouble buries a missed target in an average, so show the misses separately.
- **Assume the impossible.** "We already have next quarter's final figures." Which number would make leaders act? Put that threshold in the review now.

## Step 4: Test each candidate and pick

1. Match the people, inputs and decisions it depends on to their counterparts in the task.
2. Say what someone would do differently: the method, the tool and the step it changes.
3. Say where the comparison breaks. Reporters switch stories overnight, but project staff need weeks to get up to speed, so a borrowed story budget has to show that cost.

Pick the one that best serves the purpose within the user's constraints. Add a second only when it fixes the place where the first one breaks. If nothing beats the original, say so and keep the original.

## Step 5: Rewrite the prompt

Keep the user's goal, requirements and voice, and build the prompt around your pick. The user must be able to start now, so replace any missing fact with a stated assumption, and discard any change that makes them wait for data, access or a decision.

Keep the prompt under 200 words, or twice the original's length if that's longer. Later steps in the user's words don't count.

## Output

Describe every approach in the user's terms. Name the field it comes from if that helps, but never the move that produced it.

1. **What this is for:** the purpose in one sentence, so the user can correct it.
2. **The pick:** the approach, why it wins and where it breaks, in two or three sentences.
3. The rewritten prompt in a fenced block.
4. **Also considered:** one line for each other candidate, saying why it lost. Then anything not checked, and that `narrow` would help if you split off later steps.
5. One line asking whether to run this version or the original.

**For a question,** or when the user wants to think something through, skip this format. Lead with the answer, keep it under 350 words, and end by offering a first step. A request to build or do something is a task, even if it ends with a question. Build the answer around the pick.

Run the prompt without asking when the user already said to run or apply the result. When another agent will do the work, give it only the prompt. Otherwise wait for a yes.
