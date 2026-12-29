# Where npm reads an override

[Root override semantics](https://docs.npmjs.com/cli/v11/configuring-npm/package-json/#overrides)

```json
{
  "source": "NPM-OVERRIDE",
  "revision": "npm CLI 11",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A change to npm override precedence or dependency packaging.",
  "units": [
    {
      "id": "NPM-OVERRIDE-U1",
      "locator": "overrides",
      "fact": "Overrides are considered in the root package.json. Workspace overrides are not used in dependency tree resolution.",
      "scope": "npm CLI 11 resolution",
      "proposal": "Inspect the root override and resulting tree.",
      "caution": "Published packages can dictate resolution. Verify the installed result.",
      "confidence": "high"
    }
  ]
}
```
