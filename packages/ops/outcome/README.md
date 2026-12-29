# Compare the user outcome

A release should reduce failed requests for the same service and population.
Compare the same query, filters, units and equal-length windows with enough
traffic and complete collection. A lower failure count with lower traffic
can hide a worse failure rate. The synthetic test uses a 2% acceptance
threshold, no regression against baseline and a 100-request minimum.
Use the owning project's acceptance criteria for a real deployment.

Run `node --test outcome/outcome.test.mjs` from the package root. The test
covers a passing candidate, a failed candidate, mismatched filters, a query
gap, insufficient traffic and a separately observed rollback. A successful
rollback does not make the candidate pass. Re-run the same user journey and
query after the actual recovery and preserve the candidate result.

For Prometheus 3.0, [query basics and staleness, PROM-QUERY-U1](https://github.com/prometheus/prometheus/blob/v3.0.0/docs/querying/basics.md#staleness)
explain why series may disappear. A missing series alone does not establish zero
errors or complete collection. Inspect query status, coverage and traffic.

## Exercise PromQL

From the package root, run `promtool test rules outcome/queries.yml`
with [promtool 3.0.0, PROM-RULES-U1](https://github.com/prometheus/prometheus/blob/v3.0.0/docs/configuration/unit_testing_rules.md). With Docker and the matching image available, the
equivalent PowerShell or POSIX shell command is

```sh
docker run --rm --network none --mount "type=bind,source=$PWD,target=/checks,readonly" --entrypoint /bin/promtool prom/prometheus:v3.0.0 test rules /checks/outcome/queries.yml
```

Expect `SUCCESS`. The [test series](queries.yml) yield a 1% failure rate,
an empty result for traffic below the threshold and two empty probe results.
Only the fixture itself tells us which sample went stale and which series
was missing. Real observation still needs collection evidence.
