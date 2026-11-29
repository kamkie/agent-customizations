---
name: jira-closeout
description: Maintain and close out a primary Jira ticket in the user's own project and workflow anchored to standalone authorized delivery work, plus cross-team handoff links, split follow-ups, and finished parent project epics. Use when starting or delivering an anchored Jira bug or change ticket, updating milestones (PR Ready, blocker, merged/deployed), transitioning a verified-complete Jira issue to Done, linking handoffs or split follow-ups, or closing a finished project epic. Do not use for read-only questions, investigations, or reviews, for tickets mentioned incidentally, for another team's queue without explicit instruction, for backlog triage (use issue-triage), or for delivery campaigns (use orchestrate-work-campaigns).
---

# Jira closeout

Maintain a primary Jira ticket in the user's own project and workflow through standalone authorized delivery and close out completed Jira work cleanly while respecting tracker authorization, real completion bars, cross-team ownership boundaries, and epic lifecycles.

## Authority boundary

- For a standalone authorized implementation task (not run under a delivery campaign or controller contract, where the contract owns tracker updates) anchored to a primary Jira ticket in the user's own project and workflow, that command counts as authority to maintain that ticket—including moving it from an eligible pre-work state to In Progress, posting concise milestone/closing comments, and closing it once every required step in its scope is verified complete—without waiting for a separate reminder.
- Explicit closeout requests and authorized delivery contracts also authorize the scoped Jira actions they name, including linked split follow-ups, finished parent project epics, and explicitly named cross-team ticket updates.
- Otherwise—including read-only questions, investigations, reviews, incidental reference/comparison mentions (for example, "related to PROJ-99"), parent epics, linked tickets, and existing tickets in another team's queue or workflow (such as a service desk or platform queue)—do not mutate Jira without an instruction or authorized contract covering those tracker actions; propose updates in chat instead.
- A request in another team's queue, such as a service desk, or any ask to another team for access, membership, or a change, needs an instruction naming it. Without one, propose it instead of creating or sending it.
- Discover repository instructions, Jira project conventions, statuses, resolutions, and available tracker tools at runtime.

## Closeout workflow

1. **Check ownership and current status before transitioning.** Confirm the ticket belongs to the user's own project/workflow (or has an explicit tracker instruction) and read its live status first. Move it to In Progress (or the project's active status) only from an eligible pre-work state (such as To Do, Open, or Backlog). Preserve active review or release states without moving backward, and never reopen a terminal ticket (Done, Closed, Resolved) without an explicit reopen instruction. Post concise milestone comments when material state changes—such as PR Ready with its link, a blocker, or merge/deployment—without noisy status chatter.
2. **Verify delivery completeness before closing.** Check live evidence to confirm every required step you still own in the ticket's scope is complete, including merge, release, or deployment when the ticket requires them (applying Steps 3 and 4 for verified cross-team handoffs and authorized split follow-ups). Never close a ticket prematurely: if opening a Ready PR does not complete the ticket's required scope, post the PR link and keep it in its active workflow status while stating what remains.
3. **Check cross-team handoffs.** When another team owns remaining work under a linked ticket in its queue, verify the transfer of ownership with the linked ticket. A verified handoff permits closing the original ticket once all your work is finished, unless a required merge, release, or production-deployment gate in the ticket's scope is still pending (in which case keep the original ticket open with a milestone comment linking the handoff until that gate is verified complete). Keep the original ticket open while you own work still in its scope.
4. **Check split follow-ups.** If your work is split out of scope, verify the authorized scope change and ensure there is a linked follow-up in the user's tracker, creating or linking it as needed within the granted tracker actions. When a required follow-up action falls outside the grant, keep the original open and report the pending follow-up; transition the original only in Step 5 once all remaining acceptance gates pass.
5. **Transition the delivered ticket.** When every required step you own and every required merge, release, or deployment gate in scope is complete—and any remaining item is satisfied by an eligible Step 3 handoff or Step 4 linked split follow-up—transition the ticket to Done with the matching resolution and a short closing comment naming what shipped and linking the PR, release, or handoff.
6. **Evaluate the parent epic.** Close a parent project epic in the same step only when the grant covers it, it has no open children, and its own description and acceptance criteria are met. Keep standing product epics open unless the work decommissions the product.
7. **Verify and report final state.** Check the live ticket, linked follow-up or handoff, and parent epic states after transitioning, and report what changed plus any item intentionally kept open and why.

## Compatibility

Use this workflow with Codex, Claude Code, GitHub Copilot, or Antigravity using whichever Jira MCP tool, CLI, or tracker integration is available in the active environment.
