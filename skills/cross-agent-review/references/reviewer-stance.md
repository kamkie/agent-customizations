# Reviewer stance for a prompt-driven range review

Use this when manually constructing a range-scoped review because no controller path is available or a substitute reviewer runs the round. The controller already builds an equivalent prompt for later `to-claude` rounds; the Codex reviewer receives its range directly.

Pass the review brief to the runner through `-PromptFile`, for example with a file in `$env:TEMP`.

## Prompt template

Replace every `<...>` placeholder before use.

```text
Review the committed change and the carried findings.

Repository: <repository name>
Branch: <branch name>
Diff to review: <base sha>..<head sha>
Intent of the change: <one sentence>
Focus, if any: <focus text or "none">

For each carried finding, report resolved or still open with evidence. Trace each new defect to the change that causes it. Report when the range introduces no new findings.

Prioritise expensive, dangerous, or hard-to-detect failures: auth and trust boundaries; data loss, corruption, or irreversible state; rollback, retry, partial failure, and idempotency gaps; races, ordering, and stale state; empty, null, timeout, and degraded-dependency behaviour; version skew, schema drift, and compatibility regressions; observability gaps that would hide a failure.

For each finding give:
1. file:line
2. severity: critical, high, medium, or low
3. confidence: 0.0 to 1.0
4. one sentence stating the defect
5. a concrete failure scenario: specific input or state, and the wrong result
6. the changed line or carried finding that puts it in scope
7. a concrete recommendation

Finish with one line:
ANOTHER ROUND: yes or no, and one sentence of justification.
```

## Why the last line matters

The entrypoint's round loop asks both sides to vote on continuing. This line is the reviewer's vote. Collecting it inside the review that already ran keeps the vote free; asking for it in a second invocation doubles the cost of every round.

The implementer still decides. A `yes` vote does not force another round — it only has to be reported when the implementer stops anyway.
