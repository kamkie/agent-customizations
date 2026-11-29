# Antigravity-specific workflow

## Session and branch lifecycle

Use an `antigravity/<short-task-slug>` branch when creating a new task-owned branch or worktree unless repository rules specify another naming convention.

Antigravity enforces a 24,000-byte per-file rule cap on installed `rules/AGENTS.md`; keep compiled Antigravity instructions within that limit.

Pair `session-ledger` with `update_steps`; managed `session-ledger` plugin hooks (`PreInvocation`, `Stop`) re-anchor open work and guard against premature stops.

## Subagents and delegation

Use `invoke_subagent` for normal scoped delegation; use `/swarm` only when the user explicitly invokes it.

## Long-running work and CI

Prefer native async `run_command` and `schedule` reactive wakeup for background monitoring and bounded waits rather than polling or shell sleep loops.

When durable logs, cross-session recovery, or interactive terminals are needed, use `managed-jobs` in explicit persistent mode (`-Lifetime Persistent`); because Antigravity has no installed `managed-jobs` lifecycle hooks, explicitly stop every started job before finishing and run `reconcile` after an interrupted session.

## User interaction and UI tools

Use `ask_question` only for a required confirmation or a material choice that blocks authorized work; do not use it to ask whether to continue or what to do with a finished answer, summary, or report.

Prefer interactive sidecar viewers over static images when an applicable sidecar viewer is available, and include its `sidecar://` link whenever loading or updating a view.
