# Provider contract

Use an isolated catalog with a single message key, two languages and distinct
values. Give each language its own URL, for example
`/messages?language=en&page=0`. Use a successful GET with an ETag and
`Cache-Control: no-cache` ([HTTP-CACHE-U2](../digests/shared/http-caching.md)).
Record the provider revision and the response
at the HTTP boundary.

| Step | Request | Expected observation |
| --- | --- | --- |
| First read | GET the English URL | 200, English text and a validator A |
| Matching validator | Repeat with `If-None-Match: A`, substituting the returned entity tag including its quotes ([HTTP-SEM-U2](../digests/shared/http-semantics.md)) | 304 with no content ([HTTP-SEM-U1](../digests/shared/http-semantics.md)) |
| Change | Edit the selected translation and repeat with the old tag | 200 with the new text and a different validator B |
| Different representation | Read the second language at its own URL | The text belongs to that language |
| Control | Edit an unrelated message outside the selected result | Compare the response with the selected representation. A less granular validator may invalidate more than necessary |

Compare the provider definition with the revision imported by the consumer.
Inspect the conditional request header, the declared 200 headers and whether
304 is modeled without a JSON payload ([OAS301-U1](../digests/shared/openapi.md)).
A missing declaration is a contract difference. Reproduce the actual read to
determine its effect. Record any untested version pair, including the rollback
combination.

Use the [worked comparison](contract-evidence.md) to distinguish a stale
generated client from a current client that mishandles the wire response.
