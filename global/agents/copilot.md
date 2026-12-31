# GitHub Copilot

## Session and branch lifecycle

Rename App worktree auto-branches via `rename_branch` (`<owner>-<slug>`), never Git. Else use `copilot/<slug>`. When the task is clear, use `rename_session` if available for a concise sentence-case title on auto-named sessions.

## Subagents and delegation

For `task` and `create_session` pass base, owned paths, validation and delivery limits. Omit model, reasoning and context overrides unless explicitly instructed.

## Long-running work and CI

Use `managed-jobs` for long runs, watchers and local `agent-delegation` runs. Without hooks Auto persists and Turn/Session require explicit owners. Wait for or stop each job and `reconcile` after interruption.

## User interaction and UI tools

Reserve `ask_user` for blocking input only the user can provide. Continue through the requested workflow without prompting for approval.
