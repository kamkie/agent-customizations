# Separating compilation from the runtime

[GRADLE-TOOLS-U1](https://github.com/gradle/gradle/blob/v9.3.1/platforms/documentation/docs/src/docs/userguide/reference/platforms/jvm/toolchains.adoc#L63-L89) · [GRADLE-TOOLS-U2](https://github.com/gradle/gradle/blob/v9.3.1/platforms/documentation/docs/src/docs/userguide/reference/platforms/jvm/toolchains.adoc#L278-L287)

```json
{
  "source": "GRADLE-TOOLS",
  "revision": "v9.3.1",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A change to the build JVM, toolchain, compiler options or application launcher.",
  "units": [
    {
      "id": "GRADLE-TOOLS-U1",
      "locator": "L63-L89",
      "fact": "The release option limits the compilation target and platform APIs. It does not choose the JDK.",
      "scope": "Gradle v9.3.1 Java compilation",
      "proposal": "Compare the selected compiler and release with the class versions in the dependency.",
      "caution": "Compiling the consuming module does not rewrite a dependency JAR.",
      "confidence": "high"
    },
    {
      "id": "GRADLE-TOOLS-U2",
      "locator": "L278-L287",
      "fact": "Gradle exposes a Java launcher for JavaExec and Test separately from the compiler.",
      "scope": "Gradle v9.3.1 JVM tasks",
      "proposal": "Run the affected path with the JVM used to launch the application.",
      "caution": "A test task and an application launcher can use different JDKs.",
      "confidence": "high"
    }
  ]
}
```
