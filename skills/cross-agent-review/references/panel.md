# Selecting and recovering reviewers

Use the implementing model regardless of client. The first column after it is the default reviewer. Fill left to right, adding one seat in round four if fewer than three were requested.

| Author | A | B | C |
| --- | --- | --- | --- |
| GPT-6.3 Astra | Opus 5.5 | Gemini 4 Neon | GPT-6.2 Sol |
| GPT-6.2 Sol | Opus 5.5 | Gemini 4 Neon | GPT-6.3 Astra |
| Claude Opus 5.5 | GPT-6.3 Astra | Gemini 4 Neon | Sonnet 5.5 |
| Claude Sonnet 5.5 | GPT-6.3 Astra | Gemini 4 Neon | Opus 5.5 |
| Claude Fable 5.2 | GPT-6.3 Astra | Gemini 4 Neon | Opus 5.5 |
| Gemini 4 | Opus 5.5 | GPT-6.3 Astra | GPT-6.2 Sol |

Use lowercase short names, e.g. `--count 2 --models auto,sol`. A named model is preferred. Prefix a required model with `!` (quote the argument), e.g. `--models '!opus,neon'`. Only a different family can hold A. Different clients and reasoning levels do not create different models. Prefer medium, high for an added reviewer when supported. The Codex companion uses its own effort setting.

## Transports

Use the [reviewer stance](reviewer-stance.md) to check repair coverage. After a scope reset the first round reviews from the last reviewed head, preserving focus and carried issues. For an unspecified Gemini 4 variant, exclude all Gemini models. Use `neon`, `carbon` or `hydrogen` when the exact author is known.

All reviewers receive repository content. Use `--primary claude` or `--primary codex` to select the client for seat A. For Gemini authors `--primary opus-or-codex` starts with native Opus and switches to Codex on access or quota failure, or after one retry for other failures.

- Claude Code uses PowerShell 7, the installed claude-runner and gh. It requires an open GitHub PR. Codex uses the installed Claude Code Codex companion in branch mode with a pinned model. Both run in the clean checkout.
- Antigravity (agy) and GitHub Copilot (copilot) use their configured tool settings in fresh temporary directories. The panel sends intent, carried evidence and the committed text diff over stdin. The diff is a JSON field followed by a separate range marker. Antigravity checks group quota before starting.
- Pass `--pr` on GitHub and fetch the target first. The controller checks the PR and local heads around the round. For a branch without a PR, use the merge base with origin/HEAD and skip the native Claude PR route. Check any other host's gates separately.

## Failures and handoff

The panel reports patch size and empty diff issues in `skippedDiff` for the affected seat. A text diff shows binary changes by filename. Include any resulting gaps in the coverage summary.

Inspect `status` for attempts, actual model when reported (null means unknown), reasons and degraded seats. Prefer Claude Code → Antigravity → Copilot for Claude, Codex → Copilot for GPT and Antigravity → Copilot for Gemini. Then try eligible distinct alternatives within three attempts per seat per round. Opus prefers Sonnet then Fable, Astra prefers Sol then Astra 6.2, Neon prefers Carbon then Hydrogen. Keep a working substitute. Access or exhausted quota disables that route or quota group for this cycle. Retry a transient failure once, honoring a bounded Retry-After up to 30 seconds. Never retry a hard denial. A missing required seat leaves the round incomplete. Preserve the error, do independent work, report the unmet gate and the specific recovery needed.

The controller saves private branch state in the Git common directory. A single writer lock protects concurrent worktrees. After interruption verify the PID and any child jobs have stopped before removing only the stale lock named by the error. Resume with identical intent. Attempts already launched remain charged. Only after independently verifying renewed access use `restore --pool <disabled entry from status> --evidence <reason>` to unblock a provider within the remaining budget. Use the PR record when handing off across clones, never start over to evade a limit.

Summarize every seat and each distinct finding, including disagreements, resolved issues, reasons for stopping and missing coverage. The implementer adjudicates on evidence. Do not copy raw diagnostic logs to the PR.
