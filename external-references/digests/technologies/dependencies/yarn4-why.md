# Trace Yarn 4 dependency paths across workspaces

[Primary source](https://github.com/yarnpkg/berry/blob/@yarnpkg/cli/4.12.0/packages/plugin-essentials/sources/commands/why.ts#L14-L29)

```json
{
  "source": "YARN4-WHY",
  "revision": "Yarn CLI 4.12.0",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A project upgrade that changes the selected version or packaging.",
  "units": [
    {
      "id": "YARN4-WHY-U1",
      "locator": "L14-L29",
      "fact": "The recursive why option reports dependency paths for each workspace.",
      "scope": "Yarn CLI 4.12.0",
      "proposal": "Inspect the workspace that produces the affected deliverable and trace every relevant path.",
      "caution": "The resolution report describes a project dependency graph. Inspect the built artifact independently.",
      "confidence": "high"
    }
  ]
}
```
