## Codex Teams app bindings

| Task | Action and parameters |
| --- | --- |
| Recent chat read | `fetch(path=<user's Teams link or returned path>)`; with a known ID, `list_chat_messages(chat_id=<id>)` |
| Find a chat without a link | `resolve_chat(participant_names=<names>, topic=<topic>)`, supplying the known filters |

Prefer the exact returned `path` or the supplied Teams link over reconstructing IDs.

For channels, older history, search, sending tool selection, or a throttled call, read [Codex Teams app](agents/codex-references/codex.md).
