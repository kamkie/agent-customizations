---
name: jira-closeout
description: Close out Jira tickets, cross-team handoff links, split follow-ups, and parent project epics after tracked work is delivered when tracker mutations are authorized. Use when transitioning completed Jira issues to Done, linking handoffs or split follow-ups, or closing finished project epics. Do not use when a Jira key is supplied only as context for repository delivery without closeout authority, for backlog sorting or prioritization (use issue-triage), or for creating unrequested tickets or asks in another team's queue.
---

# Jira closeout

Close out delivered Jira work cleanly while respecting tracker authorization, cross-team ownership boundaries, and epic lifecycles.

## Authority boundary

- Close out Jira only when the user's request or an authorized delivery contract covers the relevant tracker actions.
- A Jira key supplied for repository delivery is context. Complete the repository workflow under its existing grant without mutating Jira unless closeout is authorized.
- A request in another team's queue, such as a service desk, or any ask to another team for access, membership, or a change, needs an instruction naming it. Without one, propose it instead of creating or sending it.
- Discover repository instructions, Jira project conventions, statuses, resolutions, and available tracker tools at runtime.

## Closeout workflow

1. **Verify delivery completeness.** Check live evidence to confirm that the tracked work is delivered, including any release or deployment the ticket requires.
2. **Check cross-team handoffs.** When another team owns remaining work under a linked ticket in its queue, verify the transfer of ownership with the linked ticket. Close the original ticket once all your work is finished and link the handoff in the closing comment. Keep the original ticket open while you own work still in its scope.
3. **Check split follow-ups.** If your work is split out of scope, close the original once there is a linked follow-up in the user's tracker. Create or link that ticket as needed within the granted tracker actions. When a required action falls outside the grant, keep the original open and report the pending follow-up.
4. **Transition the delivered ticket.** When closeout is authorized and all required work or verified handoffs/follow-ups are in place, transition the ticket to Done with the matching resolution and a short closing comment naming what shipped.
5. **Evaluate the parent epic.** Close a parent project epic in the same step when the grant covers it, it has no open children, and its own description and acceptance criteria are met. Keep standing product epics open unless the work decommissions the product.
6. **Verify and report final state.** Check the live ticket, linked follow-up or handoff, and parent epic states after transitioning, and report what changed plus any item intentionally kept open and why.

## Compatibility

Use this workflow with Codex, Claude Code, GitHub Copilot, or Antigravity using whichever Jira MCP tool, CLI, or tracker integration is available in the active environment.
