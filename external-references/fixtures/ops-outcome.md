# Evidence for a release outcome

Start with the candidate and the affected workload. Match its controller
through [K8S-OWNER-U1](../digests/technologies/operations/owner-reference.md)
and compare immutable image references under
[IMAGE-DIGEST-U1](../digests/technologies/operations/image-digest.md).

Three independent [operations examples](../../packages/ops/README.md)
exercise the remaining evidence.

- Compare a stale and a missing series using
  [PROM-QUERY-U1](../digests/technologies/operations/prom-query.md) and
  [PROM-RULES-U1](../digests/technologies/operations/prom-rules.md) in
  the [query tests](../../packages/ops/outcome/queries.yml).
- In the [database rehearsal](../../packages/ops/migration/restore.sh),
  [PG-ROLLBACK-U1](../digests/technologies/operations/pg-rollback.md)
  covers the open transaction. After a committed deletion, check the
  backup and restore with
  [PG-DUMP-U1](../digests/technologies/operations/pg-dump.md) and
  [PG-RESTORE-U1](../digests/technologies/operations/pg-restore.md).
- Compare fresh state with a shared list in the
  [fixture examples](../../packages/ops/fixtures/test_isolation.py) using
  [PYTEST-FIXTURE-U1](../digests/technologies/operations/pytest-fixture.md).

These checks use synthetic data. Record versions, coverage and actual
recovery in the owning environment.
