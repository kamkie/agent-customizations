## GitHub Copilot runtime

- For a member on a model this harness runs directly, launch a subagent via `task` (or `create_session` when the user asks for sessions) pinned to that model and save its final reply to `round-<n>/reply-<member>.md`. For follow-up review rounds or a user-requested continuation of a proposal round, resume the member's session when started via `create_session`; otherwise start a fresh `task` pinned to the same model with the round brief (which includes what changed since the previous round).
- GitHub Copilot has no installed `managed-jobs` hooks. Run external CLI members under `managed-jobs` with `-Lifetime Persistent`, and stop every started job explicitly before finishing.
- CLI fallback: `ClaudePanel` via `claude-runner` or `CodexPanel` via `codex-app-review`.
