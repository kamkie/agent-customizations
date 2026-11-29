# GitHub Copilot-specific workflow

## Session and branch lifecycle

In a Copilot App worktree session, rename an auto-generated branch with `rename_branch` (which applies the app's configured `<owner>-<short-task-slug>` prefix) rather than `git branch -m`; in a standalone checkout or detached worktree, use a `copilot/<short-task-slug>` branch.

When a session starts with an auto-generated name and `rename_session` is available, set a concise sentence-case title once the task is clear.

Pair `session-ledger` with a scratchpad note; because Copilot has no installed lifecycle hooks, pass `-SessionId` explicitly and run `clear` when done.

## Subagents and delegation

When delegating with `task` or `create_session`, pass the discovered base, owned paths, validation, and delivery boundaries, and omit model, reasoning-effort, and context-tier overrides unless the user or persistent instructions explicitly require them.

## Long-running work and CI

Keep long-running scripts, watchers, and `claude-runner` invocations under `managed-jobs`: because Copilot has no installed lifecycle hooks, `-Lifetime Auto` resolves to `persistent` and `-Lifetime Turn` or `-Lifetime Session` requires explicit owner parameters, so wait for or explicitly stop every started job before finishing and run `reconcile` after an interrupted session.

## User interaction and UI tools

Use `ask_user` only for a required confirmation or a choice that blocks authorized work; do not use it to ask whether to continue or what to do with a finished answer, summary, or report.
