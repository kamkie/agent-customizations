# Trace a package or installed path on Yarn Classic

[Primary source](https://classic.yarnpkg.com/en/docs/cli/why#toc-query-argument)

```json
{
  "source": "YARN1-WHY",
  "revision": "Yarn Classic 1",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A project upgrade that changes the selected version or packaging.",
  "units": [
    {
      "id": "YARN1-WHY-U1",
      "locator": "toc-query-argument",
      "fact": "Classic's why command accepts a package name, package directory or file inside a package directory.",
      "scope": "Yarn Classic 1",
      "proposal": "Ask why the installed copy exists by using its path when the package name is ambiguous.",
      "caution": "Check the CI tree and actual artifact if the local installation differs.",
      "confidence": "high"
    }
  ]
}
```
