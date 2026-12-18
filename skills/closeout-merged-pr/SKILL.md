---
name: closeout-merged-pr
description: Finish post-merge closeout for a merged or auto-merged pull or merge request by verifying the landed commit on the fetched target, fast-forwarding the clean reusable checkout, removing obsolete owned local and remote branches and worktrees with lease checks, pruning tracking refs, and closing verified-covered owned superseded PRs. Use when a PR or MR merges, auto-merge completes, or the user reports a merge. Do not use for merging an open PR, rebasing a stale PR (use modernize-pr), taking over an active PR (use take-over-work), closing out Jira tickets (use jira-closeout), or read-only repository inspections.
---

# Close Out Merged PR

Finish post-merge Git, worktree, remote-branch, and superseded-PR cleanup cleanly in the same turn that a merge, auto-merge, or user merge report is observed.

## Authority and preservation boundaries

- Read the active repository's instructions and hosting conventions at runtime. Higher-precedence user and repository rules override this workflow.
- Preserve dirty, divergent, ahead, active, unrelated, and unintegrated work. Never delete another contributor's branch, a user-owned dirty worktree, or any default, protected, absent, or still-used ref.
- Prior delivery authority covers deleting the merged source branch when it is task-owned or handed off to this task by another agent, and closing assigned or owned original PRs/MRs superseded by a landed same-repo replacement once full coverage and no active dependents are verified.
- Keep session working notes; remove only verified obsolete task-owned branches, worktrees, and scratch.
- If any cleanup step is blocked (for example, a user-owned dirty worktree or lease mismatch), finish all independent cleanup steps and keep only the blocked item in `Not done`.

## Post-merge closeout workflow

1. **Verify host merge and landed commit.**
   - Inspect the live PR/MR on the host (`gh pr view <number> --json state,mergedAt,mergeCommit,headRefName,headRefOid,headRepositoryOwner,headRepository,baseRefName` on GitHub, or the equivalent `glab` check on GitLab) to resolve both `<base-remote>` (the target repository) and `<head-remote>` (the PR/MR's head repository, identical to `<base-remote>` for same-repo PRs).
   - Fetch `<base-remote>` (`git fetch <base-remote>`) and prove the landed commit is reachable on `<base-remote>/<base-branch>` (for example, `git rev-parse <base-remote>/<base-branch>` and `git merge-base --is-ancestor <landed-sha> <base-remote>/<base-branch>`).
   - Include any earlier verified-merged branches or worktrees from the same task that still await cleanup.
2. **Restore the reusable checkout and fast-forward target.**
   - Switch any task-owned reusable checkout back to `<base-branch>` only when the checkout is clean.
   - Fast-forward local `<base-branch>` only when it is clean and not ahead or divergent:
     - When `git branch --show-current` is `<base-branch>` and `git status --porcelain` is empty, run `git merge --ff-only <base-remote>/<base-branch>`.
     - When `<base-branch>` is not checked out (for example, when working from a separate worktree or when the checkout could not switch cleanly), update the ref without switching via `git fetch <base-remote> <base-branch>:<base-branch>` (which refuses non-fast-forward updates). Never run `git merge --ff-only` while another branch is checked out, and preserve local commits if local `<base-branch>` is ahead or divergent.
   - Stop unneeded task-started jobs, watchers, tunnels, and schedules.
3. **Remove obsolete owned local worktrees and branches.**
   - Verify each candidate worktree and branch is task-owned or handed off to this task by another agent, unused by active tasks or open PRs/MRs, and clean.
   - Remove the task worktree (`git worktree remove <worktree-path>`) before deleting its local branch.
   - Delete the obsolete local branch: use `git branch -d <branch>` when commit ancestry matches; after a squash or rebase merge where `git branch -d` refuses only because commit ancestry differs, prove equivalent content integration onto `<base-remote>/<base-branch>` (or exact match to the host's merged head) before deleting with `git branch -D <branch>`.
4. **Delete the verified merged remote source branch.**
   - Check that `refs/heads/<head-branch>` on `<head-remote>` still exists, is task-owned or handed off to this task by another agent (skip if it belongs to another contributor's fork), and is not default, protected, or referenced by any open PR/MR or active worktree.
   - Record its exact remote SHA (`<checked-sha>`) on `<head-remote>` and prove either ancestry on `<base-remote>/<base-branch>`, equivalent changes covering the whole tip after squash/rebase, or an exact match to the host's merged head.
   - Delete on `<head-remote>` with an explicit lease so concurrent pushes cannot be lost:
     ```powershell
     git push <head-remote> --delete refs/heads/<head-branch> --force-with-lease=refs/heads/<head-branch>:<checked-sha>
     ```
   - On tip change or lease failure, stop immediately and recheck branch ownership and integration rather than retrying blindly.
5. **Prune and verify final Git state.**
   - Prune stale remote-tracking refs (`git fetch <base-remote> --prune`, plus `git fetch <head-remote> --prune` when distinct).
   - Verify the local target branch hash matches `<base-remote>/<base-branch>` when Step 2 fast-forwarded it (or report it as intentionally preserved ahead/divergent with its exact SHA—never reset local commits to force a match), check `git status --short --branch` cleanliness, and confirm removed local/remote branches and worktrees are absent (`git worktree list`, `git branch --list <branch>`, `git ls-remote --heads <head-remote> <head-branch>`).
6. **Close superseded replacement originals (when applicable).**
   - When the landed PR/MR replaced an earlier same-repo PR/MR, confirm the replacement links the original, covers its full intended scope, and leaves no active dependents.
   - Close only assigned or owned originals with a brief comment citing the landed replacement PR/MR and commit, then verify the closed state on the host. Report coverage gaps or unowned originals instead of closing them.

## Authorized auto-merge tracking

When auto-merge was explicitly authorized, monitor the PR/MR through terminal closeout, failure, cancellation, or an external dependency. On merge, run Steps 1–6 in the same turn. On failure, cancellation, or block, identify the exact blocker and any superseded original PR/MR.

## Report the closeout

Report concisely:

- the merged PR/MR link and landed commit SHA on `<base-remote>/<base-branch>`;
- local target branch hash and checkout cleanliness;
- removed local/remote branches, worktrees, and closed superseded originals (with links); and
- any preserved or blocked items left untouched and why.

## Compatibility

Use with Codex, Claude Code, GitHub Copilot, or Antigravity using Git and whichever hosting CLI or integration (`gh`, `glab`, or MCP) is configured for the active repository.
