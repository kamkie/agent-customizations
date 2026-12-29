# Isolate test fixtures

If a test passes alone and fails after another test, compare the state each
receives and whether cleanup ran. A shared mutable fixture can make a product
appear broken or hide a real failure. Prefer fresh state for each independent
case, and exercise both orders and a deliberately shared negative control.

[pytest 8.3 fixture reference, PYTEST-FIXTURE-U1](https://docs.pytest.org/en/8.3.x/reference/reference.html#pytest.fixture)
documents function scope as the default and yield teardown. The project's own
fixture scopes, setup failures and external resources still need inspection.
Run `node --test fixtures/fixtures.test.mjs` from the package root to model
both orders. To exercise [real pytest fixtures](test_isolation.py), run
these commands with pytest installed.

```sh
pytest -q -p no:cacheprovider fixtures/test_isolation.py
pytest -q -p no:cacheprovider fixtures/test_isolation.py::test_empty fixtures/test_isolation.py::test_write
```

Expect three passing cases including the detected shared-state failure,
then two passes in reverse order. Repeat the affected tests with their real
fixtures in the owning project.
