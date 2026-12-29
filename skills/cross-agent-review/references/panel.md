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

Use lowercase short names, e.g. `--count 2 --models auto,sol`. A named model is preferred. Prefix a required model with `!` (quote the argument), e.g. `--models '!opus,neon'`. Only a different family can hold A. Different clients and reasoning levels do not create different models. Prefer medium, high for an added reviewer when supported. Codex uses the effort from its own config.

## Transports

Use the [reviewer stance](reviewer-stance.md) to check repair coverage. After a scope reset the first round reviews from the last reviewed head, preserving focus and carried issues. For an unspecified Gemini 4 variant, exclude all Gemini models. Use `neon`, `carbon` or `hydrogen` when the exact author is known. Target the latest release of the selected model line where the transport supports unversioned aliases (`opus`, `sonnet`, `fable` on Claude Code); verification matches the model line rather than rejecting newer or dated revisions.

Use `--primary claude` or `--primary codex` to pin seat A exclusively to that client (no fallback route). For a required model pin both model and client. For Gemini authors `--primary opus-or-codex` confines seat A to native Opus and falls back only to Codex on access or quota failure, or after one retry for other failures.

- Claude Code uses the installed `claude-runner` through PowerShell 7 when available, and otherwise invokes `claude -p` directly in non-interactive read-only mode. Every round runs a prompt-driven read-only review over the resolved `base..head` range with the focus file, goal-fit criteria, and vote request, verifying the remote PR head when `--pr` is supplied and omitting `gh` on `--mr` or bare branches. Codex runs the installed `codex-app-review` script through Node in a read-only sandbox, on a saved thread that Codex Desktop lists under the repository as `review-pr-<number>`. Both run in the clean checkout.
- Claude Code reviews set `CLAUDE_CODE_ENTRYPOINT=cross-agent-review` so Claude Desktop can list them under the repository as `review-pr-<number>`. Desktop hides the `claude -p` default, `sdk-cli`. Desktop must use the same Claude config directory as the review. This relies on undocumented Desktop behavior. If reviews stop appearing, open one from the repository with `claude --resume <id>`, using the printed session ID and `CLAUDE_CONFIG_DIR` set to the printed config directory (the parent of `native sessions` in runner output). Resuming does not restore permissions, so to continue the review also pass `--permission-mode dontAsk` and the original `--allowedTools` rules.
- Antigravity (agy) and GitHub Copilot (copilot) use fresh temporary directories, receive only intent, carried evidence and the committed text diff as a JSON field followed by a separate range marker over stdin, and must echo the range marker. Antigravity uses sandboxed plan mode and checks group quota before starting. Copilot disables tool access. For the GitHub Copilot app, its temporary directory is an empty Git repository carrying only the GitHub URL of the PR, or of `origin` without `--pr`, so the app lists the review as `review-pr-<number>` when that GitHub repository is one of its projects. The Antigravity app keeps CLI conversations out of its sidebar and offers them only in `@` search. The diff transport rejects patches above 1 MiB.
- Pass `--pr` on GitHub or `--mr` on GitLab and fetch the target branch first; stacked PRs and non-default base branches resolve their merge base from the PR/MR target branch or an explicit `--base <ref>`. Without `--pr`/`--mr`, the controller uses `--base <ref>` or `origin/HEAD`. Check any other host's gates separately.

## Failures and handoff

The panel reports patch size and empty diff issues in `skippedDiff` for the affected seat. A text diff shows binary changes by filename, and diff-only seats (`agy`, `copilot`) cannot inspect code outside the patch. Include any resulting gaps in the coverage summary.

Inspect `status` for attempts, actual model when reported (null means unknown), reasons and degraded seats. Prefer Claude Code → Antigravity → Copilot for Claude, Codex → Copilot for GPT and Antigravity → Copilot for Gemini. Then try eligible distinct alternatives within three attempts per seat per round. Opus prefers Sonnet then Fable, Astra prefers Sol then Astra 6.2, Neon prefers Carbon then Hydrogen. Keep a working substitute. Access or exhausted quota disables that route or quota group for this cycle. Retry a transient failure once, honoring a bounded Retry-After up to 30 seconds. Never retry a hard denial. A missing required seat leaves the round incomplete. Preserve the error, do independent work, report the unmet gate and the specific recovery needed.

The controller saves private branch state in the Git common directory. A single writer lock protects concurrent worktrees. After interruption verify the PID and any child jobs have stopped before removing only the stale lock named by the error. Resume with identical intent. Attempts already launched remain charged. When access is back, run `restore --pool <disabled entry from status|all>` (optional `--evidence <reason>`) to unblock a provider within the remaining budget. Use the PR record when handing off across clones, never start over to evade a limit.

Summarize every seat and each distinct finding, including disagreements, resolved issues, reasons for stopping and missing coverage. The implementer adjudicates on evidence. Do not copy raw diagnostic logs to the PR.
