---
name: modernize-pr
description: Refresh or rebase a stale pull or merge request against its current base branch by auditing base-branch drift for conceptual conflicts, choosing MODERNIZE, REWORK, or CLOSE before pushing, verifying intent with git range-diff and focused checks, and updating the branch safely. Use when asked to rebase, refresh, bring up to date, or modernize an old PR or MR. Do not use for taking over another contributor's or agent's PR or thread (use take-over-work), post-merge branch cleanup (use closeout-merged-pr), upgrading repository dependencies or legacy codebases, or ordinary active feature development.
---

# Modernize PR

Modernize the idea, not just the branch. A clean mechanical rebase does not prove an old pull or merge request still fits the base branch.

## Authority and guardrails

- Read the active repository's instructions and discover its branch, rebase/merge, validation, and hosting conventions at runtime. Higher-precedence user and repository rules override this workflow (for example, if a repository forbids force-pushing or requires merging the base branch instead of rebasing).
- A request to modernize or rebase an owned PR/MR authorizes updating its branch against the verified pre-rebase head SHA (`--force-with-lease=refs/heads/<head-branch>:<pre-rebase-sha>` when rebasing is permitted, or merging the base branch when repository policy forbids history rewrites). When invoked from `take-over-work` for a replacement PR/MR, apply the drift audit, rebase, and `git range-diff` to the new replacement task branch only; never push to the original PR/MR's branch without explicit authorization.
- Never merge, close, retarget, or post unasked PR/MR comments without authorization.
- Use a disposable Git worktree whenever the active checkout is dirty, in use, or on another task. Never reset, stash, overwrite, or absorb unrelated local work.

## Check intent and base-branch drift

1. **Fetch and record exact SHAs.** Resolve `<base-remote>` (the PR/MR's target repository) and `<head-remote>` (the PR/MR's head repository from `headRepositoryOwner`/`headRepository`, identical to `<base-remote>` for same-repo PRs). Fetch both remotes (`git fetch <base-remote>` and, when distinct, `git fetch <head-remote>`), identify `<base-branch>` and `<head-branch>`, and record both exact SHAs (`<base-sha>` on `<base-remote>/<base-branch>` and `<pre-rebase-sha>` on `<head-remote>/<head-branch>`) plus the merge base (`git merge-base <base-remote>/<base-branch> <pre-rebase-sha>`).
2. **Read the PR/MR in full.** Inspect the PR/MR goal, existing reviews, open threads, and full diff (`git diff <merge-base>..<pre-rebase-sha>`).
3. **Audit base-branch changes since divergence.** Inspect commits and merged or open PRs/MRs on the base branch since `<merge-base>` (`git log --oneline <merge-base>..<base-remote>/<base-branch>`) for conceptual conflicts:
   - Was the problem already solved, superseded, or made obsolete?
   - Did APIs, types, schemas, contracts, or ownership boundaries change?
   - Was the touched code deleted, moved, or intentionally simplified?
   - Would landing this PR/MR restore removed behavior or create two competing ways to do the same thing?

## Choose a disposition before pushing

Select one disposition from the live evidence before mutating the remote branch:

- **MODERNIZE:** The goal and design still fit the current base branch.
  1. Start from the exact fetched `<pre-rebase-sha>` in a clean worktree (for example, `git worktree add -b <tmp-branch> <worktree-path> <pre-rebase-sha>`, or verify `git rev-parse HEAD` equals `<pre-rebase-sha>` before rebasing) rather than rebasing a potentially stale local branch. Rebase onto `<base-remote>/<base-branch>` (or merge `<base-remote>/<base-branch>` if repository policy forbids rebasing), resolving conflicts to preserve both the PR's intent and newer base invariants. Reassess immediately if a conflict exposes an architecture clash.
  2. Verify preserved intent and diff hygiene with `git range-diff <merge-base>..<pre-rebase-sha> <base-remote>/<base-branch>..HEAD` and a final `git diff <base-remote>/<base-branch>..HEAD`.
  3. Run focused validation required by the repository for the touched area.
  4. Push to `<head-remote>` only when `refs/heads/<head-branch>` still matches `<pre-rebase-sha>`:
     ```powershell
     git push <head-remote> HEAD:refs/heads/<head-branch> --force-with-lease=refs/heads/<head-branch>:<pre-rebase-sha>
     ```
     On lease failure, stop and recheck what moved on `<head-remote>` before acting.
- **REWORK:** The goal still holds, but a mechanical rebase preserves the wrong design against the current base. Explain the smallest credible rewrite and stop before pushing unless rework was authorized.
- **CLOSE:** The PR/MR is superseded, obsolete, or no longer worth landing. Cite the concrete commits, PRs/MRs, or code evidence and stop; do not rebase or close without authorization.

## Report the result

Lead with `MODERNIZE`, `REWORK`, or `CLOSE` and the concise reason. Include:

- clickable PR/MR link and exact before/after head SHAs (or unchanged head SHA when stopping);
- meaningful base-branch changes or conceptual conflicts found since divergence;
- rebase/merge, `git range-diff`, push, and focused validation results (noting what was skipped or remains unverified); and
- any remaining decision or blocker.

## Compatibility

Use with Codex, Claude Code, GitHub Copilot, or Antigravity using Git and whichever hosting CLI or integration (`gh`, `glab`, or MCP) is configured for the active repository.

This workflow adapts the tstack `modernize` skill under the MIT License; see [tstack-license.md](references/tstack-license.md).
