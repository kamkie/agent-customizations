# Discover the owning build

Start with the exact report or upgrade request. Identify the repository,
workspace or Gradle project, current revision, candidate, CI entry point
and release artifact. Record the report date, advisory, scanner and data
edition when applicable. Check for an existing bot change. Locate the
build, app and image owners when those are separate.

## Java or Kotlin, Gradle and Spring

- Start at the wrapper and settings. Read `gradle/wrapper/gradle-wrapper.properties`,
  `settings.gradle[.kts]`, relevant `build.gradle[.kts]`, version catalogs
  such as `gradle/libs.versions.toml`, included builds and convention
  plugins. Inspect lockfiles, platform/BOM constraints and dependency
  management plugins used by the target.
- Compare `./gradlew --version` with the toolchain and release settings for
  Java or Kotlin, the smoke-test launcher, CI JDK and image or service
  runtime. Obtain the actual wrapper, project path, artifact and tasks
  from CI. On Windows run `gradlew.bat` from the project root.
- Map compile, test, production runtime and build logic separately. Inspect
  the release project's runtime classpath and any relevant variant-specific
  configuration. Buildscript/plugin dependencies and included builds need
  their own reports. One project's graph can miss the owner of the alert.

For a service named `:service` resolving `lab:leaf`, a starting comparison
is below. Replace those sample identifiers with the discovered values.

```sh
./gradlew :service:dependencyInsight --dependency lab:leaf --configuration runtimeClasspath
./gradlew :service:dependencyInsight --dependency lab:leaf --configuration testRuntimeClasspath
./gradlew :service:buildEnvironment
```

Save the selected version, paths and reasons per configuration
([GRADLE-INSIGHT-U1](https://github.com/gradle/gradle/blob/v9.3.1/platforms/documentation/docs/src/docs/userguide/reference/dependency-management/declaring-dependencies/viewing_debugging_dependencies.adoc#L124-L146)).
Check which path contributes to the actual Boot JAR, thin JAR, distribution
or container. For a Boot executable JAR, run `jar tf <artifact.jar>` and
inspect the nested libraries under `BOOT-INF/lib`. Correlate filenames with
component metadata and confirm any repackaged copies against the archive
inventory ([SPRING-BOOT-JAR-U1](https://docs.spring.io/spring-boot/3.5/specification/executable-jar/nested-jars.html#appendix.executable-jar.nested-jars.jar-structure)).

## TypeScript, React, npm and Yarn

- Find the workspace root, `package.json` scripts, `packageManager`,
  workspaces, lockfile, Node version or image, `.npmrc`, `.yarnrc.yml` or
  Yarn Classic configuration. Follow CI and the published build recipe
  if several lockfiles or entry points appear. Record the selected Node
  and package-manager versions.
- Trace the build and verification from the affected workspace. Read
  `tsconfig.json` and inherited settings, bundler/framework config,
  browser and server entry points, test scripts and distribution output.
  Record whether React runs in a browser bundle, server runtime or both.
- Replay the owning project's frozen install with its usual flags and
  lifecycle steps in a disposable checkout. For npm with a lock, start
  from `npm ci`, then use `npm ls lab-leaf --all` and `npm explain lab-leaf`
  with the real package name. Explain a particular path when two copies
  have the same name
  ([NPM-EXPLAIN-U1](https://docs.npmjs.com/cli/v11/commands/npm-explain/)).
- For Yarn 4, start from `yarn install --immutable` and use
  `yarn why lab-leaf --recursive` for the workspace paths. Identify PnP
  versus the node-modules linker from project configuration. For Yarn
  Classic, use the project's `yarn install --frozen-lockfile` and
  `yarn why lab-leaf`. Use the version from the project
  ([YARN4-INSTALL-U1](https://github.com/yarnpkg/berry/blob/@yarnpkg/cli/4.12.0/packages/plugin-essentials/sources/commands/install.ts#L47-L59),
  [YARN4-WHY-U1](https://github.com/yarnpkg/berry/blob/@yarnpkg/cli/4.12.0/packages/plugin-essentials/sources/commands/why.ts#L14-L29),
  [YARN1-INSTALL-U1](https://classic.yarnpkg.com/en/docs/cli/install#toc-yarn-install-frozen-lockfile),
  [YARN1-WHY-U1](https://classic.yarnpkg.com/en/docs/cli/why#toc-query-argument)).
- Check the production browser assets using the bundler's module report
  or a package inventory tied to the artifact. For a server, inspect the
  installed modules or PnP distribution and the final image. A dependency
  used only during compilation can still affect build integrity even if
  it never ships.
