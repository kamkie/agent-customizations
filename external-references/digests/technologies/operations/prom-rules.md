# PROM-RULES

[PROM-RULES-U1](https://github.com/prometheus/prometheus/blob/v3.0.0/docs/configuration/unit_testing_rules.md#test-file-format)

```json
{
  "source": "PROM-RULES",
  "revision": "v3.0.0",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A query, threshold, evaluation interval or Prometheus version change.",
  "units": [
    {
      "id": "PROM-RULES-U1",
      "locator": "test-file-format",
      "fact": "promtool can evaluate a PromQL expression over supplied series at a chosen time and compare the returned samples.",
      "scope": "Prometheus v3.0.0",
      "proposal": "Supply healthy, sparse and stale inputs and check both calculated values and empty results.",
      "caution": "Synthetic samples cannot establish the completeness of collection in a running service.",
      "confidence": "high"
    }
  ]
}
```
