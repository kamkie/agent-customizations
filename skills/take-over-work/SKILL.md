---
name: take-over-work
description: Take over an existing pull or merge request, branch, or agent handoff to finish its goal while preserving contributor authorship and co-author credit, re-evaluating the design, and independently verifying behavior. Use when asked to take over, rescue, or replace someone else's or another agent's PR, MR, branch, or stalled thread. Do not use for refreshing your own stale PR without a takeover (use modernize-pr), post-merge branch cleanup (use closeout-merged-pr), resuming a single interrupted headless CLI session, or running a multi-unit campaign (use orchestrate-work-campaigns).
---

# Take Over Work

Take full responsibility for finishing the original goal while preserving the original contributors' credit. Never defend a flawed implementation merely because another contributor or agent already built it.

## Authority and guardrails

- Read the active repository's instructions and discover its branch naming, delivery, review, and hosting contracts at runtime.
- Do not overwrite unrelated work or mutate the original PR/MR or branch without authorization.
- For a replacement PR/MR, fetch the exact source head SHA (`<source-head-sha>`) from the PR/MR's head repository or host PR ref (for example, `refs/pull/<number>/head` when the source lives on a fork) and import those commits onto a new task branch anchored at `<source-head-sha>` (never from a stale local branch), then add your fixes in separate commits. Honor an explicitly requested in-place or stacked continuation instead.
- Merge or close the original PR/MR only when authorized (for a landed same-repo replacement PR/MR, follow `closeout-merged-pr` once full coverage and no active dependents are verified).

## Workflow

1. **Inspect the source state directly.** Read the source PR/MR, branch, or handoff thread, including review findings, CI failures, and the user's later corrections. Resolve the handoff to the actual repository code, current remote head SHA, and any uncommitted local work. Treat the handoff narrative as context, not proof.
2. **Preserve contributor authorship and credit.**
   - Keep original Git commit authorship and existing `Co-Authored-By:` trailers when importing commits onto a continuation or replacement branch.
   - Credit the original human contributors in the replacement PR/MR description and link the original PR/MR when one exists.
   - If the change will be squashed, preserve verified human author/co-author identities in the squash commit message as well (never guess email addresses). Model or agent attribution does not substitute for human contributor credit.
3. **Update against the current base and simplify.**
   - When the inherited branch has drifted behind its target base or may have conceptual conflicts with recent architecture changes, apply `modernize-pr`'s base-branch drift audit, disposition check (`MODERNIZE` / `REWORK` / `CLOSE`), and `git range-diff` verification to the **new replacement task branch** only—never push to the original PR/MR's head branch unless an in-place continuation was explicitly authorized.
   - Rework what is necessary to achieve the original goal, not unrelated features. Simplify the implementation without dropping intended behavior or public surfaces.
   - Recheck the source PR/MR before finalizing: it may have received new commits or review feedback while you were working.
4. **Verify independently.** Independently reproduce the original failure and validate realistic end-to-end workflows under repository rules. Passing mocked tests alone does not prove the real behavior works. Explicitly state anything that remains unverified.
5. **Deliver through the repository workflow.** Follow the repository's normal validation, draft/ready PR/MR, CI, and review gates rather than stopping at branch or PR creation.

## Report the handoff

Report concisely:

- what you inherited (source PR/MR, branch, or thread and exact starting head SHA);
- what you kept, reworked, or simplified and why;
- how you independently verified the goal and what remains unverified;
- how contributor authorship and credit were preserved (and links between replacement and original PR/MR); and
- any remaining decision, blocker, or unauthorized action (such as closing an unowned original PR).

## Compatibility

Use with Codex, Claude Code, GitHub Copilot, or Antigravity using Git and whichever hosting CLI or integration (`gh`, `glab`, or MCP) is configured for the active repository.

This workflow adapts the tstack `takeover` skill under the MIT License; see [tstack-license.md](references/tstack-license.md).
