# External references

Start from an engineering question. Find a useful source once, summarize
the relevant fact and link it to each check that relies on it. The material
here is for repository maintenance and research. It is outside the deployment
manifest and adds nothing to client instructions or skill catalogs.

## Choose a batch

[Conditional reads (B001)](batches.md#conditional-reads) follows a translated
message through three boundaries. An application can answer from memory
without a request. A server can reply to a validator with a bodyless 304.
A browser performing its own revalidation can give the application a stored
200 response. Observing just one of these boundaries can hide the others.

Compare the [provider](fixtures/provider-contract.md) and
[browser](fixtures/browser-revalidation.md) checks. Each links to its sources.
The checks describe experiments that can be replayed with synthetic data.
The tracker separates extracted facts from decisions to adopt the checks.

[Dependency repair (B002)](fixtures/dependency-repair.md) compares resolved paths
and shipped artifacts. [Simplification (B003)](fixtures/simplification-check.md)
compares behavior on the same input and an adjacent case. Both are proposed
checks. Project-specific results and adoption remain separate.

For a release, choose the check that answers the open question.

- [Feature verification (B004)](fixtures/feature-check.md) follows the visible result of overlapping requests.
- [Coordinated upgrades (B005)](batches.md#coordinated-upgrades) compares a Java launch failure with an npm peer and lockfile conflict.
- [Workload observations (B006)](fixtures/workload-events.md) separates controller identity, observation coverage and possible cause.
- [Technology discovery (B009)](fixtures/technology-discovery.md) compares resolved and shipped dependency paths.
- [Release evidence (B010)](fixtures/ops-outcome.md) checks the workload, outcome and recovery.
- [Contract evidence (B011)](fixtures/contract-evidence.md) compares test boundaries and a generated consumer before and after a provider change.

## Gather and maintain

- [Gather or resume a batch](gather.md) for a specific question.
- [Register](register.md) a source edition and its topic owner.
- Keep shared facts in [shared digests](digests/shared/). Technology-specific
  readings such as [browser Fetch](digests/technologies/browser/fetch.md)
  can supply evidence about a particular runtime.
- Record consumers, gaps and the next check in the [batch tracker](batches.md).

## Inspect impact offline

From the repository root with Node.js 20 or later, print the current index
or run the focused tests.

```sh
node scripts/external-references.mjs
node --test tests/external-references.test.mjs external-references/fixtures/workload-events.test.mjs external-references/fixtures/contract-evidence.test.mjs
```

Each indexed unit has a source URL and locator, edition, digest state and
a list of uses. For example, in PowerShell 7 this shows which consumers to
recheck if the meaning of `HTTP-SEM-U1` changes.

```powershell
$index = node scripts/external-references.mjs | ConvertFrom-Json
($index.units | Where-Object id -eq 'HTTP-SEM-U1').uses
```

The index is derived on demand. To compare a previously saved UTF-8 copy,
run `node scripts/external-references.mjs --check-index <file>`. A mismatch
returns a nonzero exit code. The comparison covers the structured records
and links, not prose edits to a fixture or the contents of remote pages.

The [repository verifier](../scripts/verify.ps1) checks local Markdown links
and publication hazards. The [test suite](../scripts/test.ps1) also exercises
the register, digests and consumer graph. Checking whether a publisher changed
a claim is part of gathering or refreshing a batch.
