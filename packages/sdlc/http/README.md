# Refreshing a catalog across an HTTP change

Use this recipe when a provider adds conditional GETs, changes its validators
or cache policy, or serves translations that can change while a page is open.
Agree on which application event should show an edit and what users should
see while a different language loads.

## Check the pair

1. **Find the contract delta.** Record the provider revision, the schema
   revision imported by the consumer, and the consumer revision. Compare
   the request validator, cache and validator headers on 200, and the
   bodyless 304 declaration. A schema difference tells you where to test.
   [OpenAPI 3.0.1 Responses Object](https://spec.openapis.org/oas/v3.0.1.html#responses-object)
2. **Check the provider.** Read one language and save the ETag. Repeat
   with that validator and check for a bodyless 304. Edit the same
   representation and repeat with the old tag to check for a new 200,
   body and tag. Use a second language with a distinct value to catch
   validator or cache-key reuse across representations. [RFC 9110 §13.1.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-13.1.2),
   [§15.4.5](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.4.5)
3. **Check the consumer.** Warm the cache, edit from a separate session
   and trigger the agreed refresh. Record requests, wire status, status
   returned to the caller, and displayed text. A cached application value
   can skip the request altogether. HTTP `no-cache` permits storage and
   requires successful validation before reuse by the HTTP cache. When a
   browser revalidates a stored response, a network 304 can lead Fetch to
   return the stored response with its body. Use a fresh context and a
   separate explicit-validator request as controls. [RFC 9111,
   §4.3.4](https://www.rfc-editor.org/rfc/rfc9111.html#section-4.3.4),
   [§5.2.2.4](https://www.rfc-editor.org/rfc/rfc9111.html#section-5.2.2.4),
   [Fetch network or cache algorithm](https://fetch.spec.whatwg.org/#http-network-or-cache-fetch)
4. **Plan rollout and recovery.** Run the same check for each pairing
   reachable during rollout or rollback. Name untested pairs. If a pair
   fails, keep it out of the rollout sequence and choose the last verified
   compatible pair for recovery. Repeat the check at the release boundary
   if a proxy, service worker, or other cache can change the result.

## Run the offline replay

Run from this directory with Node.js 20 or later.

```sh
node --test compatibility.test.mjs
```

The [fixture](compatibility.test.mjs) uses a local HTTP server on loopback,
in-memory data and Node built-ins. An explicit refresh after an edit is
the user-visible requirement in this synthetic contract.

| Pair or control | Expected observation |
| --- | --- |
| Provider v2, direct HTTP | An unchanged tag gets an empty 304. An edit gives the old tag a new 200, text and validator. |
| Provider v2 + consumer v2 | Refresh reuses the saved body after 304, displays the edit after 200, and keeps language entries separate. |
| Either provider + consumer v1 | Refresh returns old text without a GET. A direct GET shows the edit, so the provider test alone misses the failure. |
| Provider v1 + consumer v2 | A fresh page refreshes with unconditional 200s. |
| Provider v2 → v1 → v2 + consumer v2 | The same page sends its saved validator to v1, accepts the untagged 200, then gets a new tag from v2 and revalidates it. |

The fixture asserts actual HTTP responses and models the stored-body step
in JavaScript. For a browser release, repeat the check using native Fetch
with caching enabled and observe the rendered UI. Use the actual project
revisions and test any required pending, failure or retry behavior there.
Refresh the recipe's source facts when the schema edition, cache semantics,
or Fetch behavior changes.
