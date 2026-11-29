## Target integration (GitHub Copilot)

- No managed lifecycle hooks are installed for GitHub Copilot.
- Pass `-SessionId <id>` explicitly on every `Invoke-SessionLedger.ps1` invocation using a stable identifier for the current session.
- Run `show -Compact` manually before ending each turn to verify `**Not done:**` and `**Next:**`, and run `clear -SessionId <id>` when the session finishes so stale ledger files do not accumulate.
