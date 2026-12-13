# Claude Microsoft 365 MCP customization

Use these bindings with Claude Code's Microsoft 365 (Graph) MCP connector. Check current tool schemas and returned metadata for limits and paging. Do not apply Codex Teams app parameters to these tools. The [shared entrypoint](../../SKILL.md) owns authorization and reporting boundaries.

## Tools and limits

| Tool | Page size and paging | Use it for |
| --- | --- | --- |
| `read_resource` on `teams:///chats/{chatId}/messages` | 50 messages, no cursor | Recent chat history; default first call |
| `read_resource` on `.../messages/{messageId}` | 1 message | Full HTML body, attachment names and links, reactions, edit time |
| `chat_message_search` | 25 per page; `offset` from `nextOffset`, max 1000; `totalResultCount` when known | Older history and cross-chat keywords |
| `teams_list_chats` | 25 per page; `cursor` from `nextCursor` | Chat ID by members or topic |
| `teams_list_channel_messages` | Up to 50; `cursor` from `nextCursor` | Channel posts or replies with `parentMessageId` |
| `teams_list_teams`, `teams_list_channels` | No paging observed | Team and channel IDs |

Use returned per-message URIs for full bodies. Previews stop at about 300 characters and search summaries are shorter. Inline images (`hostedContents`) cannot be viewed on this observed surface; use the shared permitted fallbacks without interrupting the user before reporting images as unseen. For a linked meeting chat, a `chatRenamed` system event can give its title.

## Recent-read completeness

The [entrypoint](../../SKILL.md) owns the completeness boundary for the chat resource. It holds because an unreturned message was last updated, and thus created, no later than the oldest returned `lastModifiedDateTime`. Keep searched periods separately labeled in the final coverage.

## Older chat history

`chat_message_search` cannot filter by chat. Narrow by people and time, then keep only results whose `chatUri` equals the target chat's `teams:///chats/<encoded-id>/messages`.

- Use query `*` with `sender` and a narrow date window (`afterDateTime` and `beforeDateTime`, a few days), once per participant. Wide windows with only `sender` silently skipped whole days in testing.
- `sender` plus `recipient` targets chats both people are in. A person's sent messages never list that person as recipient; channel posts have no recipients. Participant-limited searches can miss departed participants or system events; report that limitation.
- Avoid `*` with only a date window: it returns every chat and channel, including alert cards. Avoid long `OR` keyword lists; use specific terms with people filters when a keyword is the actual question.
- Pages can contain fewer than 25 items. Follow `nextOffset` while `moreResults` indicates more results; a short page is not an end marker. If the offset cap blocks continuation, narrow the window and report any residual gap. Do not invent an offset beyond the supported limit.
- A prefix like "searched N of M chats" indicates the slow per-chat scan fallback observed when `ChannelMessage.Read.All` was missing. Coverage is partial and 429s are likely; stop and report the limited coverage.

Work backwards window by window from the recent-read completeness boundary, or from now if none was established. Run one search at a time in one agent; never hand windows or participants to parallel subagents. Apply the shared deduplication and stop rules. A creation event or a returned chat `createdDateTime` can establish the chat's start; an empty search window cannot.

## Channels

Resolve `teamId` with `teams_list_teams` and `channelId` with `teams_list_channels`, or use IDs decoded from a returned `channelUri`. `teams_list_channel_messages` returns posts ordered by last activity. Pass `parentMessageId` to read a post's replies and page using the returned cursor, keeping other parameters unchanged. Reading posts alone does not cover replies.

## Write bindings

Before calling a Teams write action, if the connector exposes a scope-inspection tool (such as `get_granted_scopes`), treat it as advisory and check whether any Graph scope sufficient for the requested operation is granted (`ChatMessage.Send` or `Chat.ReadWrite` for chat messages, `ChannelMessage.Send` or `Group.ReadWrite.All` for channel posts/replies, `Chat.Create` or `Chat.ReadWrite` for new chats). Only skip the write call when inspection confirms none of those sufficient scopes is granted; otherwise attempt the write and let the connector's permission error decide. When sufficient permission is confirmed absent or a write call returns a permission error, apply the shared write-fallback rules in [SKILL.md](../../SKILL.md#shared-boundaries) and report the missing permission with a draft instead of falling back to CLI, browser, or UI automation. When permitted, discover the connector's send, reply, or create-chat action and inspect its schema for the exact target IDs and text parameters rather than substituting Codex action names.

## Waiting after throttling

The observed 429 response supplies `retryAfterSeconds` (62 seconds in one case). Wait at least the returned interval. Where foreground sleeps are blocked and `Monitor` is available, use it with a bounded `until` loop that reports completion once. That wait only serves the cooldown; it must not call Graph. If this runtime lacks a supported waiting mechanism or a retry interval, report the cooldown limitation. Apply the shared one-retry stopping rule.
