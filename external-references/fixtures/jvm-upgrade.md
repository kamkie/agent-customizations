# Which Java version has to change?

Use a small Java application with a plain local JAR dependency. A local JAR
lets the experiment reach the launcher even when published variant metadata
would have ruled out this combination earlier.

1. Record the wrapper and build JVM with `./gradlew --version`. Record the
   compiler, its release setting, the launcher for the application smoke
   task and the runtime that will receive the artifact. These can differ
   ([GRADLE-TOOLS-U1](../digests/technologies/dependencies/gradle-tools.md),
   [GRADLE-TOOLS-U2](../digests/technologies/dependencies/gradle-tools.md)).
2. Build two versions of a library with the same method signature. Return
   the first element using `List.get(0)` with `javac --release 17`, then
   `List.getFirst()` with `--release 21`. Package the classes with `jar`.
   Use a JDK 25 compiler and a consumer with `options.release = 17`.
3. With the first JAR, execute a `JavaExec` task on Java 17 that calls the
   method with a nonempty list and checks the value. Swap in the second
   JAR. Repeat compilation and execution separately.
4. Inspect the class named in the error with
   `javap -verbose -classpath <jar> <qualified-name>`. Check its major
   version against the launcher's range
   ([JVM-CLASS-U1](../digests/technologies/dependencies/java-class.md)).
5. Keep the application target at 17 and repeat the failing invocation
   with a Java 21 launcher. Restore the first JAR and Java 17 launcher,
   then verify the original result.

If the deployment must stay on 17, look for a compatible artifact. If moving
the runtime, exercise the packaged service on the intended image too. Review
[resolved and shipped copies](dependency-repair.md) for a dependency alert.
