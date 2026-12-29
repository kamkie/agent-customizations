# PG-DUMP

[PG-DUMP-U1](https://www.postgresql.org/docs/16/app-pgdump.html#PG-DUMP-DESCRIPTION)

```json
{
  "source": "PG-DUMP",
  "revision": "16",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A PostgreSQL major upgrade, format change or new cross-database dependency.",
  "units": [
    {
      "id": "PG-DUMP-U1",
      "locator": "PG-DUMP-DESCRIPTION",
      "fact": "A custom archive produced by pg_dump can be restored using pg_restore.",
      "scope": "PostgreSQL 16",
      "proposal": "Take an archive before changing the test row and keep it outside the database being changed.",
      "caution": "Dumping one database leaves cluster-wide roles and other shared objects outside the archive.",
      "confidence": "high"
    }
  ]
}
```
