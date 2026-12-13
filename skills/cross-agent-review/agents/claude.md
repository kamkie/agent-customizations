## Claude Code runtime

- Run the panel with the actual implementing model as `--author`. Apply repository constraints to seat A.
- Run each round under `managed-jobs` with `-Lifetime Session` so the default turn lifetime does not kill the reviewer while waiting.
- On the `to-codex` contract the round vote has no schema field; read `ANOTHER ROUND` from the reviewer's `summary` or `next_steps` text, and record no vote when it is absent or unparseable.
