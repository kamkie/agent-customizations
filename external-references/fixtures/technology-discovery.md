# Locate the build and packaged copy

Follow the [technology discovery workflow](../../packages/technologies/discovery.md)
in the repository that owns the report.

- For a Yarn 4 project, replay the lock according to
  [YARN4-INSTALL-U1](../digests/technologies/dependencies/yarn4-install.md).
  Trace paths across workspaces with
  [YARN4-WHY-U1](../digests/technologies/dependencies/yarn4-why.md).
- For a Yarn Classic project, apply
  [YARN1-INSTALL-U1](../digests/technologies/dependencies/yarn1-install.md)
  and inspect the named or path-specific copy using
  [YARN1-WHY-U1](../digests/technologies/dependencies/yarn1-why.md).
- For a Spring Boot executable JAR, compare the selected configuration
  with the nested libraries described by
  [SPRING-BOOT-JAR-U1](../digests/technologies/dependencies/spring-boot-jar.md).

As a control, retain an older packaged artifact while updating the source
graph. The artifact and any environment running it need distinct evidence.
This documented check needs an owning project, selected lock or Gradle
wrapper, and a release artifact.
