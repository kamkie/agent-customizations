# Which check proves this result?

A catalog owner can read a private item. A different signed-in reader should
see the same result as for an absent item. The application chooses a 404
for that case. A 404 alone leaves both explanations open
([HTTP-SEM-U3](../digests/shared/http-semantics.md)).

## Compare the same claim

Use a known fixture at the same revision. Record the acting user, item
state, entry point and observed result together. This worked example
uses invented observations from four projects.

| Check | Observation | Still open |
| --- | --- | --- |
| Visibility function | A second reader cannot see the owner's private item | Which status the endpoint returns |
| UI mock | An anonymous visitor gets 404 for that item and 200 for a public one | The signed-in reader and the real service |
| HTTP test with an in-memory store | Owner gets 200 and a different signed-in reader gets 404 for the same ID | Gateway routing, deployed configuration and persistence |
| Gateway journey | A second reader gets 404, but the owner also gets 404 | Fixture existence, identity and route. Investigate before claiming success |

Try the paired owner read first. Repeat it after the denied read to catch
a disappearing fixture. In a real change, link the project contract,
provider revision and client revision. Put the replay in the project that
can create the item and exercise the missing boundary.

## When the consumer generates code

A separate catalog change introduces conditional reads. The
[provider example](provider-contract.md) returns 304 without a body
on a match ([HTTP-SEM-U1](../digests/shared/http-semantics.md)).
Run the [offline example](contract-evidence.test.mjs) from the repository root.

```sh
node --test external-references/fixtures/contract-evidence.test.mjs
```

1. The checked-in client view agrees with the first operation. Hold the
   client fixed and substitute the next operation. It adds an optional
   header ([OAS301-U2](../digests/shared/openapi.md)) and a response
   ([OAS301-U1](../digests/shared/openapi.md)). The stale comparison fails
   inside the test.
2. Regenerate the client view. The same comparison passes. The consumer
   keeps the previous value on 304. Changing only descriptive text leaves
   the view unchanged.
3. Try a broken client that reads JSON on 304. Its view is current but
   its behavior fails. In the project, repeat the comparison with the
   pinned generator and the real consumer. Check the old client against
   the next provider and the rollback combination where they can coexist.

The fixture projects two fields from one operation. It cannot establish
general schema compatibility. A [browser replay](browser-revalidation.md)
can distinguish an application cache hit with no request, a conditional
network response and a reused response body seen by the application.
