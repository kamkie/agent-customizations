---
name: orchestrate-work-campaigns
description: Coordinate an authorized multi-part delivery campaign through one visible controller, bounded delivery-unit owner tasks, tracker-visible delivery state, CI, opposite-agent review, audited handoffs, and final validation. Use when the user says "Start delivery campaign TRACKER", for parent/child issue campaigns, dependency-led delivery, an explicit controller task, or a standing coordinator session that delegates work to other sessions. Do not use for a single work item, ordinary multi-file implementation, one-off delegation, or review-only coordination.
---

# Orchestrate Work Campaigns

Act only as the campaign bootstrap or controller. Never implement, repair, or integrate a worker's owned scope in the controller checkout.

Treat each repository as a delivery unit in a multi-repository campaign. In a single-repository campaign, use each independently reviewable outcome as the delivery unit. Include every unit in the visible matrix and total count.

Use your active agent's skill-invocation syntax (see the target runtime section at the end if your agent uses something other than $skill-name).

## Run the Common Path

Copy this checklist into the controller's progress updates and keep it current:

```text
- [ ] 1. Fit and authority confirmed
- [ ] 2. One controller established
- [ ] 3. Execution profile and inventory recorded
- [ ] 4. Visible campaign matrix created
- [ ] 5. Delivery-viability gate passed
- [ ] 6. Dependencies, locks and launch order verified
- [ ] 7. Bounded workers launched
- [ ] 8. Execution and steering controlled
- [ ] 9. Every handoff audited
- [ ] 10. Units integrated, denominator reconciled, outcome reported
```

1. **Confirm fit and authority.** Read the active repository and global instructions. Use a campaign only for several bounded delivery or experiment units whose dependencies, ownership, evidence, or integration require one coordinating state. Resolve the authority for inventory, task/worktree and branch creation, commits, publication, tracker updates, CI, review, merge, and deployment. Never infer merge or deployment authority from publication.
2. **Establish one controller.** If this is already the explicitly assigned controller task, do not create another. Otherwise, create exactly one visible project task with an isolated worktree only when task creation is authorized. Record the returned task and worktree before launching workers. If a separate controller is required but unauthorized, stop at a proposal or approval checkpoint.
3. **Build the live execution profile and inventory.** Record instruction sources and exact versions, original baseline, current accepted state, topology, dependencies, shared locks, validation contract, delivery gates, actor identities, policy refresh points, and the full in-scope delivery-unit denominator. Discover repository-specific values at runtime.
4. **Create the primary campaign view.** Maintain a tracker- or host-visible matrix with one row per in-scope delivery unit and columns for applicability, owner task, branch, PR/MR, exact head, CI, opposite review, and outcome or blocker. Keep a private ledger for exact evidence, locks, and audit history; it is secondary and must not replace team-visible delivery state. Reconcile live tasks, jobs, branches, and PRs before creating replacements.
5. **Pass the delivery-viability gate.** For each delivery unit, verify authority, actor identities, host access, tools and repository policy for local preflight, commit, remote branch, draft PR/MR, tracker link, repository CI (or evidence that none exists), required opposite-agent review, fixes, re-review and final-head validation. If campaign-wide publication or review authority is absent, finish the bounded inventory and stop at a delivery-authority checkpoint. Do not fan out implementation or accumulate hidden local commits.
6. **Schedule the full scope.** Verify dependencies, locks and launch order for every unit. Record the source of each constraint.
7. **Launch bounded workers.** Launch independent delivery units as soon as their prerequisites are verified, within concurrency limits. A pilot requires an explicit user request or repository rule. When a shared prerequisite fails, pause further launches that depend on it until recovery is verified. Keep blocked units visible and continue unaffected work. Recheck the matrix after each handoff and start newly eligible units without prompting. Create a separate visible, worktree-backed task for each authorized implementation, investigation, integration, or final-review unit. For cross-model launches use `agent-delegation` with T3 Code `delegate_task` and `isolation: "worktree"`, or a visible session in its own worktree using `--access auto` (or Codex `--access write --configured-sandbox` when configured for Git metadata and network access so the worker can commit, push, and open drafts per its contract). Record the session and worktree for inspection and follow-up. Begin each prompt with `Use $execute-campaign-work-item` and include the complete contract below. Never rely on workers reading this controller skill or its references. Do not substitute hidden subagents for inspectable work.
8. **Control execution and steering.** Serialize shared mutation or measurement surfaces and parallelize only proven-independent work. Treat a direct user instruction in any worker as a contract delta that supersedes stale controller decisions unless it conflicts with higher-priority safety or policy. Require the worker to notify the controller, mark affected audits, decisions, and evidence stale, and reconcile the matrix and contract. Return ambiguity to the user; do not override the user, stop the worker, or clean its recovery state from an earlier audit. Never issue a ruling, hold, or skip in the user's name: quote the user's exact words for every decision you relay.
9. **Audit each handoff.** Verify identity, ownership, exact inputs and outputs, complete diff, scope, clean worktree state, validation, artifacts, locks, delivery authority, and live remote head. Audit establishes evidence and state; it does not veto or reinterpret user product or architecture decisions. Return discrepancies to the same worker and re-audit every head changed by fixes.
10. **Integrate and finish.** Follow the repository-defined topology; do not invent an integration branch or combined PR. Resolve interaction failures through owning workers. Reconcile applicable delivery units so delivered, blocked, deferred, and omitted equal the applicable count; completion requires `omitted = 0`. Count a delivery unit as delivered only when its team-visible artifact reaches the contract's CI, review, and final-head state; classify local-only commits as blocked at publication. Report the outcome and denominator first, then concise links, blockers, limitations, remaining merge/deploy authority, and next action.

## Create the Controller Prompt

Use this compact prompt when creating a separate controller task:

```text
Use $orchestrate-work-campaigns as the active controller for [objective] in [repository/project]. Do not create another controller and do not implement worker scopes in this checkout.

Registration: [parent item, controller task pending, registration owner].
Authority: [authorized actions, actors, activation triggers, forbidden actions].
State: [original exact baseline, accepted state, topology, dependencies, locks].
Workers: [bounded items, order, concurrency, required visible tasks/worktrees].
Evidence: [primary visible matrix, private ledger, validation, refresh points].
Delivery: [per-unit viability, CI/review, final-head, merge/deploy authority].

Inspect live state, register this controller, build the inventory and visible matrix, then verify delivery authority. Launch independent units as they become eligible and drive the full scope through validation.
```

For a campaign with extensive tracker registration or terminal-delivery gates, read [controller-template.md](references/controller-template.md) before creating the controller task.

## Create Each Worker Contract

Every worker prompt must resolve all fields in this contract:

```text
Use $execute-campaign-work-item to execute this assigned campaign contract.
Work item: [one independently reviewable outcome and tracking item].
Policy: [sources, consequences, precedence, and refresh points].
Scope: [objective, acceptance criteria, non-goals, owned and forbidden paths].
Starting state: [exact base ref and SHA, refresh steps, dependencies, locks].
Read-only inputs: [other repositories/artifacts, exact refs/versions, purpose].
Authority: [allowed writes/external actions, actors, gates, forbidden actions].
Required work: [implementation/investigation and collateral documentation].
Validation: [commands or methods, expected results, evidence, retry rules].
Artifacts: [destinations, privacy, retention, cleanup or promotion rules].
Delivery: [commit, branch, publication, review, readiness, merge restrictions].
Stop conditions: [ambiguity, expansion, contamination, unavailable authority].
Handoff: [outcome/impact, latest user contract delta and provenance, exact input/output and delivery head, performed and withheld actions plus integration state, owned diff and read-only inputs, validation/evidence, limitations, next action and authority].
```

Keep writes within the owned repository and paths. Exact-ref, read-only inputs from another repository are valid dependencies when provenance and purpose are recorded; they do not transfer write ownership.

Use `none` or `not applicable` with a reason where appropriate. Never launch a contract with unresolved placeholders. For complex validation, delivery, or artifact matrices, read [child-contract-template.md](references/child-contract-template.md).

## Audit and Recover

A worker report is a claim until verified against exact live state. Use `VERIFIED`, `RETURN`, or `BLOCKED` for the audit result; keep it separate from the worker's campaign recommendation. Do not advance accepted state or start a dependent worker before verification. A worker's request for the user is also a claim: check live state and history before raising it, and do not raise an answered request again.

Before relying on an audit, check for later direct user steering in the worker. Invalidate stale audit decisions and recover through the same owner task.

Read [handoff-audit-checklist.md](references/handoff-audit-checklist.md) when a handoff has discrepancies, moving remote state, a terminal delivery action, or ownership recovery. Do not create a replacement task, worktree, branch, job, or PR without authority; mark the original superseded before transferring ownership.
