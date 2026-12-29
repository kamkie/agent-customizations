# Replaying a peer upgrade from the lock

[NPM-CI-U1](https://docs.npmjs.com/cli/v11/commands/npm-ci/#strict-peer-deps) · [NPM-CI-U2](https://docs.npmjs.com/cli/v11/commands/npm-ci/#description)

```json
{
  "source": "NPM-CI",
  "revision": "npm CLI 11",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A change to npm, peer requirements, lockfile format or installation flags.",
  "units": [
    {
      "id": "NPM-CI-U1",
      "locator": "strict-peer-deps",
      "fact": "With strict peer checking enabled and legacy peer handling off, a peer conflict makes installation fail.",
      "scope": "npm CLI 11 strict-peer-deps",
      "proposal": "Test both the plugin and the host when their compatibility ranges change.",
      "caution": "A root dependency conflict may already fail with the default settings.",
      "confidence": "high"
    },
    {
      "id": "NPM-CI-U2",
      "locator": "description",
      "fact": "A clean install requires a matching lock. It leaves the manifest and lock unchanged.",
      "scope": "npm CLI 11 ci",
      "proposal": "Reproduce the install with the original tree-shaping options and then exercise the plugin.",
      "caution": "A successful install does not show that the selected versions work together.",
      "confidence": "high"
    }
  ]
}
```
