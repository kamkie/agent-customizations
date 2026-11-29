## Target integration (Claude Code)

- `CLAUDE_CODE_SESSION_ID` is auto-detected by `Invoke-SessionLedger.ps1`, so `-SessionId` can be omitted inside a Claude Code session.
- Managed `UserPromptSubmit`, `Stop`, and `SessionEnd` hooks are active: `UserPromptSubmit` injects a compact reminder of active ledger items (`open`, `waiting_external`, `blocked_on_user`), `Stop` blocks once per turn while any `open` item remains, and `SessionEnd` deletes the session's ledger file automatically.
- Pair `session-ledger` with native task/todo tools: use native task tools for live turn progress and `session-ledger` for durable cross-turn and post-compaction state enforced by the lifecycle hooks.
