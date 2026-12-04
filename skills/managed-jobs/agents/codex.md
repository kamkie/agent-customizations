## Codex runtime

- Codex installs the `managed-jobs` lifecycle hooks (`SessionStart`, `PreToolUse`, `Stop`, and `SessionEnd`).
- Turn and session ownership come from `CODEX_THREAD_ID`. `-Lifetime Auto` resolves to turn ownership; use `-Lifetime Session` only for local work that must continue across turns in the same Codex session, and `-Lifetime Persistent` for local work that must survive hours or a session/app restart (only after confirming it cannot run server-side).
- Startup reconciliation and retention pruning run asynchronously from the `SessionStart` hook; do not run `reconcile` around normal starts.
