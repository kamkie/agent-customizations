## Codex runtime

- Codex installs the `managed-jobs` lifecycle hooks (`SessionStart`, `PreToolUse`, `Stop`, and `SessionEnd`).
- Turn and session ownership come from `CODEX_THREAD_ID`. `-Lifetime Auto` resolves to turn ownership; use `-Lifetime Session` for work that must survive across turns in the same Codex session.
- Startup reconciliation and retention pruning run asynchronously from the `SessionStart` hook; do not run `reconcile` around normal starts.
