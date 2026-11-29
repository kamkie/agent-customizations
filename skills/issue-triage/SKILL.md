---
name: issue-triage
description: Triage open issues, bugs, or backlog items across a tracker by checking live evidence, closing finished, obsolete, or duplicate items, fixing wrong status or stale facts, removing overlap, and ranking remaining work by severity, deadline, and blocked work. Use when asked to triage, audit, clean up, or prioritize an issue backlog with or without tracker updates. Do not use for implementing fixes, writing code, closing out Jira tickets after delivery (use jira-closeout), merging pull requests, or deploying releases.
---

# Issue triage

Triage decides what happens to each open issue and what needs attention first. It sorts work and does not do it.

## Authority and scope

- Discover the active repository's instructions, tracker tools, and issue conventions at runtime. Never override higher-precedence user or repository limits.
- A request to triage with updates authorizes those tracker updates and closures, not implementing fixes, merging, or deploying.
- Without explicit authorization to update the tracker, perform the full read-only audit and propose every update and closure in the report instead of mutating the tracker.

## Triage workflow

1. **Gather open issues in scope.** List the open issues for the requested tracker, repository, project, or filter.
2. **Verify against live evidence.** Check each issue against live evidence (current code, merged pull or merge requests, linked trackers, or runtime state) rather than trusting the issue's status or text.
3. **Close resolved or invalid items.** Close (or propose closing) every issue that is finished, obsolete, or duplicate, citing the live evidence or canonical duplicate.
4. **Correct stale records and remove overlap.** Fix wrong status and stale facts, and remove overlap between issues so each remaining item owns a distinct scope.
5. **Rank remaining work.** Order the remaining open issues by severity, deadline, and blocked work. One default priority shared by every issue is not a ranking.

## Report the result

- Report what changed in the tracker (or the exact proposed updates and closures when read-only).
- Present the ranked list of remaining open issues with the basis for each rank.
- Raise only the decisions the user must make.
- Keep an issue's own remaining tasks in that issue: do not hand them to the user or offer a fix as the next step.

## Compatibility

Use this workflow with Codex, Claude Code, GitHub Copilot, or Antigravity against any issue tracker discovered in the workspace (such as GitHub Issues, GitLab Issues, or Jira).
