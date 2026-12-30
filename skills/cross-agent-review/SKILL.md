---
name: cross-agent-review
description: Have the opposite agent engine attack a committed change, then triage every finding, fix it in credited commits, and re-review the repair range. Use when Claude should be reviewed by Codex, Codex by Claude, or Copilot or Antigravity by the opposite model family before handoff, and when review findings must be triaged and fixed rather than only reported. Do not use for same-engine review, security-only audits, rescuing a blocked implementation, or reviewing uncommitted work.
---

# Cross-agent review

Reviewers work independently, never edit files and never approve the change wholesale. The implementer resolves each distinct finding on evidence.

## Choose the route

Choose before the first round and keep the route for the whole cycle. Reviewer selection, triage, repairs and round limits are the same on both.

- **T3 Code** when its `delegate_task` tool can run a model from another family and the repository's gates accept an independent review recorded on the PR. The user can open the reviewer's thread.
- **Controller** when the repository requires the installed panel, a pinned local client or the panel's recorded state, when the review must be published through the GitHub App, or when an untrusted change needs a reviewer that is technically unable to write. Use it also when T3 Code has no suitable reviewer.

The controller cannot import a T3 Code review. Its `status`, `record` and `publish` commands do not know about one, so never present it as a controller round or edit the controller's state to add it. If neither route can run another family, keep the draft open and report the missing review.

## Run a T3 Code round

1. Commit and push the work, open the required draft and note the full base and head SHAs. Pick the reviewer from the [selection table](references/panel.md).
2. Write the brief from the [reviewer template](references/reviewer-stance.md#prompt-template). It carries the user's goal, the SHAs, the intent and any open findings.
3. Start one `delegate_task` per reviewer with `role: "review"`, `isolation: "worktree"`, the chosen model and the whole brief as its task. Use a new task for every round. Follow the returned instructions for its result.
4. Count the review only if its opening lines give the outcome and the exact range, and T3 Code shows that the requested model ran. T3 Code does not enforce read-only access, so also confirm that your branch, its remote head and your worktree are unchanged.
5. Record on the PR the round number, range, reviewer model, thread link, outcome, `ANOTHER ROUND` vote and, after triage, each finding's disposition. This record replaces the controller's state. Read it before you start another round.

Later rounds cover the last reviewed head through the current head, plus open findings. The limits below apply: one more reviewer after three completed rounds, and a stop after five.

If a reviewer fails, retry a transient failure once, then try another suitable T3 Code model. Move to the controller only when none is left. First make sure the T3 Code task has ended, using `task_cancel` if needed. Then pass the open findings in `--focus` and the rounds that remain of the five as `--max-rounds`, because the controller starts counting at one. If a T3 Code round was completed, also pass `--base <last reviewed head>` to the first controller round, so that it covers only the later commits. Without a completed round, leave `--base` as usual.

Keep the extra reviewer on schedule after a move. Before each controller round, count the completed rounds on both routes. Once three are complete, pass `--count` as one more than originally requested, up to three. From its own fourth round on, the controller adds that reviewer itself, so pass the original number there.

## Run a controller round

The runtime notes at the end of this skill apply to this route.

When the target uses a GitHub App author, [open the draft and later mark it Ready](references/github-review.md#author-a-pull-request) with `scripts/github-pr.mjs`.

Read the repository instructions. Use the actual implementing model, independent of its host. Commit in-scope work on a clean topic branch, fetch the target and open the required draft. Run the installed Node 20+ controller from the author checkout. Set `$panel` to this skill's `scripts/review-panel.mjs`. Write the original user goal, explicit constraints/non-goals, preserved behavior, and change summary to a unique private file outside the checkout. For example, for GPT-6.3 Astra on a GitHub PR:

```powershell
node $panel status
node $panel review --author astra --pr $number --focus $intentFile
# Optional: persist finding ledger or close/stall state between rounds
node $panel record --file $decisionFile
# Only when the repair needs review, after committing and pushing it
node $panel review --focus $repairFile
```

- Start with **one** other model family. Honor a user request for two or three independent reviewers from round 1 with `--count 2` or `--count 3`, or adjust `--count`, `--models`, or `--primary` on a later round. **After three completed rounds**, automatically add one reviewer for rounds 4–5, up to three. Every seat sees the same range. Later rounds, including a new seat, cover only the last reviewed head through current HEAD and carried findings. Include each repair and its evidence in the new focus file. A late new issue needs a causal line in the range. Discard invalid coverage.
- Use `astra`, `sol`, `opus`, `sonnet`, `fable` or `gemini` as author. See [model selection and recovery](references/panel.md) for model targeting, explicit preferences, compulsory routes, transport requirements and failures. Inspect `node $panel plan --author astra --round 4` without launching any reviewer. Keep repository-required primary models and routes pinned. An unavailable optional reviewer degrades coverage. Report it, proceed with the successful primary while making progress and never count an unavailable required reviewer as success.
- Use the target's long-running mode below. Stream logs, verify startup within three minutes, follow any existing equivalent job and investigate stalls. If the job manager fails, stream the attached process to a private log. Read each verdict from stderr or the JSON report. A failed launch does not count. Record absent votes as absent. The controller loads the installed `agent-delegation` runtime outside the checkout. It sends read-only assignments to Claude and Codex and diff-only assignments to Antigravity and Copilot.
- Calling `record` between rounds is optional when you commit a new repair before the next `review` (the controller advances from triage automatically on a new HEAD and reviews the full branch range while still honoring the round ceiling). Use `record --file $decisionFile` when carrying structured finding IDs across incremental repair-only ranges (for example `{"head":"<reviewed SHA>","progress":"continue","findings":[{"id":"F1","status":"repaired","evidence":"<cause, repair SHA and check>"}]}`), or `record --progress close|stalled` for a quick transition without a temp file. When using a file, include each distinct finding once, retain carried IDs and explain rejections; use `open` or `repaired` to carry an issue and `resolved` or `rejected` to close it. Missing answers do not resolve findings. Remove only your own input files after use.
- Use `close` when every finding and later commit has a sufficient disposition. Use `continue` for required repair review with a new fix or evidence. Use `stalled` when the same issue persists without new evidence or a viable different repair, especially after expansion or when the extra reviewer is unavailable. Stop the automatic loop on a stall or after **five completed rounds**, even for new findings. Do not launch round six on your own; run additional rounds only when the user explicitly authorizes a higher ceiling with `--max-rounds <n>`. Finish independent work, keep unmet gates in draft, report the blocker and recommend a concrete change of strategy. A limit never waives a review.
- Resume from `status` on the same branch. Repairs, retries, session changes and side questions never reset the cycle. Only a genuinely new user requirement starts a new cycle. Pass `--new-requirement <unique-id>` with the changed head and new intent. Restart at the initial count, retain open findings and prior evidence.

## Then judge

The script cannot do this part. The rules below cover an ordinary round. The review owner decides whether more detail is needed. Read [the detailed round loop](references/round-loop.md) only for later-round scope adjudication, unresolved-finding carry-forward, disagreement or escalation, post-review-commit recovery, or the full report contract. Do not load it for a clean review or a routine finding resolved in the same round.

- Classify every finding yourself as confirmed, plausible, false positive, or out of scope. Never "fix" a false positive.
- Never fix an out-of-scope finding in this change, carry it forward, or count it toward another round. When checking its scope showed a real defect that predates the change, list it in the review report as pre-existing, with its location and failure scenario; it does not block the change. Drop an out-of-scope finding you did not verify.
- Fix the kind of defect, not only the reported line. Before repairing a confirmed finding, search the code this change added or modified for other occurrences of the same kind of defect and repair them in that finding's commit; name the kind and the places searched in its disposition. Leave code the change did not touch alone. When a later round returns two or more confirmed findings, or one of a kind an earlier round already reported, the repairs may not be converging: look for what those findings share. When they share a cause, repair that cause or change the approach instead of patching each one, and record what changed; that repair may cover those findings in one commit.
- Commit one fix per finding, crediting the reviewing engine with the trailer the repository defines, or `Co-Authored-By: Codex <noreply@openai.com>` / `Co-Authored-By: Claude <noreply@anthropic.com>`.
- Account for the repository's required validation before closing the round. Reuse recorded results whose inputs and validity conditions still match. Read an existing review/test record before reporting it missing or launching a duplicate. A read-only reviewer need not rerun the author's successful tests.
- For an ownership/portability objection, cite the owning contract. Passing behavior tests does not prove the rule belongs in a global or public source.
- **Decide by the repair's effect.** Require another scoped review when changes since the last reviewed head alter behavior or introduce meaningful risk. Instruction changes that alter agent decisions count as behavior changes. Formatting, nonsemantic wording, and tests that only strengthen checks of an unchanged contract may close with targeted validation and a recorded reason. A repair of a finding that round 2 or a later round reported also closes with targeted validation and a recorded disposition, never described as reviewed, when the reviewer rated that finding low or medium, the repair applies the reviewer's own recommendation, and the diff stays confined to the finding's scope (the lines the finding names and other occurrences of the same kind) without changing unrelated behavior. A repair of a critical, high, or unrated finding, or one that takes another approach or reaches further, still needs a scoped review. Evaluate the complete repair range; a small diff or low-severity label alone does not establish that it is behavior-neutral.
- Close an unsupported finding with concrete reasoning and evidence. Reviewer agreement is not required, and rejection alone triggers neither another round nor escalation. Keep credible unresolved defects and formal blocking reviews visible.
- Apply these criteria within the round limits above. Continue authorized work without a round-count approval prompt.
- Before handoff, account for every commit after the last reviewed head: reviewed in a later range, inspected as behavior-neutral with targeted validation, closed as a low- or medium-finding repair under the rule above, or, for a validated repair whose further review the user declined, closed by documented disposition. Never describe an unreviewed commit as reviewed. Unclassified commits, and material changes that are not repairs or fall outside those dispositions, block review completion; repository readiness gates still apply.

When recording review evidence on a PR or MR, the delivery owner uses `publish-pr-evidence` for the detailed report. Carry every round's range, findings and dispositions into the current report. Use `compare-code` when a focused repair diff helps explain a finding.

On GitHub PRs configured in `~/.cross-agent-review/github.json`, the delivery owner also [publishes a native App review](references/github-review.md) after triage. On the App's own PRs, report panel results with `COMMENT` and leave approval to the owner.

On other authors' PRs use `REQUEST_CHANGES` for blockers headed to another review round and `APPROVE` for a closed, cleared review of the current commit. Check live App reviews before choosing targeted validation. With an outstanding App change request, include even a small repair in a scoped round within budget so the App can approve the repaired head. Use `COMMENT` for information or for targeted validation when the App has no outstanding request.

For GitLab merge requests pass `--mr <number>`; for stacked PRs, release branches, or bare branches pass `--base <ref>` when the merge base should not come from the PR/MR target or `origin/HEAD`.
