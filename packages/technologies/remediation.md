# Choose the smallest intervention that reaches the affected copy

Keep baseline evidence and run the same behavior check in both versions.
For a breaking upgrade also retain an adjacent consumer check and a
known-working set of manifests, locks, build settings and launcher versions
to replay during recovery.

| Observation | Candidate change | Discriminating check |
| --- | --- | --- |
| Current declared range already allows a fix | Targeted lock refresh | Clean replay selects the fixed release at each affected path. Unrelated churn is explained. |
| A direct version, platform or parent pins the copy | Coordinated update of the owning declaration or platform | Explain the selection, compare the affected consumer and package the release output. |
| A duplicate survives the direct update | Update the parent or replace its bundled copy via a new parent release | Resolve and exercise both paths. Inspect the shipped copy in each packaging target. |
| Vendor claims a backport under an older upstream version | Verify the vendor advisory for the installed distribution and exact build, with package provenance | A different build or conventional version match leaves the result unverified. |
| Parent or peer range breaks | Move the coupled host, plugin, platform or runtime together, or select a compatible fixed parent | Frozen install, project build and affected invocation pass. Replay the previous set for recovery. |
| No verified fix is available | Evaluate replacement or containment with the service/security owner and assign a revisit trigger | Record remaining copies, observed mitigation and residual exposure. |
| Artifact carries the fix while an environment is stale | Follow the authorized release path and obtain a fresh inventory for the running identity | Compare each required environment with the candidate. Keep stale or missing environments open. |

If evaluating a temporary override, check the project package manager and
root manifest. Confirm that every affected path honors it and exercise the
parent. Track the reason and removal condition. npm's
[overrides rule](https://docs.npmjs.com/cli/v11/configuring-npm/package-json/#overrides)
is registered as NPM-OVERRIDE-U1. Compare Gradle constraints with the selected
configuration, including strict versions that can make resolution fail
([GRADLE-CONSTRAINT-U1](https://github.com/gradle/gradle/blob/v9.3.1/platforms/documentation/docs/src/docs/userguide/reference/dependency-management/declaring-dependencies/dependency_constraints.adoc)).

For a JVM upgrade, compare the build JVM, Kotlin/Java toolchain, bytecode
target and intended deployment runtime. Exercise the packaged artifact on
that runtime. Use the project framework's release-specific requirements
and migration guide. For a React upgrade, check the host/rendering pair,
framework or bundler plugins, TypeScript and typings, testing renderer and
application entry points. Run type/build and targeted UI checks. Include
server startup or hydration where the project uses them.
