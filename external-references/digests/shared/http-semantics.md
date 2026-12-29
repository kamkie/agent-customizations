# HTTP conditional reads and resource visibility

[RFC 9110 §15.4.5](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.4.5) describes the response. [Section 13.1.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-13.1.2) describes the precondition that can produce it.

[Section 15.5.5](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.5.5) gives two possible explanations for a 404.

```json
{
  "source": "HTTP-SEM",
  "revision": "RFC 9110",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A change to response or visibility semantics, or a failing provider example.",
  "units": [
    {
      "id": "HTTP-SEM-U1",
      "locator": "section-15.4.5",
      "fact": "A 304 response ends after the headers and carries no content.",
      "scope": "A conditional read on the wire.",
      "proposal": "Assert an empty response body at the provider boundary.",
      "caution": "The status seen by application code may differ after cache processing.",
      "confidence": "high"
    },
    {
      "id": "HTTP-SEM-U2",
      "locator": "section-13.1.2",
      "fact": "For a GET that would otherwise succeed, an evaluated If-None-Match condition that is false leads to 304.",
      "scope": "A matching entity tag for the selected representation.",
      "proposal": "Compare matching and stale validators for the same language and page.",
      "caution": "A nonmatching tag alone cannot guarantee a successful read. Other preconditions and errors can intervene.",
      "confidence": "high"
    },
    {
      "id": "HTTP-SEM-U3",
      "locator": "section-15.5.5",
      "fact": "A 404 can mean a missing representation or a server choosing to conceal its existence.",
      "scope": "A response to a request for a resource.",
      "proposal": "Pair a denied read with a successful owner read for a known resource at the same endpoint.",
      "caution": "The project owns the access policy. A 404 by itself cannot identify the reason.",
      "confidence": "high"
    }
  ]
}
```
