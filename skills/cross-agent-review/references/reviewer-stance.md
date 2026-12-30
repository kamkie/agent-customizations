# Reviewer stance for a prompt-driven range review

Use this for a T3 Code round, and when you write a range-scoped review by hand because no controller path is available or a substitute reviewer runs the round. The controller builds its own prompt.

For T3 Code, send the filled-in template as the `delegate_task` task. Commit first. The SHAs in the template decide what is reviewed, so the reviewer's worktree may be at another commit.

For a local client, write the review brief to a file outside the repository (for example in `$env:TEMP`) and pass it to `agent-delegation` with `--prompt-file`; do not pass a multi-line prompt inline as a quoted argument. Match the transport to the inspection mode:

- **Codex (checkout inspection):** `node $delegate run --transport codex --model astra --access read-only --cwd $repo --prompt-file $brief`
- **Claude (checkout inspection):** pass the same read-only Git rules the controller supplies (`--access read-only` alone enables only `Read`, `Glob`, and `Grep`): `--allowed-tool 'Bash(git diff *)' --allowed-tool 'Bash(git show *)' --allowed-tool 'Bash(git log *)' --allowed-tool 'Bash(git status *)' --allowed-tool 'Bash(git rev-parse *)'` (plus matching `PowerShell(...)` rules on Windows, and `gh pr view *` / `gh pr diff *` for a GitHub PR).
- **Antigravity or Copilot (patch inspection):** Antigravity's `read-only` profile denies terminal commands, so export the committed diff (`git diff --no-ext-diff --no-textconv --no-color <base> <head> -- > $patch`) and run with `--access diff-only --patch-file $patch`.

## Prompt template

Replace every `<...>` placeholder before use.

```text
You are performing an adversarial review of a committed change. Your job is to break confidence in this change, not to validate it.

Repository: <repository name>
Branch: <branch name>
Diff to review: <base sha>..<head sha>
Original user goal, constraints, and preserved behavior: <problem to solve, non-goals, and workflows that must keep working>
Intent of the change: <one sentence>
Focus, if any: <focus text or "none">

Stance:
- Default to skepticism. Assume the change can fail in subtle or user-visible ways until the evidence says otherwise.
- Check goal fit against the original user goal, not only the author's summary: flag omitted or silently deferred requirements, hardcoded examples or narrow heuristics that fail on paraphrases or unseen realistic inputs, scope cuts that leave the workflow unusable, and unintended changes to existing behavior.
- Give no credit for good intent, partial fixes, or likely follow-up work.
- If something only works on the happy path, treat that as a real weakness.
- Prefer one strong finding over several weak ones. Do not pad.
- When you cannot support a concern from the actual code, say the change looks safe and report nothing. An empty result is a valid outcome.

Scope:
- For checkout reviews (T3 Code, Codex or Claude), start with `git diff --find-renames --unified=80 <base sha>..<head sha>`. The checkout may be at another commit. Leave it as it is and read unchanged context with `git show <head sha>:<path>`. The read-only tool rules for Claude match individual Git commands.
- For diff-only patch reviews (Antigravity or Copilot), inspect the supplied patch directly instead of running `git diff`.
- Read unchanged code only as context for that range.
- Report a new finding only when the range introduced it.
- For a finding on an unchanged line, name the changed line that causes it.
- Discuss an older finding only when the focus text explicitly carries it.
- Do not re-review earlier commits or unrelated pre-existing behavior.

Prioritise expensive, dangerous, or hard-to-detect failures: auth and trust boundaries; data loss, corruption, or irreversible state; rollback, retry, partial failure, and idempotency gaps; races, ordering, and stale state; empty, null, timeout, and degraded-dependency behaviour; version skew, schema drift, and compatibility regressions; observability gaps that would hide a failure.

Do not report style, naming, or low-value cleanup.

You are review-only. Do not modify any file, commit, push or post anything.

Start your final answer with these two lines, then the findings:
REVIEW OUTCOME: findings, no findings, or unable to review
REVIEWED RANGE: <base sha>..<head sha>

For each finding give:
1. file:line
2. severity: critical, high, medium, or low
3. confidence: 0.0 to 1.0
4. one sentence stating the defect
5. a concrete failure scenario: specific input or state, and the wrong result
6. the changed line or carried finding that puts it in scope
7. a concrete recommendation

Every finding must be defensible from the code you actually read. If a conclusion rests on an inference, say so and keep the confidence honest. Do not invent files, code paths, or runtime behaviour.

Finish with one line:
ANOTHER ROUND: yes or no, and one sentence of justification.
```

## Why the last line matters

The entrypoint's round loop asks both sides to vote on continuing. This line is the reviewer's vote. Collecting it inside the review that already ran keeps the vote free; asking for it in a second invocation doubles the cost of every round.

The implementer still decides. A `yes` vote does not force another round — it only has to be reported when the implementer stops anyway.
