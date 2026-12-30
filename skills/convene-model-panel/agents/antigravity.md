## Antigravity runtime

- For a member on a model this harness runs directly, launch a subagent via `invoke_subagent` with `Model` set to the requested model and save its final reply to `round-<n>/reply-<member>.md`. Message the same subagent via `send_message` only for follow-up review rounds or a user-requested continuation of that member's proposal round.
- Antigravity has no installed `managed-jobs` hooks. Run external CLI members under `managed-jobs` with `-Lifetime Persistent` so every member has a durable job log and `session id:`, and stop every started job explicitly before finishing.
- CLI fallback: `ClaudePanel` via `claude-runner` or `CodexPanel` via `codex-app-review`.
