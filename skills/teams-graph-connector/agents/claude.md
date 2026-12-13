## Claude Microsoft 365 MCP bindings

| Task | Action and parameters |
| --- | --- |
| Recent chat read | `read_resource` on `teams:///chats/<encoded-id>/messages` |
| Find a chat without a link | Page `teams_list_chats`, matching member names or topic |

Take the chat ID from `https://teams.microsoft.com/l/chat/<id>/...` when present and URL-encode the ID for the resource URI (`:` becomes `%3A`, `@` becomes `%40`). Otherwise use the ID returned by chat discovery.

The chat resource returns the 50 most recently updated messages, so a reaction or edit can push newer sent messages out. When its `truncated` note appears, treat as complete only messages created strictly after the oldest `lastModifiedDateTime` returned, and only if every returned message has one; never use the oldest `createdDateTime` as that boundary.

Before a Teams write, treat any exposed scope-inspection tool as advisory—accepting any Graph scope sufficient for the requested operation (`ChatMessage.Send`/`Chat.ReadWrite`, `ChannelMessage.Send`/`Group.ReadWrite.All`, or `Chat.Create`/`Chat.ReadWrite`)—or let the connector's permission error decide; fall back to a draft under the shared write-fallback rules when sufficient permission is confirmed absent or the write returns a permission error.

For channels, older history, search windows, channel cursors, sending tool selection, or Claude `Monitor` waiting after throttling, read [Claude Microsoft 365 MCP](agents/claude-references/claude.md).
