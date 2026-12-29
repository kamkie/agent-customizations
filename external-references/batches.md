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
  }
]
```
