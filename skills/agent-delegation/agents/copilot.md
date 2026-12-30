## GitHub Copilot runtime

- For a model Copilot runs itself, use `task`, or `create_session` when the user should be able to open the session.
- Run long local CLI delegations under `managed-jobs` with `-Lifetime Persistent`. No session hook cleans up here, so stop the job when it is no longer needed and run `reconcile` after an interruption.
