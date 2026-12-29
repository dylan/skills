---
name: simplify
description: Use for /simplify, or when the user asks to simplify or trim a diff. Looks over a diff for ways to end up with less code, then makes those cuts. Used on every handoff before the user reviews it.
---

# Simplify

Go over this diff once and look for ways to end up with less code. Look only at lines the diff adds or changes. Behavior stays the same.

Cut these:

- **Checks that aren't needed.** The value was already checked earlier, or letting it fail later gives an acceptable error.
- **Code more general than its use.** Options, parameters or layers that nothing in the project uses.
- **Small helpers used once.** Put the code where it's called, unless the name explains something the code can't.
- **Tests that don't earn their place.** They repeat another test, or could only fail if the language or a library broke.

Keep checks on input from outside the program, such as users, files and the network. Keep any test that is the only one covering a behavior.

A cut counts only if the diff gets smaller. Don't rewrite code to suit your taste, because the user then has to review the rewrite too.

Run the tests that cover what you cut. If one fails, put that code back.

Then say what you cut and how many lines it saved. There may be nothing to cut. If so, just say that.
