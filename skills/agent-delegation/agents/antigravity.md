## Antigravity runtime

- For a model Antigravity runs itself, use `invoke_subagent`.
- Run long local CLI delegations under `managed-jobs` with `-Lifetime Persistent`. No session hook cleans up here, so stop the job when it is no longer needed and run `reconcile` after an interruption.
