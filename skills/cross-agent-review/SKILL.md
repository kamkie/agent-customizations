---
name: cross-agent-review
description: Have the opposite agent engine attack a committed change, then triage every finding, fix it in credited commits, and re-review in bounded rounds. Use when Claude should be reviewed by Codex, Codex by Claude, or Copilot or Antigravity by the opposite model family before handoff, and when review findings must be triaged and fixed rather than only reported. Do not use for same-engine review, security-only audits, rescuing a blocked implementation, or reviewing uncommitted work.
---

# Cross-agent review

One engine implements, the opposite engine attacks, the implementer decides. The reviewer never edits files. The implementer owns evidence-based triage; independent review supplies findings.

This skill owns the loop, not the reviewer: each direction delegates to the runtime that already exists for it.

## Before the first round

1. Read the active repository's `AGENTS.md`, `CLAUDE.md`, or equivalent checked-in instructions. Repository policy outranks this skill and owns validation commands, branch naming, commit trailers, and pull-request gates.
2. If `HEAD` is on the default branch, create an agent-owned branch first, using the naming convention that repository defines. Do not invent a prefix.
3. Commit everything in scope. The script refuses a dirty tree.

## Run a round

Write the focus file, then run one round. Resolve `$skill` to this file's directory.

```powershell
$focusPath = Join-Path ([IO.Path]::GetTempPath()) ('review-focus-' + [guid]::NewGuid().ToString('N') + '.md')
@(
    '<describe the requested behavior and changed scope>',
    'Finish with ANOTHER ROUND: yes or no and one sentence explaining why.'
) -join [Environment]::NewLine | Set-Content -LiteralPath $focusPath -Encoding utf8

pwsh -NoProfile -File "$skill/scripts/Invoke-CrossAgentReview.ps1" `
    -Direction <to-codex|to-claude> -FocusFile $focusPath
```

```bash
focus_file=$(mktemp "${TMPDIR:-/tmp}/review-focus.XXXXXXXX.md")
printf '%s\n' '<describe the requested behavior and changed scope>' \
    'Finish with ANOTHER ROUND: yes or no and one sentence explaining why.' > "$focus_file"
bash "$skill/scripts/invoke-cross-agent-review.sh" \
    --direction <to-codex|to-claude> --focus-file "$focus_file"
```

Replace the explicit description and direction placeholders before invoking. For each later round, include every still-unresolved finding and its current disposition in that round's focus file before invoking the reviewer, name the findings the range repairs, and ask only for a resolved or still-open answer on each of them and whether the range itself introduces a defect. Triage a still-open answer like any other finding. A repaired finding the reviewer gives no answer on is unanswered, not resolved; record it that way. The snippets create a new file each time they run; carry findings into the new file explicitly. Remove that exact file after the round ends; never use a cleanup glob that can match another task's review input.

- `-Direction`/`--direction`: choose the opposite engine (`to-codex` or `to-claude`) as specified for the active target below.
- A round takes minutes and outlives a short tool call. Use the active target's long-running execution mode below so the reviewer is not killed when a turn ends while waiting. Read the verdict and result JSON from the log as soon as they appear rather than waiting only for the process to exit. If `managed-jobs` reports an equivalent job already starting or running, wait on that job instead of launching another reviewer; if `managed-jobs` cannot start the round for another reason, run the round attached with its whole output streamed to a log file, never through a filter that buffers it. Within three minutes, confirm from that log that the reviewer started (`[codex] Thread ready` or the Claude equivalent); if it has not, stop the round and diagnose the reviewer runtime instead of waiting.
- Omit the base in round 1. In every later round pass `-Base`/`--base` with the exact head the previous round reviewed.
- `to-claude` requires an open pull request. Round 1 uses Claude's built-in PR review, which cannot receive the focus file or vote request; record no vote. Missing reviewer agreement does not reopen an evidence-backed rejection. Later rounds use a read-only prompt restricted to `base..HEAD`, and the focus file carries unresolved findings into that range review.
- In a later round, a new finding outside `base..HEAD` is out of scope unless the reviewer names the changed line in that range that causes it. If the reviewer substantially ignores the range, the round failed and consumes no budget.
- Keep the focus file outside the repository.

The script pins the range, verifies the reviewed head on both sides of the invocation, and fails the round if the reviewer exits nonzero or the head moved. A failed round is not a review; do not count it.

Reviewer output goes to **stderr**; stdout is exactly one JSON object with the `base`, `head`, `scope`, and `pullRequest` actually reviewed. When a round vote is absent or unparseable, record no vote rather than inferring one from the verdict.

## Then judge

The script cannot do this part. The rules below cover an ordinary round. The review owner decides whether more detail is needed. Read [the detailed round loop](references/round-loop.md) only for later-round scope adjudication, unresolved-finding carry-forward, disagreement or escalation, post-review-commit recovery, or the full report contract. Do not load it for a clean review or a routine finding resolved in the same round.

- Classify every finding yourself as confirmed, plausible, false positive, or out of scope. Never "fix" a false positive.
- Never fix an out-of-scope finding in this change, carry it forward, or count it toward another round. When checking its scope showed a real defect that predates the change, list it in the review report as pre-existing, with its location and failure scenario; it does not block the change. Drop an out-of-scope finding you did not verify.
- Fix the kind of defect, not only the reported line. Before repairing a confirmed finding, search the code this change added or modified for other occurrences of the same kind of defect and repair them in that finding's commit; name the kind and the places searched in its disposition. Leave code the change did not touch alone. When a later round returns two or more confirmed findings, or one of a kind an earlier round already reported, the repairs may not be converging: look for what those findings share. When they share a cause, repair that cause or change the approach instead of patching each one, and record what changed; that repair may cover those findings in one commit.
- Commit one fix per finding, crediting the reviewing engine with the trailer the repository defines, or `Co-Authored-By: Codex <noreply@openai.com>` / `Co-Authored-By: Claude <noreply@anthropic.com>`.
- Account for the repository's required validation before closing the round. Reuse recorded results whose inputs and validity conditions still match. Read an existing review/test record before reporting it missing or launching a duplicate. A read-only reviewer need not rerun the author's successful tests.
- For an ownership/portability objection, cite the owning contract. Passing behavior tests does not prove the rule belongs in a global or public source.
- **Decide by the repair's effect.** Require another scoped review when changes since the last reviewed head alter behavior or introduce meaningful risk. Instruction changes that alter agent decisions count as behavior changes. Formatting, nonsemantic wording, and tests that only strengthen checks of an unchanged contract may close with targeted validation and a recorded reason. A repair of a finding that round 2 or a later round reported also closes with targeted validation and a recorded disposition, never described as reviewed, when the reviewer rated that finding low or medium, the repair applies the reviewer's own recommendation, and the diff stays confined to the finding's scope (the lines the finding names and other occurrences of the same kind) without changing unrelated behavior. A repair of a critical, high, or unrated finding, or one that takes another approach or reaches further, still needs a scoped review. Evaluate the complete repair range; a small diff or low-severity label alone does not establish that it is behavior-neutral.
- Close an unsupported finding with concrete reasoning and evidence. Reviewer agreement is not required, and rejection alone triggers neither another round nor escalation. Keep credible unresolved defects and formal blocking reviews visible; escalate only when a user decision or more review authority is needed.
- The default budget is three successful, correctly scoped rounds. Each change the user makes or asks for, and each round the user requests, adds one round to the current budget. After the current budget is spent, it extends automatically up to a ceiling of six total rounds (or the current budget if user-added rounds already exceed six) while confirmed findings strictly decrease from the previous round and no repaired defect class (the same root cause, or the same specific rule broken again, as a finding repaired in any earlier round) repeats. Failed or scope-invalid runs consume nothing. Use rounds only for behavior or material risk changes; collect a reviewer vote when available and record the implementer's decision. Spend the remaining budget — including automatic converging rounds up to that ceiling — on required re-review without asking. Pause and ask the user once per block only when required re-review remains after the current budget and findings are no longer converging (confirmed count did not drop or a repaired defect class repeated), or when automatic extension reaches the six-round ceiling; name the unreviewed range, what the last round found, and whether findings are shrinking. Offer a block of up to three more rounds, or closing the repair by disposition. The six-round ceiling applies only to automatic extension: rounds in a user-granted block run to the end of that block without asking again even across round 6, each only while a repair still needs a scoped review under the rule above, and the outstanding review blocks completion until it runs or the user declines it. Besides the low- and medium-finding repairs above, only a repair whose further review the user declines closes with targeted validation and a recorded disposition, never described as reviewed. A confirmed open defect remains a blocker for the repository's Ready gate. No limit waives repository gates; do not offer "ready as is" as a substitute for required review.
- When the opposite engine is unauthenticated, out of quota, or still unavailable after one retry: unless repository policy requires that specific engine or keeps the change in draft, a non-Claude, non-OpenAI author whose Claude review is unavailable may fall back to `-Direction to-codex` (when its Codex plugin is installed) and record the fallback reason on the pull request; if the opposite engine—and any such Codex fallback—remains unavailable, stop and report the exact error(s) when repository policy requires that engine or keeps the change in draft, otherwise run the round as a fresh read-only session of the strongest available model outside that engine's family, prompted from [the reviewer stance](references/reviewer-stance.md), and record the substitute reviewer and the reason in the pull request.
- Before handoff, account for every commit after the last reviewed head: reviewed in a later range, inspected as behavior-neutral with targeted validation, closed as a low- or medium-finding repair under the rule above, or, for a validated repair whose further review the user declined, closed under the round limit. Never describe an unreviewed commit as reviewed. Unclassified commits, and material changes that are not repairs or fall outside those dispositions, block review completion; repository readiness gates still apply.

Reviewing a branch with no pull request is the uncommon path: build a read-only `-PromptFile` run from [the reviewer stance](references/reviewer-stance.md).
