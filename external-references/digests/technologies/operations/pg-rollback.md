# PG-ROLLBACK

[PG-ROLLBACK-U1](https://www.postgresql.org/docs/16/sql-rollback.html)

```json
{
  "source": "PG-ROLLBACK",
  "revision": "16",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A change to the database version or the migration transaction boundary.",
  "units": [
    {
      "id": "PG-ROLLBACK-U1",
      "locator": "SQL-ROLLBACK",
      "fact": "ROLLBACK aborts the current transaction and discards its updates.",
      "scope": "16",
      "proposal": "Trigger a duplicate-key error in the transaction and verify both schema and original data.",
      "caution": "A previously committed migration needs a separate recovery path.",
      "confidence": "high"
    }
  ]
}
```
