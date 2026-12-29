# Replay a Yarn 4 install with an immutable lock

[Primary source](https://github.com/yarnpkg/berry/blob/@yarnpkg/cli/4.12.0/packages/plugin-essentials/sources/commands/install.ts#L47-L59)

```json
{
  "source": "YARN4-INSTALL",
  "revision": "Yarn CLI 4.12.0",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A project upgrade that changes the selected version or packaging.",
  "units": [
    {
      "id": "YARN4-INSTALL-U1",
      "locator": "L47-L59",
      "fact": "The install command aborts in immutable mode if it would change the lockfile.",
      "scope": "Yarn CLI 4.12.0",
      "proposal": "Use the owning project's version and immutable install command for a clean reproduction.",
      "caution": "A successful install does not prove packaged contents or the affected consumer behavior.",
      "confidence": "high"
    }
  ]
}
```
