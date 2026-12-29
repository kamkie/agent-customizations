# Stored representations

[RFC 9111 §4.3.4](https://www.rfc-editor.org/rfc/rfc9111.html#section-4.3.4) covers response selection and freshening. [Section 5.2.2.4](https://www.rfc-editor.org/rfc/rfc9111.html#section-5.2.2.4) covers the no-cache directive.

```json
{
  "source": "HTTP-CACHE",
  "revision": "RFC 9111",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "Cache policy changes or evidence of stale or cross-language reuse.",
  "units": [
    {
      "id": "HTTP-CACHE-U1",
      "locator": "section-4.3.4",
      "fact": "After a 304 a cache identifies eligible stored responses and updates their metadata.",
      "scope": "An HTTP cache with a suitable stored response.",
      "proposal": "Track the validator and stored body for each selected representation.",
      "caution": "An isolated 304 is insufficient evidence that the cache had a matching response.",
      "confidence": "high"
    },
    {
      "id": "HTTP-CACHE-U2",
      "locator": "section-5.2.2.4",
      "fact": "Unqualified no-cache allows storage but requires successful validation before reuse for a subsequent request.",
      "scope": "An HTTP response carrying Cache-Control: no-cache without arguments.",
      "proposal": "Observe the next HTTP request with the cache enabled.",
      "caution": "An application can return an in-memory value without making another HTTP request.",
      "confidence": "high"
    }
  ]
}
```
