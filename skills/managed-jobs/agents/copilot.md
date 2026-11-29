## GitHub Copilot runtime

- GitHub Copilot has no installed `managed-jobs` lifecycle hooks.
- `-Lifetime Auto` resolves to `persistent`; do not rely on automatic turn or session cleanup.
- Stop every job you started explicitly before finishing (or hand off its exact `id`, log path, and stop command when it is intentionally left running), and run `reconcile` after an interrupted session.
