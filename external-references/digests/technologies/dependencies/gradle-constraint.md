# What a Gradle constraint changes

[How constraints participate in resolution](https://github.com/gradle/gradle/blob/v9.3.1/platforms/documentation/docs/src/docs/userguide/reference/dependency-management/declaring-dependencies/dependency_constraints.adoc#L23-L29)

```json
{
  "source": "GRADLE-CONSTRAINT",
  "revision": "v9.3.1",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A change to the platform, strict version declaration or Gradle version.",
  "units": [
    {
      "id": "GRADLE-CONSTRAINT-U1",
      "locator": "L23-L29",
      "fact": "A constraint participates in version selection without adding the module and is not strict by default.",
      "scope": "Gradle v9.3.1",
      "proposal": "Check the constraint and selected version.",
      "caution": "A constraint does nothing when the module is absent.",
      "confidence": "high"
    }
  ]
}
```
