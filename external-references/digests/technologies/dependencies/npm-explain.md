# Trace duplicate packages with npm

[npm explain](https://docs.npmjs.com/cli/v11/commands/npm-explain/#description)

```json
{
  "source": "NPM-EXPLAIN",
  "revision": "npm CLI 11",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A change to the npm major, install strategy, workspace layout or lockfile that alters the reported paths.",
  "units": [
    {
      "id": "NPM-EXPLAIN-U1",
      "locator": "description",
      "fact": "The command explains dependency chains causing an installed package, and can target a node_modules folder.",
      "scope": "npm CLI 11 installed project",
      "proposal": "Inspect each duplicate path.",
      "caution": "It does not establish what is in a separately built artifact.",
      "confidence": "high"
    }
  ]
}
```
