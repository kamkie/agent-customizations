---
name: jira-closeout
description: Maintain and close out a primary Jira ticket anchored to authorized delivery work, plus cross-team handoff links, split follow-ups, and finished parent project epics. Use when moving an active delivery ticket to In Progress, posting milestone updates (PR Ready, blocker, merged/deployed), transitioning a verified-complete Jira issue to Done, linking handoffs or split follow-ups, or closing a finished project epic. Do not use for read-only questions, investigations, or reviews, for Jira tickets mentioned only incidentally for reference or comparison, for backlog sorting or prioritization (use issue-triage), for multi-repository delivery campaigns (use orchestrate-work-campaigns), or for creating unrequested tickets or asks in another team's queue.
---

# Jira closeout

Maintain a primary Jira ticket through authorized delivery and close out completed Jira work cleanly while respecting tracker authorization, real completion bars, cross-team ownership boundaries, and epic lifecycles.

## Authority boundary

- When an authorized implementation task starts from or explicitly targets a primary Jira ticket (such as a bug report, change ticket, or ticket-driven task), maintain that ticket through its lifecycle—moving it to In Progress, posting concise milestone updates, and closing it once every required step in its scope is verified complete—without waiting for a separate reminder.
- Explicit closeout requests and authorized delivery contracts also authorize the scoped Jira actions they name, including linked split follow-ups and finished parent project epics.
- Keep Jira read-only during questions, investigations, reviews, or when a Jira key is mentioned only incidentally for reference or comparison (for example, "related to PROJ-99").
- A request in another team's queue, such as a service desk, or any ask to another team for access, membership, or a change, needs an instruction naming it. Without one, propose it instead of creating or sending it.
- Discover repository instructions, Jira project conventions, statuses, resolutions, and available tracker tools at runtime.

## Closeout workflow

1. **Maintain the active ticket during delivery.** When authorized work begins on a primary Jira ticket, move it to In Progress (or the project's active status) if not already there. Post concise milestone comments when material state changes—such as PR Ready with its link, a blocker, or merge/deployment—without adding noisy status chatter.
2. **Verify delivery completeness before closing.** Check live evidence to confirm every required step in the ticket's scope is complete, including merge, release, or deployment when the ticket requires them. Never close a ticket prematurely: if opening a Ready PR does not complete the ticket's required scope, keep it open (In Progress or In Review) with the PR link and state what remains.
3. **Check cross-team handoffs.** When another team owns remaining work under a linked ticket in its queue, verify the transfer of ownership with the linked ticket. Close the original ticket once all your work is finished and link the handoff in the closing comment. Keep the original ticket open while you own work still in its scope.
4. **Check split follow-ups.** If your work is split out of scope, close the original once there is a linked follow-up in the user's tracker. Create or link that ticket as needed within the granted tracker actions. When a required action falls outside the grant, keep the original open and report the pending follow-up.
5. **Transition the delivered ticket.** When every required step in scope (or verified handoffs/follow-ups) is complete, transition the ticket to Done with the matching resolution and a short closing comment naming what shipped and linking the PR, release, or handoff.
6. **Evaluate the parent epic.** Close a parent project epic in the same step when the grant covers it, it has no open children, and its own description and acceptance criteria are met. Keep standing product epics open unless the work decommissions the product.
7. **Verify and report final state.** Check the live ticket, linked follow-up or handoff, and parent epic states after transitioning, and report what changed plus any item intentionally kept open and why.

## Compatibility

Use this workflow with Codex, Claude Code, GitHub Copilot, or Antigravity using whichever Jira MCP tool, CLI, or tracker integration is available in the active environment.
