# Reading class versions at the failing boundary

[JVM-CLASS-U1](https://docs.oracle.com/javase/specs/jvms/se21/html/jvms-4.html#jvms-4.1)

```json
{
  "source": "JVM-CLASS",
  "revision": "Java SE 21",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A change of the minimum supported JVM or the artifact being loaded.",
  "units": [
    {
      "id": "JVM-CLASS-U1",
      "locator": "jvms-4.1",
      "fact": "Table 4.1-A gives class file major versions 61 for Java 17 and 65 for Java 21.",
      "scope": "Java Virtual Machine Specification, Java SE 21, section 4.1",
      "proposal": "Compare the failing class with the launcher using javap -verbose and java -version.",
      "caution": "A compatible major version alone cannot establish API, module or preview compatibility.",
      "confidence": "high"
    }
  ]
}
```
