## Claude Code runtime

- Claude Code installs the `managed-jobs` lifecycle hooks (`SessionStart`, `PreToolUse`, `Stop`, `StopFailure`, and `SessionEnd`).
- Turn and session ownership come from `CLAUDE_CODE_SESSION_ID`. `-Lifetime Auto` resolves to turn ownership; use `-Lifetime Session` only for work that must continue across turns in the same Claude Code session, and `-Lifetime Persistent` for processes that must survive hours or a session/app restart (including watchers observing remote work, or local execution that cannot run server-side).
- Startup reconciliation and retention pruning run asynchronously from the `SessionStart` hook; do not run `reconcile` around normal starts.
