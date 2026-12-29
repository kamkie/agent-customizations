# Evidence that travels with the change

Carry a compact record in the owning PR or MR and link private logs from
their authorized location. For small changes one line per applicable
boundary is enough.

| Boundary | Record |
| --- | --- |
| Intake | Advisory or upgrade target, report timestamp, reported revision or artifact, package identifiers and owner |
| Source and resolved graph | Source SHA, command and version, configuration or workspace, selected version and parent path per copy, build/runtime use, behavior check and result |
| Packaged artifact | Source-to-artifact mapping, exact archive/image digest, internal path or module identity, behavior through the packaged entry point, comparable scan and data edition |
| Environment | Environment and workload, actually serving artifact identity, rollout observation time, mixed revisions where present |
| New inventory | Inventory timestamp, matching running artifact identity, scanner/data edition and comparison scope, any surviving copy or coverage gap |
| Release follow-up | Candidate, required destinations, rollback reference, owner and trigger for unresolved exposure or disposition |

Record copies by configuration/workspace and path. In the packaged artifact,
include nested JARs, bundled packages or shaded components as relevant. For
a backport, record where the exact installed distribution and build are
confirmed. Record unreachable or mitigated code separately from an affected
package that is still present. A missing observation leaves its boundary
unverified.

## Executable evidence model

[proof.mjs](proof.mjs) consumes recorded observations. It uses no package
manager, scanner or network. A copy has a path, version, exact component
identity and a reviewed verdict. An inventory's `complete` field states
whether the applicable scope was inspected, including an explicit empty
inventory when a component is absent. Each unaffected copy carries its
evidence reference. A backport carries its vendor reference and the
identity confirmed by that reference.

Source verification needs a revision, passing resolution and behavior, and
a complete inventory. Artifact verification needs the matching source
revision, its own identity, passing packaged behavior and its own inventory.
Environment verification needs the candidate actually serving and a
comparable inventory for that identity observed after deployment. A
matching report that identifies an affected copy keeps that environment
open. Report a different digest even if that environment has no scan yet.
For mixed rollouts, collect one observation per required serving target.

[The recorded cases](fixtures/dependency-cases.json) are invented inputs.
The tests deliberately omit a nested path, misidentify a backport,
try an incompatible parent, leave an affected copy despite a mitigation,
skip runtime scope, and reuse stale or unrelated release evidence. A known
affected copy stays open even outside the requested release subset.
An affected inventory needs two exact identities for a match. Missing
values and values with leading or trailing whitespace remain unresolved.
`affected-inventory-unmatched` means the report contains an affected
copy and its presence in the running deployment remains unproven.
A report known to concern a different artifact cannot establish the state
of this deployment. A required destination still needs its own inventory.
When every required destination is verified and no exposure remains open
across any observed deployment, record the security or release owner's
disposition. For a real change, establish the accuracy and completeness of
each input with project tools.
