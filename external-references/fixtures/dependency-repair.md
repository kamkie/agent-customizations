# Dependency repair comparison

Use a synthetic project or a named report and record its advisory, component,
version, scanner data, artifact and environment. Capture the old result and
repeat the same checks after a candidate repair. Record tool versions and the
actual commands so another person can replay them.

1. For npm, install from the project lockfile and run `npm explain <package>`.
   Compare every matching path, including a specified `node_modules` path
   ([NPM-EXPLAIN-U1](../digests/technologies/dependencies/npm-explain.md)).
   If evaluating an override, inspect the root manifest and resulting tree
   ([NPM-OVERRIDE-U1](../digests/technologies/dependencies/npm-override.md)).
2. For Gradle, run
   `./gradlew dependencyInsight --dependency <group:name> --configuration <configuration>`
   for each relevant configuration and note
   selection reasons ([GRADLE-INSIGHT-U1](../digests/technologies/dependencies/gradle-insight.md)).
   Compare the declared constraint with the selected version
   ([GRADLE-CONSTRAINT-U1](../digests/technologies/dependencies/gradle-constraint.md)).
3. Rebuild and inspect the actual artifact. Run affected behavior and compare
   equivalent reports. If a second copy remains affected, the repair is open.
   A vendor-confirmed backport requires evidence for the exact distribution.
   An unavailable fix needs a recorded owner, mitigation and revisit trigger.

As a control, fix a build dependency while keeping a separately packaged
runtime copy unchanged. Record the unresolved versions and environments.
The deployment owner can check the running digest against the new inventory.
