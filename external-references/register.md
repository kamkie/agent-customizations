# Source register

Each ID identifies a particular source and edition. The owner is the topic
that maintains the digest. The following links open the local readings.

- HTTP — [semantics](digests/shared/http-semantics.md) and [caching](digests/shared/http-caching.md)
- API contracts — [OpenAPI](digests/shared/openapi.md)
- Browser — [Fetch](digests/technologies/browser/fetch.md)
- Dependencies — [npm explain](digests/technologies/dependencies/npm-explain.md), [npm overrides](digests/technologies/dependencies/npm-override.md), [Gradle insight](digests/technologies/dependencies/gradle-insight.md), [Gradle constraints](digests/technologies/dependencies/gradle-constraint.md)
- Code review — [Cursor deslop](digests/technologies/code-review/cursor-deslop.md)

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
  }
]
```
