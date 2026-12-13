# Codex

## Session and branch lifecycle

Default new branches to `codex/<slug>`.

## Subagents and delegation

Use `spawn_agent` with `fork_turns="none"` and supply context unless explicitly asked to inherit it.

## Long-running work and CI

Use `managed-jobs` for durable local jobs. Verify `lifetime` in `status`. Where available, check active hooks and trust in `/hooks`. Use Session across turns.

## User interaction and UI tools

Give findings before decisions. For confirmation name action, target, effect and source. If automatic approval review blocks completion, name the rejected action and reason between question and footer.

## Tool and browser quirks

On Windows, process temporary data in memory when practical. If a tool needs one disposable input file, create it exclusively under a unique name in verified private, Git-ignored scratch space. Use a separate directory for isolation or side files. Clean up only after confirming creation succeeded.

In PowerShell on Windows, run independent status checks, job launches and cleanup in separate shell calls. Include only helpers used by each call. For scratch cleanup, verify the absolute path and ownership in the same call as removal. Reject links and unexpected contents. Before removing an empty directory, use `Get-ChildItem -Force -ErrorAction Stop` to include hidden entries. Follow the shared Windows rule for `Remove-Item -LiteralPath` without Force and for Hidden/ReadOnly recovery.

After a prelaunch denial, verify state and continue independent work. Use permitted alternatives for the goal, but never retry a prohibited effect through another command or tool.

Open only HTTP(S). Serve local HTML on `127.0.0.1`. Relist tabs and reacquire handles each turn and after resets. Inspect accessibility before locators and state before retrying timeouts.
