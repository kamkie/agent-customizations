# Explain the selected Gradle version

[The dependency insight report](https://github.com/gradle/gradle/blob/v9.3.1/platforms/documentation/docs/src/docs/userguide/reference/dependency-management/declaring-dependencies/viewing_debugging_dependencies.adoc#L124-L146)

```json
{
  "source": "GRADLE-INSIGHT",
  "revision": "v9.3.1",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A wrapper update, new configuration, plugin or platform that changes resolution.",
  "units": [
    {
      "id": "GRADLE-INSIGHT-U1",
      "locator": "L124-L146",
      "fact": "dependencyInsight reports the origin and reason for selection of a dependency within one configuration.",
      "scope": "Gradle v9.3.1",
      "proposal": "Inspect every relevant configuration.",
      "caution": "One configuration does not establish another configuration or packaged artifact.",
      "confidence": "high"
    }
  ]
}
```
