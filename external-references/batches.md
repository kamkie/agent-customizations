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
  }
]
```
