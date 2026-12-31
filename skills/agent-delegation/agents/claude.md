## Claude Code runtime

- For a Claude model, use the `Agent` tool with its `model` option. Use `isolation: "worktree"` when the subagent edits files.
- Run long local CLI delegations under `managed-jobs` with `-Lifetime Session`, so the end of a turn does not stop the client.
