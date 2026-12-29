# OpenAPI operation responses

[OpenAPI 3.0.1 §4.7.16](https://spec.openapis.org/oas/v3.0.1.html#responses-object) describes the responses an operation can declare.

```json
{
  "source": "OAS301",
  "revision": "3.0.1",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A schema upgrade, generator change or changed provider response.",
  "units": [
    {
      "id": "OAS301-U1",
      "locator": "responses-object",
      "fact": "An operation can declare distinct responses by HTTP status code.",
      "scope": "OpenAPI 3.0.1 Responses Object.",
      "proposal": "Compare the provider and imported consumer operation for 200 and 304, including their declared headers and content.",
      "caution": "A schema describes the interface. It does not show which network responses a browser exposes to the caller.",
      "confidence": "high"
    }
  ]
}
```
