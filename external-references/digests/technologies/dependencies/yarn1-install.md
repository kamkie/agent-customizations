# Replay a Yarn Classic install without rewriting its lock

[Primary source](https://classic.yarnpkg.com/en/docs/cli/install#toc-yarn-install-frozen-lockfile)

```json
{
  "source": "YARN1-INSTALL",
  "revision": "Yarn Classic 1",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A project upgrade that changes the selected version or packaging.",
  "units": [
    {
      "id": "YARN1-INSTALL-U1",
      "locator": "toc-yarn-install-frozen-lockfile",
      "fact": "Classic's frozen-lockfile flag fails an install that would need a lockfile update.",
      "scope": "Yarn Classic 1",
      "proposal": "Apply the Classic command only to the project selecting Yarn 1.",
      "caution": "Preserve the other install flags from the owning build.",
      "confidence": "high"
    }
  ]
}
```
