## Codex runtime

- For a member on a Codex/OpenAI model this harness runs directly, launch a fresh subagent with `spawn_agent` (`fork_turns="none"`), pin the requested model, and save its final reply to `round-<n>/reply-<member>.md`. Resume the same subagent only for follow-up review rounds or a user-requested continuation of that member's proposal round.
- Run external CLI members under `managed-jobs` with `-Lifetime Session`.
- CLI fallback: `ClaudePanel` via `claude-runner`.
