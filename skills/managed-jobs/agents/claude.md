## Claude Code runtime

- Claude Code installs the `managed-jobs` lifecycle hooks (`SessionStart`, `PreToolUse`, `Stop`, `StopFailure`, and `SessionEnd`).
- Turn and session ownership come from `CLAUDE_CODE_SESSION_ID`. `-Lifetime Auto` resolves to turn ownership; use `-Lifetime Session` for work that must survive across turns in the same Claude Code session.
- Startup reconciliation and retention pruning run asynchronously from the `SessionStart` hook; do not run `reconcile` around normal starts.
