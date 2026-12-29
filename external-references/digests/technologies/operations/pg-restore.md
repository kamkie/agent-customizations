# PG-RESTORE

[PG-RESTORE-U1](https://www.postgresql.org/docs/16/app-pgrestore.html#APP-PGRESTORE-DESCRIPTION)

```json
{
  "source": "PG-RESTORE",
  "revision": "16",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A change to backup tooling, privileges or the expected restoration target.",
  "units": [
    {
      "id": "PG-RESTORE-U1",
      "locator": "APP-PGRESTORE-DESCRIPTION",
      "fact": "pg_restore can rebuild database objects and data from an archive. Its exit-on-error option stops at the first SQL failure.",
      "scope": "PostgreSQL 16",
      "proposal": "Restore to a separate database with exit-on-error and compare the affected row with the original.",
      "caution": "An individual row check leaves the rest of the user journey and recovery time unmeasured.",
      "confidence": "high"
    }
  ]
}
```
