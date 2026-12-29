# Source register

Each ID identifies a particular source and edition. The owner is the topic
that maintains the digest. The following links open the local readings.

- HTTP — [semantics](digests/shared/http-semantics.md) and [caching](digests/shared/http-caching.md)
- API contracts — [OpenAPI](digests/shared/openapi.md)
- Browser — [Fetch](digests/technologies/browser/fetch.md)
- Dependencies — [npm explain](digests/technologies/dependencies/npm-explain.md), [npm overrides](digests/technologies/dependencies/npm-override.md), [Gradle insight](digests/technologies/dependencies/gradle-insight.md), [Gradle constraints](digests/technologies/dependencies/gradle-constraint.md), [Gradle tools](digests/technologies/dependencies/gradle-tools.md), [JVM class versions](digests/technologies/dependencies/java-class.md), [npm ci](digests/technologies/dependencies/npm-ci.md)
- Dependency discovery — [SPRING-BOOT-JAR](digests/technologies/dependencies/spring-boot-jar.md), [YARN4-INSTALL](digests/technologies/dependencies/yarn4-install.md), [YARN4-WHY](digests/technologies/dependencies/yarn4-why.md), [YARN1-INSTALL](digests/technologies/dependencies/yarn1-install.md), [YARN1-WHY](digests/technologies/dependencies/yarn1-why.md)
- Code review — [Cursor deslop](digests/technologies/code-review/cursor-deslop.md)
- Verification — [pstack](digests/technologies/verification/pstack.md), [feature map](digests/technologies/verification/feature-map.md)
- Operations — [Kstack](digests/technologies/operations/kstack.md), [owner references](digests/technologies/operations/owner-reference.md), [events](digests/technologies/operations/event.md)
- Image and recovery — [Docker](digests/technologies/operations/image-digest.md), [rule tests](digests/technologies/operations/prom-rules.md), [pg_dump](digests/technologies/operations/pg-dump.md), [pg_restore](digests/technologies/operations/pg-restore.md)
- Recovery — [Prometheus](digests/technologies/operations/prom-query.md), [PostgreSQL](digests/technologies/operations/pg-rollback.md), [pytest](digests/technologies/operations/pytest-fixture.md)

```json
[
  {
    "id": "HTTP-SEM",
    "publisher": "IETF",
    "kind": "standard",
    "revision": "RFC 9110",
    "url": "https://www.rfc-editor.org/rfc/rfc9110.html",
    "owner": "HTTP"
  },
  {
    "id": "HTTP-CACHE",
    "publisher": "IETF",
    "kind": "standard",
    "revision": "RFC 9111",
    "url": "https://www.rfc-editor.org/rfc/rfc9111.html",
    "owner": "HTTP"
  },
  {
    "id": "OAS301",
    "publisher": "OpenAPI Initiative",
    "kind": "specification",
    "revision": "3.0.1",
    "url": "https://spec.openapis.org/oas/v3.0.1.html",
    "owner": "API contracts"
  },
  {
    "id": "FETCH",
    "publisher": "WHATWG",
    "kind": "living standard",
    "revision": "2026-12-21",
    "url": "https://fetch.spec.whatwg.org/",
    "owner": "Browser"
  },
  {
    "id": "NPM-EXPLAIN",
    "publisher": "npm",
    "kind": "documentation",
    "revision": "npm CLI 11",
    "url": "https://docs.npmjs.com/cli/v11/commands/npm-explain/",
    "owner": "Dependencies"
  },
  {
    "id": "NPM-OVERRIDE",
    "publisher": "npm",
    "kind": "documentation",
    "revision": "npm CLI 11",
    "url": "https://docs.npmjs.com/cli/v11/configuring-npm/package-json/",
    "owner": "Dependencies"
  },
  {
    "id": "GRADLE-INSIGHT",
    "publisher": "Gradle",
    "kind": "documentation",
    "revision": "v9.3.1",
    "url": "https://github.com/gradle/gradle/blob/v9.3.1/platforms/documentation/docs/src/docs/userguide/reference/dependency-management/declaring-dependencies/viewing_debugging_dependencies.adoc",
    "owner": "Dependencies"
  },
  {
    "id": "GRADLE-CONSTRAINT",
    "publisher": "Gradle",
    "kind": "documentation",
    "revision": "v9.3.1",
    "url": "https://github.com/gradle/gradle/blob/v9.3.1/platforms/documentation/docs/src/docs/userguide/reference/dependency-management/declaring-dependencies/dependency_constraints.adoc",
    "owner": "Dependencies"
  },
  {
    "id": "CURSOR-DESLOP",
    "publisher": "Cursor",
    "kind": "workflow",
    "revision": "b21ab167c8d6aad6e4d91bc0de429eedd49665ed",
    "url": "https://github.com/cursor/plugins/blob/b21ab167c8d6aad6e4d91bc0de429eedd49665ed/cursor-team-kit/skills/deslop/SKILL.md",
    "owner": "Code review"
  },
  {
    "id": "PSTACK-VERIFY",
    "publisher": "Cursor",
    "kind": "workflow",
    "revision": "21a2ea88a5d73022a8f8079f6a710399e343113b",
    "url": "https://github.com/cursor/plugins/blob/21a2ea88a5d73022a8f8079f6a710399e343113b/pstack/skills/create-verification-skill/SKILL.md",
    "owner": "Verification"
  },
  {
    "id": "ATLAS-FEATURES",
    "publisher": "poteto",
    "kind": "example",
    "revision": "d5abe70d0d8c671672b6cef4069363f26c488feb",
    "url": "https://github.com/poteto/verification-skill-example/blob/d5abe70d0d8c671672b6cef4069363f26c488feb/.cursor/skills/verify-atlas/references/features/README.md",
    "owner": "Verification"
  },
  {
    "id": "GRADLE-TOOLS",
    "publisher": "Gradle",
    "kind": "documentation",
    "revision": "v9.3.1",
    "url": "https://github.com/gradle/gradle/blob/v9.3.1/platforms/documentation/docs/src/docs/userguide/reference/platforms/jvm/toolchains.adoc",
    "owner": "Dependencies"
  },
  {
    "id": "JVM-CLASS",
    "publisher": "Oracle",
    "kind": "specification",
    "revision": "Java SE 21",
    "url": "https://docs.oracle.com/javase/specs/jvms/se21/html/jvms-4.html",
    "owner": "Dependencies"
  },
  {
    "id": "NPM-CI",
    "publisher": "npm",
    "kind": "documentation",
    "revision": "npm CLI 11",
    "url": "https://docs.npmjs.com/cli/v11/commands/npm-ci/",
    "owner": "Dependencies"
  },
  {
    "id": "KSTACK-EVENTS",
    "publisher": "Kubetail",
    "kind": "workflow",
    "revision": "0cf308a8154d7235fde838c0e8742e0b0f6ab745",
    "url": "https://github.com/kubetail-org/kstack/blob/0cf308a8154d7235fde838c0e8742e0b0f6ab745/README.md",
    "owner": "Operations"
  },
  {
    "id": "K8S-OWNER",
    "publisher": "Kubernetes",
    "kind": "API",
    "revision": "v0.35.0",
    "url": "https://github.com/kubernetes/apimachinery/blob/v0.35.0/pkg/apis/meta/v1/types.go",
    "owner": "Operations"
  },
  {
    "id": "K8S-EVENT",
    "publisher": "Kubernetes",
    "kind": "API",
    "revision": "v0.35.0",
    "url": "https://github.com/kubernetes/api/blob/v0.35.0/events/v1/types.go",
    "owner": "Operations"
  },
  {
    "id": "SPRING-BOOT-JAR",
    "publisher": "Spring",
    "kind": "documentation",
    "revision": "Spring Boot 3.5.16",
    "url": "https://docs.spring.io/spring-boot/3.5/specification/executable-jar/nested-jars.html",
    "owner": "Dependencies"
  },
  {
    "id": "YARN4-INSTALL",
    "publisher": "Yarn",
    "kind": "documentation",
    "revision": "Yarn CLI 4.12.0",
    "url": "https://github.com/yarnpkg/berry/blob/@yarnpkg/cli/4.12.0/packages/plugin-essentials/sources/commands/install.ts",
    "owner": "Dependencies"
  },
  {
    "id": "YARN4-WHY",
    "publisher": "Yarn",
    "kind": "documentation",
    "revision": "Yarn CLI 4.12.0",
    "url": "https://github.com/yarnpkg/berry/blob/@yarnpkg/cli/4.12.0/packages/plugin-essentials/sources/commands/why.ts",
    "owner": "Dependencies"
  },
  {
    "id": "YARN1-INSTALL",
    "publisher": "Yarn",
    "kind": "documentation",
    "revision": "Yarn Classic 1",
    "url": "https://classic.yarnpkg.com/en/docs/cli/install",
    "owner": "Dependencies"
  },
  {
    "id": "YARN1-WHY",
    "publisher": "Yarn",
    "kind": "documentation",
    "revision": "Yarn Classic 1",
    "url": "https://classic.yarnpkg.com/en/docs/cli/why",
    "owner": "Dependencies"
  },
  {
    "id": "PROM-QUERY",
    "publisher": "Prometheus",
    "kind": "documentation",
    "revision": "v3.0.0",
    "url": "https://github.com/prometheus/prometheus/blob/v3.0.0/docs/querying/basics.md",
    "owner": "Operations"
  },
  {
    "id": "PG-ROLLBACK",
    "publisher": "PostgreSQL",
    "kind": "documentation",
    "revision": "16",
    "url": "https://www.postgresql.org/docs/16/sql-rollback.html",
    "owner": "Operations"
  },
  {
    "id": "PYTEST-FIXTURE",
    "publisher": "pytest",
    "kind": "documentation",
    "revision": "8.3.x",
    "url": "https://docs.pytest.org/en/8.3.x/reference/reference.html",
    "owner": "Operations"
  },
  {
    "id": "IMAGE-DIGEST",
    "publisher": "Docker",
    "kind": "documentation",
    "revision": "CLI documentation 2026-12-29",
    "url": "https://docs.docker.com/reference/cli/docker/image/pull/",
    "owner": "Operations"
  },
  {
    "id": "PG-DUMP",
    "publisher": "PostgreSQL",
    "kind": "documentation",
    "revision": "16",
    "url": "https://www.postgresql.org/docs/16/app-pgdump.html",
    "owner": "Operations"
  },
  {
    "id": "PG-RESTORE",
    "publisher": "PostgreSQL",
    "kind": "documentation",
    "revision": "16",
    "url": "https://www.postgresql.org/docs/16/app-pgrestore.html",
    "owner": "Operations"
  },
  {
    "id": "PROM-RULES",
    "publisher": "Prometheus",
    "kind": "documentation",
    "revision": "v3.0.0",
    "url": "https://github.com/prometheus/prometheus/blob/v3.0.0/docs/configuration/unit_testing_rules.md",
    "owner": "Operations"
  }
]
```
