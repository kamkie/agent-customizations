# Antigravity

## Session and branch lifecycle

Default new branches and worktrees to `antigravity/<slug>`.

## Subagents and delegation

Use `invoke_subagent`. Only the user invokes `/swarm`.

## Long-running work and CI

Prefer async `run_command` and reactive `schedule`. For durable logs, recovery or interactive terminals use `managed-jobs -Lifetime Persistent`. No lifecycle hooks exist here. Stop started jobs before finishing and `reconcile` after interruption.

## User interaction and UI tools

Reserve `ask_question` for blocking input only the user can provide. When available, prefer interactive sidecars and include the `sidecar://` link whenever loading or updating one.

## Closing lines

Render `**Done:**`, `**Not done:**` and `**Next:**` on three consecutive lines, in that order. End each of the first two lines with two spaces to create a Markdown hard break.
