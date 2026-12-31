# Simplify a changed diff

A cleanup pass can make a change easier to review by removing indirection and
making the existing contract visible. Start with the PR or MR's actual target,
or the agreed base revision for local work. For a branch diff, inspect
`git diff <verified-base>...HEAD` after substituting that ref. Inspect staged
and unstaged changes separately if those are in scope. Read nearby callers and
tests before deciding which checks, wrappers and comments add value.

Describe the behavior callers rely on, including errors and side effects.
Capture representative outcomes with the same assertions before and after the
edit. Compare against explicit expectations so that the test can detect a bug
shared by both versions.

## Example

A notification sender accepts a recipient from outside the module and sends a
message through an injected transport. The fixture's transport contract allows
one retry after a transient 503 because that response means the message was
never accepted. A successful sender returns the transport receipt unchanged.

The [fixture](simplify.test.mjs) shows the original code beside a version that
constructs the payload inline and calls the transport directly.
It keeps recipient validation at the input boundary and preserves empty subject
lines. It also checks the actual send count and payloads.

Run from this directory with Node.js 20 or newer. The test uses only built-in
modules and makes no network requests.

```sh
node --test simplify.test.mjs
```

| Candidate | What to check in the selected diff |
| --- | --- |
| A helper that just forwards arguments | Compare with direct calls nearby. Check whether the helper also supplies defaults or changes the shape of the result. |
| A wide type assertion | Model and narrow the actual input at its boundary. Add a case for the input that the assertion hid. |
| A comment that repeats the next line | Remove it when the code is clear. Keep the rationale for retrying only when the transport confirms non-acceptance. |
| A retry that looks like a duplicate send | Try deleting the retry in `sendAfter`. The transient failure case requires two calls and a returned receipt. Removing the recipient check similarly fails the invalid-input case. |

Record the change and any boundary worth explaining in the existing review.
Use ordinary review first. Compare a separate pass on matched diffs by counting
review corrections and checking behavior and unrelated churn.

Cursor Team Kit's selected-diff inspection inspired this recipe. The
characterization fixture and base selection guidance are original.
[Cursor Team Kit deslop](https://github.com/cursor/plugins/blob/b21ab167c8d6aad6e4d91bc0de429eedd49665ed/cursor-team-kit/skills/deslop/SKILL.md)
