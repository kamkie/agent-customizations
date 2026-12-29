# Browser revalidation

The [HTTP network or cache fetch algorithm](https://fetch.spec.whatwg.org/#http-network-or-cache-fetch) distinguishes the network response from the response returned to a caller.

```json
{
  "source": "FETCH",
  "revision": "2026-12-21",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A new Fetch revision or a browser change affecting validation.",
  "units": [
    {
      "id": "FETCH-U1",
      "locator": "http-network-or-cache-fetch",
      "fact": "During browser-managed revalidation with a stored response, a network 304 updates that response and Fetch selects it for the caller.",
      "scope": "The revalidation branch of the Fetch algorithm.",
      "proposal": "Record both the wire status and the status and text visible through fetch().",
      "caution": "A mocked raw 304 or an application that sends its own conditional headers exercises a different path.",
      "confidence": "high"
    }
  ]
}
```
