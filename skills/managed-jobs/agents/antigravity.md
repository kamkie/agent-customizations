## Antigravity runtime

- Antigravity has no installed `managed-jobs` lifecycle hooks.
- For simple background waits or delayed checks, prefer native async `run_command` and `schedule`.
- Use `managed-jobs` with explicit `-Lifetime Persistent` when durable logs, HTTP readiness gates, visible terminals, or cross-session recovery are needed. Stop started jobs explicitly before finishing (or hand off their exact `id`, log path, and stop command), and run `reconcile` after an interrupted session.
