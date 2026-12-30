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

Markdown joins adjacent lines into one paragraph. In every final answer, end the `**Done:**` and `**Not done:**` lines with two spaces, a hard line break, so all three closing lines render separately. Add no blank lines, bullets or visible characters.
