## GitHub Copilot runtime

- Use `-Direction to-claude` when running on a non-Claude model (falling back to `-Direction to-codex` under the unavailable-engine rule above if Claude is unavailable and the active model is not OpenAI), or `-Direction to-codex` when running on a Claude model.
- GitHub Copilot has no installed session hooks, so run each round under `managed-jobs` with `-Lifetime Persistent` and stop the job explicitly if canceled.
- For `to-claude` runs, Claude cannot post the review to the pull request; record the review result and finding dispositions on the PR yourself when repository policy expects review evidence there. For `to-codex` runs, read `ANOTHER ROUND` from the reviewer's `summary` or `next_steps` text.
