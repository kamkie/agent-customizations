# PYTEST-FIXTURE

[PYTEST-FIXTURE-U1](https://docs.pytest.org/en/8.3.x/reference/reference.html#pytest.fixture)

```json
{
  "source": "PYTEST-FIXTURE",
  "revision": "8.3.x",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A change to fixture scope, parallel execution or supported pytest versions.",
  "units": [
    {
      "id": "PYTEST-FIXTURE-U1",
      "locator": "pytest.fixture",
      "fact": "Fixture scope defaults to function. Yield fixtures support teardown.",
      "scope": "8.3.x",
      "proposal": "Run the two consumers in both orders and deliberately share the same list as a control.",
      "caution": "Inspect shared resources and setup failures separately.",
      "confidence": "high"
    }
  ]
}
```
