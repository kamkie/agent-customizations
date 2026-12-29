# Simplification comparison

Choose a bounded synthetic or project diff and record its base and candidate
revisions. Inspect the diff against the base and neighboring code for candidate
comments, guards and type escapes ([CURSOR-DESLOP-U1](../digests/technologies/code-review/cursor-deslop.md)).
For each proposed edit, describe the observable behavior it must preserve.

Run the same representative input against both revisions and record outputs,
errors and side effects. For a retry guard, compare a successful retry and
a permanent failure that should stop after one attempt. If the
outputs or effects differ, retain the guard or establish and test an intentional
bug fix. Keep the change focused ([CURSOR-DESLOP-U2](../digests/technologies/code-review/cursor-deslop.md)).

Count review corrections, regressions and unrelated edits for both versions.
An example can demonstrate a changed behavior. Establishing an improvement
in review effort needs a comparison on representative work.
