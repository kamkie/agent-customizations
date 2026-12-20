## Codex runtime

- For a member on a Codex/OpenAI model this harness runs directly, launch a fresh subagent with `spawn_agent` (`fork_turns="none"`), pin the requested model, and save its final reply to `round-<n>/reply-<member>.md`. Resume the same subagent only for follow-up review rounds or a user-requested continuation of that member's proposal round.
- For a member on Claude, use `claude-runner` (`Invoke-ClaudeRunner.ps1`) under `managed-jobs` with `-Lifetime Session`, record its printed `[claude-runner] session:` ID for resumed rounds, and save its final result to `round-<n>/reply-<member>.md`.
- Run other external CLI members under `managed-jobs` with `-Lifetime Session`.
