# PROM-QUERY

[PROM-QUERY-U1](https://github.com/prometheus/prometheus/blob/v3.0.0/docs/querying/basics.md)

```json
{
  "source": "PROM-QUERY",
  "revision": "v3.0.0",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A change to staleness behavior, lookback, or the collection model.",
  "units": [
    {
      "id": "PROM-QUERY-U1",
      "locator": "staleness",
      "fact": "Stale series disappear from query results. A missing series leaves the measured value unknown.",
      "scope": "v3.0.0",
      "proposal": "Compare stale and never-present probes at the same instant alongside a healthy control.",
      "caution": "Check coverage and query status before interpreting an empty result.",
      "confidence": "high"
    }
  ]
}
```
