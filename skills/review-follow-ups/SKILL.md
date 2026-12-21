---
name: review-follow-ups
description: Find who owes whom a reply, decision or action, what slipped through the cracks, and which outstanding commitments changed. Use for scoped follow-up checks across conversations and trackers or to reconcile a daily or weekly review's watchlist. Ordinary message summaries, copy editing and backlog triage belong elsewhere.
---

# Review follow-ups

## Choose the scope

- **Ad hoc.** Apply the requested person, project, thread, account, sources,
  dates and direction together. For example, “Who am I waiting on for the
  migration this week, using work email only?” Default to Monday 00:00 of
  this week through now in the user's time zone. For a named thread or
  supplied excerpt, default to its own span instead. Default to work
  accounts for connected searches.
  Return the answer in chat, independent of scheduled reports and memory.
- **Inside a report.** Use the caller's window, accounts, evidence, coverage
  and prior open items for that mode. Refresh carried items even when they
  originated before the window. Label later updates separately from activity
  in the period. Return results to the caller for rendering and persistence.

## Reconcile each request

1. Review evidence read-only, starting with what the caller supplied.
   For live checks, discover relevant message
   and tracker tools, inspect their schemas and follow local account and access
   guidance. Use `teams-graph-connector` for Teams where available. Look for
   requests in both directions, explicit commitments, deadlines and blockers.
   Read the surrounding exchange to identify the actual ask and participants.
2. Match by work item, participants and requested outcome across in-scope
   sources. Before repeating an ask, check for a later answer, decision or
   delivery elsewhere. Compare timestamps and scope. Acknowledgment can
   settle receipt while leaving the promised work open. Split partial answers
   and keep the remaining action once.
3. Assign the next step from evidence of a request, commitment, decision,
   deadline or escalation duty. A copied recipient, alert or backup role alone
   leaves ownership unproven. Flag unclear ownership and missed triggers.
4. Date each status by the latest successful check of that obligation.
   When evidence is stale, inaccessible or incomplete, mark the status
   unverified and give the gap and last successful check if known.
   In reports, carry open items until evidence shows resolution, expiry
   or supersession. An overdue promise still needs attention.

## Return the result

Lead with time-sensitive items. Group the requested results by **My actions**,
**Waiting on others** and **Unclear owner**. For each open item give the owner,
remaining ask, next action or trigger, due date if known, last verified date
and supporting link or reference. Use “unknown” for missing owners or dates.
Keep unchanged waits in a compact watchlist. For reports, identify changes
and closures with evidence so the caller can retire resolved items.

State dates, sources checked and coverage gaps. Distinguish a verified empty
result from no matches in partial evidence.
