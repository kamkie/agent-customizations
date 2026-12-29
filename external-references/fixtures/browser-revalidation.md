# Browser revalidation

Run the [provider example](provider-contract.md) from a same-origin page
with the browser cache enabled. Use a fresh context and a real HTTP endpoint.
Record the consumer and provider revisions, browser version, origin request
count and headers, network status, Fetch status and displayed value.

| Step | What distinguishes the paths |
| --- | --- |
| First load | Establish a successful 200 and a stored representation for one language. Check the cache directive ([HTTP-CACHE-U2](../digests/shared/http-caching.md)) |
| Same-page repeat | An application memoizing the catalog can display it without a request. Count that separately from a cache validation |
| Unchanged refresh | Evict the application's value while retaining the browser cache. After validation the cache can update its stored response ([HTTP-CACHE-U1](../digests/shared/http-caching.md)). Fetch can return the stored 200 with its text ([FETCH-U1](../digests/technologies/browser/fetch.md)) |
| Changed refresh | After an external edit, compare a same-page read with explicit application invalidation. An old validator for changed content should yield the new 200 |
| Language switch | Delay the second language. Observe both the pending state and the settled text. Switch back and count requests |
| Failure and retry | Fail one load, then restore the endpoint. Check whether a failed application entry blocks retry. Record whether the next read includes a validator |
| Control | Send a separate GET with the matching `If-None-Match` header explicitly set in JavaScript. Record status and body length before parsing. Compare an exposed empty 304 ([HTTP-SEM-U1](../digests/shared/http-semantics.md)) with browser-managed validation |

If no validation occurred, record the missing observation and check the
application cache, request mode, cache policy and URL before interpreting
the result. The application decides when to refresh its own catalog.
