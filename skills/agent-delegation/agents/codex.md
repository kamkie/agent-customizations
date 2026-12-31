## Codex runtime

- For a model Codex runs itself, use `spawn_agent` with `fork_turns="none"` and put the whole assignment in its message.
- Run long local CLI delegations under `managed-jobs` with `-Lifetime Session`, so the end of a turn does not stop the client.
