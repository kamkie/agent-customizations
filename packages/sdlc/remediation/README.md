# Establish a dependency repair

Start with the reported component, advisory, scanner data revision and the
affected build or environment. Check whether a bot or another owner already
has a candidate. Agree on the behavior most likely to break when upgrading.

## Trace the selected version

- **npm.** Inspect the lockfile and installed tree. Run
  `npm explain <package>` for the chain and repeat with a particular installed
  path for a duplicate. Compare the direct and nested copies, including bundled
  dependencies. A root override can change resolution. Check its effect on
  the paths that shipped. [npm 11 explain](https://docs.npmjs.com/cli/v11/commands/npm-explain/)
  and [overrides](https://docs.npmjs.com/cli/v11/configuring-npm/package-json/#overrides)
- **Gradle.** Use the project's wrapper and module. Run
  `./gradlew dependencyInsight --dependency <group:name> --configuration <name>`
  for each affected configuration. Inspect the selected version and why it
  won, including platform constraints. An incompatible strict constraint can
  make resolution fail. [Dependency reports](https://docs.gradle.org/current/userguide/viewing_debugging_dependencies.html)
  and [constraints](https://docs.gradle.org/current/userguide/dependency_constraints.html)
- **Built and deployed copies.** Inspect the actual archive or image and its
  inventory. Match the deployed digest. A successful build can coexist with
  an affected running version.

Try the smallest compatible change, such as a lock refresh, direct bump,
parent or platform update, replacement or image rebuild. Recreate the
resolution with the project's tools. Inspect the diff, exercise the affected
behavior, and rescan comparable inputs with the relevant scanner configuration.
For a backport, check the vendor statement against the exact distribution.
For an unavailable fix, record remaining exposure, mitigation, owner and the
event that should trigger a new check.

## Show what changed

Link the report, resolved paths, candidate revision and test results in the
existing change. Distinguish repaired source, verified artifact and deployed
environment. When rollout is in scope, compare the released digest with the
next usable inventory. A rollback to a vulnerable version reopens exposure.

Run `node --test repair.test.mjs` from this directory. The [six synthetic
cases](repair.test.mjs) compare observations across duplicate paths, one
backport, build versus runtime, a parent constraint, an unavailable fix and
a stale deployment inventory. The examples exercise evidence interpretation.
They use invented versions and run without a package manager or scanner.

Recheck these commands when the wrapper, package manager, lock format or
inventory provider changes.
