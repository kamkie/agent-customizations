# Source register

Each ID identifies a particular source and edition. The owner is the topic
that maintains the digest. The following links open the local readings.

- HTTP — [semantics](digests/shared/http-semantics.md) and [caching](digests/shared/http-caching.md)
- API contracts — [OpenAPI](digests/shared/openapi.md)
- Browser — [Fetch](digests/technologies/browser/fetch.md)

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
  }
]
```
