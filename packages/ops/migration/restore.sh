#!/bin/sh
# Run as the database user in the disposable PostgreSQL image in README.md.
set -eu
work=$(mktemp -d)
export PGHOST="$work"
export PGDATA="$work/db"
export PGDATABASE=postgres

initdb -D "$PGDATA" >/dev/null
pg_ctl -D "$PGDATA" -o "-c listen_addresses= -k $work" -w start >/dev/null
trap 'pg_ctl -D "$PGDATA" -m fast -w stop >/dev/null' EXIT

sql() {
    psql -X -v ON_ERROR_STOP=1 -At "$@"
}
sql -c "CREATE TABLE sample (id int PRIMARY KEY, label text);
        INSERT INTO sample VALUES (1, 'original');"
pg_dump -Fc -f "$work/before.dump"
if sql -v VERBOSITY=verbose -c "
    BEGIN;
    ALTER TABLE sample ADD COLUMN marker text;
    INSERT INTO sample VALUES (1, 'duplicate', 'x');
    COMMIT;" 2>"$work/error"; then
    echo "Expected the duplicate key to abort the migration" >&2
    exit 1
fi
grep -q '23505' "$work/error" || { cat "$work/error" >&2; exit 1; }
test "$(sql -c "SELECT count(*) FROM information_schema.columns
    WHERE table_name='sample' AND column_name='marker'")" = 0
test "$(sql -c "SELECT label FROM sample WHERE id=1")" = original
echo "Failed migration rolled back"

sql -c "DELETE FROM sample"
test "$(sql -c "SELECT count(*) FROM sample")" = 0
createdb restored
pg_restore --exit-on-error -d restored "$work/before.dump"
test "$(sql -d restored -c "SELECT id || ':' || label FROM sample")" = '1:original'
test "$(sql -c "SELECT count(*) FROM sample")" = 0
echo "Restored the original row in an independent database"
