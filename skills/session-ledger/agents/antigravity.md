## Target integration (Antigravity)

- Managed `PreInvocation` and `Stop` hooks are active using `conversationId` from the hook payload: `PreInvocation` injects a compact reminder of active ledger items (`open`, `waiting_external`, `blocked_on_user`), and `Stop` requests continuation once per turn (`decision: "continue"`) if any `open` item remains on a `NO_TOOL_CALL` stop.
- Pass `-SessionId <conversation-id>` (matching the active conversation ID) or set `ANTIGRAVITY_CONVERSATION_ID` so CLI writes match the ledger path read by the hooks.
- Pair `session-ledger` with the `update_steps` live checklist for visible in-turn progress while keeping durable item status in the ledger.
- Because Antigravity has no `SessionEnd` cleanup hook, call `clear -SessionId <conversation-id>` when the session finishes.
