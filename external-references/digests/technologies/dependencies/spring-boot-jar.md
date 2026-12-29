# Find libraries in a Spring Boot executable JAR

[Primary source](https://docs.spring.io/spring-boot/3.5/specification/executable-jar/nested-jars.html#appendix.executable-jar.nested-jars.jar-structure)

```json
{
  "source": "SPRING-BOOT-JAR",
  "revision": "Spring Boot 3.5.16",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A project upgrade that changes the selected version or packaging.",
  "units": [
    {
      "id": "SPRING-BOOT-JAR-U1",
      "locator": "appendix.executable-jar.nested-jars.jar-structure",
      "fact": "The Boot Loader-compatible executable JAR layout puts nested dependencies under BOOT-INF/lib.",
      "scope": "Spring Boot 3.5.16",
      "proposal": "Inspect the actual executable archive produced by the release build.",
      "caution": "A plain or shaded JAR has a different layout. Filename inspection alone does not establish exact component provenance.",
      "confidence": "high"
    }
  ]
}
```
