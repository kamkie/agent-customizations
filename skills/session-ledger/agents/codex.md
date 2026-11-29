## Target integration (Codex)

- `CODEX_THREAD_ID` is auto-detected by `Invoke-SessionLedger.ps1`, so `-SessionId` can be omitted inside a Codex session.
- Managed `UserPromptSubmit`, `Stop`, and `SessionEnd` hooks are active: `UserPromptSubmit` injects a compact reminder of active ledger items (`open`, `waiting_external`, `blocked_on_user`), `Stop` blocks once per turn while any `open` item remains, and `SessionEnd` deletes the session's ledger file automatically.
- Pair `session-ledger` with `update_plan`: use `update_plan` for live step-by-step progress within the current task and `session-ledger` for durable cross-turn, cross-tangent, and post-compaction item state.
