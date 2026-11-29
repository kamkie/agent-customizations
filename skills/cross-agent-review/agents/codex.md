## Codex runtime

- Use `-Direction to-claude` (requires an open pull request).
- Run each round under `managed-jobs` with `-Lifetime Session` so the default turn lifetime does not kill the reviewer while waiting.
- Claude cannot post the review to the pull request; record the review result and finding dispositions on the PR yourself when repository policy expects review evidence there.
