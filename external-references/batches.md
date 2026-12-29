# Gathering tracker

## Conditional reads

B001 asks when a translation can be reused. The two consumers are the
[provider contract check](fixtures/provider-contract.md) and the
[browser revalidation check](fixtures/browser-revalidation.md). They share
the same bodyless-response fact. Each observes a different boundary.

The [register](register.md) identifies the editions. The batch records what
was examined, its intended consumers and where to resume. Digest review and
project adoption can progress independently.

### What a replay showed

A same-origin Chromium 161 experiment used a synthetic catalog, a promise
per language and a cacheable response with an ETag and `Cache-Control: no-cache`.
The browser cache stayed enabled. Each row answers a different question.

| Action | Server observation | Application observation |
| --- | --- | --- |
| Load a language for the first time | Unconditional GET, 200 | Fetch returned the first translation |
| Evict the promise without editing | Matching validator, 304 with zero body bytes | Fetch returned 200 with the stored text |
| Edit the translation elsewhere and reuse the promise | No GET | The first translation remained visible |
| Evict again and reload | Old validator, 200 with a new tag | Fetch returned the edited translation |
| Supply the matching validator explicitly in JavaScript | 304 with zero body bytes | Fetch exposed an empty 304 |

The last row is a control. It explains why a test handing a raw 304 to
application code can miss a working browser path. If users see stale text,
first count requests. A hit in application memory never reached HTTP
validation in this example. Other clients and cache policies need their own
observations.

## Dependency repair

B002 asks whether a repair reaches each affected copy. The
[dependency comparison](fixtures/dependency-repair.md) distinguishes a
requested update, a selected dependency and a deployed artifact.

Two offline experiments used invented packages and local repositories.

| Setup | Intervention | Result |
| --- | --- | --- |
| npm 11.16.0 with a direct dependency and a bundled copy | Update the direct dependency to 2.0.0 | `npm ls` and `npm explain` still found 1.0.0 inside the parent. Calling through the parent still produced the old result. |
| Same installation | Replace the parent with a build bundling 2.0.0 | Both resolved paths and both calls showed the correction. |
| Gradle 9.9.4 on Java 25 with a local Maven repository | Request 2.0 alongside a strict 1.0 constraint | Resolution failed. `dependencyInsight` showed both inputs. The behavior check could not run. |
| Same build | Align the strict constraint with 2.0 | The selected JAR and behavior check both showed the new version. |

The Gradle experiment exercises a later version than the registered reading.
These checks explain why a successful edit to the manifest is insufficient
evidence. The experiment contained no real advisory or deployed environment.

## Code simplification

B003 asks when a [separate cleanup pass](fixtures/simplification-check.md)
earns its cost. Two independent sessions inspected the same eight synthetic
modules, one with the optional guide and one with the project alone. Both
passed all eight held-out checks. Both removed four instances of indirection
or unnecessary type assertions. The ordinary review also changed a deferred
callback without changing its observed behavior.

The check suite caught eight intentionally damaging edits, including a lost
retry and a removed input guard. This small comparison showed no reduction in
corrections from a separate pass. Keep the example available for a requested
cleanup and compare further on project diffs before changing the default.

## Feature verification

B004 asks how to detect a stale response rendered after a later selection.
The [feature check](fixtures/feature-check.md) pairs each user action with
a visible result. In a synthetic picker driven with Playwright 1.62.1 and
Chromium 161, clicking Polish then German produced two HTTP 200 responses.
German arrived first. Once both handlers finished, the broken page still
showed German as selected but had replaced its greeting with the Polish one.

Rendering every reply failed three of five cases, including the opposite
order and a late error. Rendering only the latest request's result passed
all five. Both variants passed ordinary sequential selection and retry
after a visible failure. The project still needs its own entry point and
deployment check.

## Coordinated upgrades

B005 compares a [Java runtime change](fixtures/jvm-upgrade.md) and
[an npm peer upgrade](fixtures/npm-upgrade.md). Both experiments used
invented packages on a local machine.

| What changed | What the next check found |
| --- | --- |
| Library compiled for Java 21, app target 17 | Gradle 9.9.4 on JDK 25 compiled the app. A Java 17 launcher rejected library class version 65. |
| Only the launcher moved to Java 21 | The same app class at version 61 ran with that library. Rolling back the library also restored operation on Java 17. |
| Plugin 2 with host 1 | npm 11.16.0 on Node 26.15.1 rejected the peer range with `ERESOLVE`. |
| Plugin and host 2 with the old lock | `npm ci` rejected both stale entries. Regenerating the lock made a clean replay and invocation pass. Restoring the original pair and lock passed too. |

The Gradle reading describes version 9.3.1. The separate replay names the
tested version above. A plain JAR carried no published variant metadata,
and the npm tarballs used no lifecycle scripts.

## Workload observations

B006 follows three [synthetic warnings](fixtures/workload-events.md). A
single summary row covers two distinct Deployment identities. Removing
an owner leaves one chain unresolved. A separate control distinguishes
no matching observations from a gap in collection. These checks exercise
a recorded example without connecting to a cluster.

## Technology discovery

B009 links version-specific observations to the [technology discovery check](fixtures/technology-discovery.md). It distinguishes installed workspace paths from the libraries shipped inside a Spring Boot artifact.

## Outcome and recovery

B010 links a [release observation](fixtures/ops-outcome.md) to three
independent examples. A missing series leaves the outcome open. A failed
migration and a committed deletion need different recovery checks. A shared
fixture can make an otherwise independent test fail.

## Contract evidence across implementations

B011 compares [what each observation establishes](fixtures/contract-evidence.md)
and exercises a stale client view before regeneration.

## Batch records

```json
[
  {
    "id": "B001",
    "owner": "HTTP",
    "question": "Can a repeated localization read reuse a body and still show an updated translation in the right language?",
    "checkpoint": "extracted",
    "sources": {
      "HTTP-SEM": "RFC 9110",
      "HTTP-CACHE": "RFC 9111",
      "OAS301": "3.0.1",
      "FETCH": "2026-12-21"
    },
    "consumers": [
      {
        "id": "provider-contract",
        "units": [
          "HTTP-SEM-U1",
          "HTTP-SEM-U2",
          "HTTP-CACHE-U2",
          "OAS301-U1"
        ],
        "adoption": "proposed"
      },
      {
        "id": "browser-revalidation",
        "units": [
          "HTTP-SEM-U1",
          "HTTP-CACHE-U1",
          "HTTP-CACHE-U2",
          "FETCH-U1"
        ],
        "adoption": "proposed"
      }
    ],
    "gaps": [
      "The refresh policy of a particular application and the compatibility of a particular provider and consumer pair require local observation."
    ],
    "next": "Compare the two fixture traces at the selected revisions and record any adoption in the owning project."
  },
  {
    "id": "B002",
    "owner": "Dependencies",
    "question": "Does the reported affected copy remain in the resolved graph or shipped artifact after repair?",
    "checkpoint": "extracted",
    "sources": {
      "NPM-EXPLAIN": "npm CLI 11",
      "NPM-OVERRIDE": "npm CLI 11",
      "GRADLE-INSIGHT": "v9.3.1",
      "GRADLE-CONSTRAINT": "v9.3.1"
    },
    "consumers": [
      {
        "id": "dependency-repair",
        "units": [
          "NPM-EXPLAIN-U1",
          "NPM-OVERRIDE-U1",
          "GRADLE-INSIGHT-U1",
          "GRADLE-CONSTRAINT-U1"
        ],
        "adoption": "proposed"
      }
    ],
    "gaps": [
      "Actual advisory applicability, artifact contents and project behavior require local verification."
    ],
    "next": "Run the comparison for a named report and record the result in its owning project."
  },
  {
    "id": "B003",
    "owner": "Code review",
    "question": "Does a focused simplification preserve behavior on the selected diff and an adjacent case?",
    "checkpoint": "extracted",
    "sources": {
      "CURSOR-DESLOP": "b21ab167c8d6aad6e4d91bc0de429eedd49665ed"
    },
    "consumers": [
      {
        "id": "simplification-check",
        "units": [
          "CURSOR-DESLOP-U1",
          "CURSOR-DESLOP-U2"
        ],
        "adoption": "proposed"
      }
    ],
    "gaps": [
      "The source supplies a workflow and examples, not measured outcomes."
    ],
    "next": "Compare correction count and review effort on representative project diffs."
  },
  {
    "id": "B004",
    "owner": "Verification",
    "question": "What observation proves the latest selection stayed visible after two overlapping requests?",
    "checkpoint": "extracted",
    "sources": {
      "PSTACK-VERIFY": "21a2ea88a5d73022a8f8079f6a710399e343113b",
      "ATLAS-FEATURES": "d5abe70d0d8c671672b6cef4069363f26c488feb"
    },
    "consumers": [
      {
        "id": "feature-check",
        "units": [
          "PSTACK-VERIFY-U1",
          "ATLAS-FEATURES-U1"
        ],
        "adoption": "proposed"
      }
    ],
    "gaps": [
      "The fixture exercises a synthetic page. Application routing, real authentication and production caching require a separate project check."
    ],
    "next": "Replay the same action through the affected project entry point and confirm that the previous implementation fails the check."
  },
  {
    "id": "B005",
    "owner": "Dependencies",
    "question": "Which parts of a working build and runtime have to move together during an upgrade?",
    "checkpoint": "extracted",
    "sources": {
      "GRADLE-TOOLS": "v9.3.1",
      "JVM-CLASS": "Java SE 21",
      "NPM-CI": "npm CLI 11"
    },
    "consumers": [
      {
        "id": "jvm-upgrade",
        "units": [
          "GRADLE-TOOLS-U1",
          "GRADLE-TOOLS-U2",
          "JVM-CLASS-U1"
        ],
        "adoption": "proposed"
      },
      {
        "id": "npm-upgrade",
        "units": [
          "NPM-CI-U1",
          "NPM-CI-U2"
        ],
        "adoption": "proposed"
      }
    ],
    "gaps": [
      "Synthetic local artifacts demonstrate failure modes. Published variant metadata and real lifecycle scripts can change the outcome."
    ],
    "next": "Check the project wrapper, deployment runtime and installation flags against the candidate and last working set."
  },
  {
    "id": "B006",
    "owner": "Operations",
    "question": "Which events belong to the same workload, and what could an empty result miss?",
    "checkpoint": "extracted",
    "sources": {
      "KSTACK-EVENTS": "0cf308a8154d7235fde838c0e8742e0b0f6ab745",
      "K8S-OWNER": "v0.35.0",
      "K8S-EVENT": "v0.35.0"
    },
    "consumers": [
      {
        "id": "workload-events",
        "units": [
          "KSTACK-EVENTS-U1",
          "KSTACK-EVENTS-U2",
          "K8S-OWNER-U1",
          "K8S-EVENT-U1",
          "K8S-EVENT-U2"
        ],
        "adoption": "proposed"
      }
    ],
    "gaps": [
      "The example resolves namespaced Pod, ReplicaSet and Deployment identities from recorded samples. It cannot assign cause or verify live health."
    ],
    "next": "Compare the bounded observation with independent workload state and the revisions serving traffic."
  },
  {
    "id": "B009",
    "owner": "Dependencies",
    "question": "Which dependency paths does the owning build select, and which artifact actually carries them?",
    "checkpoint": "extracted",
    "sources": {
      "NPM-EXPLAIN": "npm CLI 11",
      "NPM-OVERRIDE": "npm CLI 11",
      "NPM-CI": "npm CLI 11",
      "GRADLE-INSIGHT": "v9.3.1",
      "GRADLE-CONSTRAINT": "v9.3.1",
      "GRADLE-TOOLS": "v9.3.1",
      "JVM-CLASS": "Java SE 21",
      "SPRING-BOOT-JAR": "Spring Boot 3.5.16",
      "YARN4-INSTALL": "Yarn CLI 4.12.0",
      "YARN4-WHY": "Yarn CLI 4.12.0",
      "YARN1-INSTALL": "Yarn Classic 1",
      "YARN1-WHY": "Yarn Classic 1"
    },
    "consumers": [
      {
        "id": "technology-discovery",
        "units": [
          "NPM-EXPLAIN-U1",
          "NPM-OVERRIDE-U1",
          "NPM-CI-U1",
          "NPM-CI-U2",
          "GRADLE-INSIGHT-U1",
          "GRADLE-CONSTRAINT-U1",
          "GRADLE-TOOLS-U1",
          "GRADLE-TOOLS-U2",
          "JVM-CLASS-U1",
          "SPRING-BOOT-JAR-U1",
          "YARN4-INSTALL-U1",
          "YARN4-WHY-U1",
          "YARN1-INSTALL-U1",
          "YARN1-WHY-U1"
        ],
        "adoption": "proposed"
      }
    ],
    "gaps": [
      "The included native replay exercises Gradle, Java and npm with synthetic inputs. Spring Boot and Yarn have separate synthetic checks. An owning project still needs its own build and runtime evidence."
    ],
    "next": "Compare the selected graph, packaged runtime and lifecycle in an owning checkout."
  },
  {
    "id": "B010",
    "owner": "Operations",
    "question": "When do observations support a user outcome and recovery?",
    "checkpoint": "extracted",
    "sources": {
      "PROM-QUERY": "v3.0.0",
      "PG-ROLLBACK": "16",
      "PYTEST-FIXTURE": "8.3.x",
      "IMAGE-DIGEST": "CLI documentation 2026-12-29",
      "PG-DUMP": "16",
      "PG-RESTORE": "16",
      "PROM-RULES": "v3.0.0",
      "K8S-OWNER": "v0.35.0"
    },
    "consumers": [
      {
        "id": "ops-outcome",
        "units": [
          "PROM-QUERY-U1",
          "PG-ROLLBACK-U1",
          "PYTEST-FIXTURE-U1",
          "IMAGE-DIGEST-U1",
          "PG-DUMP-U1",
          "PG-RESTORE-U1",
          "PROM-RULES-U1",
          "K8S-OWNER-U1"
        ],
        "adoption": "proposed"
      }
    ],
    "gaps": [
      "Synthetic fixtures do not establish live service health or actual recovery."
    ],
    "next": "Compare equivalent observations and exercise recovery in the owning environment."
  },
  {
    "id": "B011",
    "owner": "API contracts",
    "question": "Which observable behavior can a mock, a predicate, an HTTP check or a generated client establish?",
    "checkpoint": "extracted",
    "sources": {
      "HTTP-SEM": "RFC 9110",
      "OAS301": "3.0.1"
    },
    "consumers": [
      {
        "id": "contract-evidence",
        "units": [
          "HTTP-SEM-U3",
          "HTTP-SEM-U1",
          "OAS301-U1",
          "OAS301-U2"
        ],
        "adoption": "proposed"
      }
    ],
    "gaps": [
      "Only the owning project can establish gateway behavior and compatibility of its generated clients."
    ],
    "next": "Compare a known item across readers. Substitute the next provider schema and replay the real consumer."
  }
]
```
