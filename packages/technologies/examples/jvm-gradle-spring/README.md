# Java, Gradle and Spring

**Question.** Does a coordinated runtime or dependency change reach the
application that will ship?

## Project example

If a Spring service reports a library in both an included build and
`:service:runtimeClasspath`, compare both graphs before changing the
declaration. For the service, capture `dependencyInsight` on
`runtimeClasspath`, run the release build and find the corresponding
library under `BOOT-INF/lib` of the selected Boot JAR. Test the affected
entry point by starting that JAR on the intended JDK/image. A change to
the included build alone can leave a different library in the service.

If the report cites a vendor backport, compare the bulletin with the
exact distribution and nested build. Repackaging or an older deployment
can change the conclusion. Record the built artifact independently of
what is serving in each required environment.

## Offline evidence tests

From this example directory run `node --test proof.test.mjs` with Node
20+. The recorded observations exercise exact-build backport validation,
no-fix follow-up, separate build/runtime copies and an old production
artifact alongside current UAT. These are fixture-tested decisions.

## Run the Java launcher experiment

Use PowerShell 7, a local Gradle 9.9.4 executable, JDK 25 as the running
build JDK and its `javac` and `jar` on PATH, plus local JDK 17 and 21
installations. Set the four variables to absolute paths for this machine.
The output directory must already exist and can be private scratch.

```powershell
./upgrade.ps1 -Gradle $gradleExecutable -Jdk17 $jdk17 -Jdk21 $jdk21 -OutputDirectory $scratch
```

The runner creates a new fixture and Gradle home under that directory.
It uses only local JARs, prints commands' observations, and saves each
Gradle run's output under the printed fixture path. The app calls a library
method with identical signatures in both versions.

| Library / app target / launcher | Expected observation |
| --- | --- |
| 1 / 17 / 17 | Behavior passes on 17 |
| 2 / 17 / 17 | Compilation succeeds, launcher rejects library bytecode |
| 2 / 21 / 17 | Compilation succeeds, launcher rejects application bytecode |
| 2 / 17 / 21 | Behavior passes on 21 with the previous app target |
| 2 / 21 / 21 | Behavior passes on 21 |
| 1 restored / 17 / 17 | Baseline behavior restored |

Observed with Gradle 9.9.4 and Zulu JDKs 25.0.3, 17.0.19 and 21.0.11.
The version-2 library uses class-file major 65, while the Java 17
launcher accepts up to 61. The experiment exercises a plain JAR with
an explicit JavaExec launcher. A published dependency can carry variant
metadata that causes an earlier failure. No Spring framework, container
or deployed environment participates in the fixture.

Refresh the project-selected wrapper and toolchain readings on upgrade
([GRADLE-TOOLS-U1 and GRADLE-TOOLS-U2](https://github.com/gradle/gradle/blob/v9.3.1/platforms/documentation/docs/src/docs/userguide/reference/platforms/jvm/toolchains.adoc),
[JVM-CLASS-U1](https://docs.oracle.com/javase/specs/jvms/se21/html/jvms-4.html)).
