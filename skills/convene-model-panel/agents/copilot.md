## GitHub Copilot runtime

- For a member on a model this harness runs directly, launch a subagent via `task` (or `create_session` when the user asks for sessions) pinned to that model and save its final reply to `round-<n>/reply-<member>.md`.
- GitHub Copilot has no installed `managed-jobs` hooks. Run external CLI members (such as Codex CLI or `claude-runner`) under `managed-jobs` with `-Lifetime Persistent`, and stop every started job explicitly before finishing.
