# Migration and recovery

Before a migration, identify the database version, current schema, application
versions that may run during rollout and rollback, backup or restore point,
recovery owner and a representative read/write journey. Test the migration and
recovery on disposable data with the actual migration tool. Confirm locks,
nontransactional operations, external side effects and restore duration using
that tool and database version.

[PostgreSQL 16 ROLLBACK, PG-ROLLBACK-U1](https://www.postgresql.org/docs/16/sql-rollback.html)
aborts the current transaction. Recovery after commit needs a verified
reverse migration or restore and a compatible application. Check the user
data as well as the schema version.

Run `node --test migration/migration.test.mjs` from the package root. This
in-memory model contrasts an aborted transaction, a committed migration and a
restore. Verify recovery with the project's schema and representative data,
then repeat the user journey.

## Rehearse on PostgreSQL 16

The example uses a [custom archive, PG-DUMP-U1](https://www.postgresql.org/docs/16/app-pgdump.html)
and [restore with exit-on-error, PG-RESTORE-U1](https://www.postgresql.org/docs/16/app-pgrestore.html).
The [shell example](restore.sh) starts a fresh local database in a disposable
container. From the package root with the PostgreSQL 16 Alpine image available,
run the following command using PowerShell or a POSIX shell.

```sh
docker run --rm --network none --user postgres --mount "type=bind,source=$PWD,target=/checks,readonly" --entrypoint sh postgres:16-alpine /checks/migration/restore.sh
```

Expect a duplicate key to abort the migration and its marker column to
disappear. The example then commits a deletion, restores the backup into
another database and checks the original row there. The source stays empty.
This exercise leaves application compatibility and restore duration open.
