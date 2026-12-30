## Claude Code runtime

- For a member on a Claude model this harness runs directly, launch a general-purpose subagent pinned to that model and save its final message to `round-<n>/reply-<member>.md`. Message the same subagent for follow-up review rounds or a user-requested continuation of that member's proposal round, or start fresh on the same model when it can no longer be reached.
- Run external CLI members under `managed-jobs` with `-Lifetime Session`.
- CLI fallback: `CodexPanel` via `codex-app-review`.
