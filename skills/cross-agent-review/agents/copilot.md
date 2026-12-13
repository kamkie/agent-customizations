## GitHub Copilot runtime

- Run the panel with the actual implementing model as `--author`. Apply repository constraints to seat A.
- GitHub Copilot has no installed session hooks, so run each round under `managed-jobs` with `-Lifetime Persistent` and stop the job explicitly if canceled.
- For `to-claude` runs, Claude cannot post the review to the pull request; record the review result and finding dispositions on the PR yourself when repository policy expects review evidence there. For `to-codex` runs, read `ANOTHER ROUND` from the reviewer's `summary` or `next_steps` text.
