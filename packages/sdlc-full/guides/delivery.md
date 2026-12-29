# Design and implementation

## Architecture and decision record

Draw the request path from caller to storage and back. Mark ownership,
trust boundaries, persisted state and failure behavior. Identify which
changes can roll out independently. Review where retries, concurrency or
stale state could break the [product invariants](discovery.md).

> **ADR ID and context** […] · Forces and options […] · Chosen approach and
> evidence […] · Rejected alternative and cost […] · Consequences for users,
> support and migration […] · Revisit when […]

Keep the decision beside the component it explains. Link a replacement
decision to its predecessor when the evidence changes.

## Contract delta

| Producer and consumer revisions | Before | After | Error and recovery | Case ID |
| --- | --- | --- | --- | --- |
| [version pair] | [request and response] | [changed fields and defaults] | [invalid input, retry or fallback] | [test] |

Include old/old, old/new, new/old and new/new where they can meet. Pin the
wire examples and fixtures to the revisions that implement them. Specify
ordering, optional values and side effects. Trace dependency changes from
the declared range through the resolved graph to the built artifact.

## Build in dependency order

| Step ID and owner | Earlier step IDs | Component and operation | Verification and case IDs |
| --- | --- | --- | --- |
| [unit] | [prerequisites] | [file, API or migration] | [command, expected result] |

Use the component's build files and CI to choose commands. Make each row
small enough to hand off with its inputs, expected result and recovery path.
For example, a browser and Node service can split the work this way.

1. **Service** — parse repeated parameters with `URLSearchParams.getAll`.
   Exercise absent values, invalid pages and both API versions at the handler.
2. **Browser** — clone the current query, update the page with `set`, and
   serialize for the advertised capability. Compare the previous history
   entry, visible selection and outgoing request. An object conversion
   collapses duplicate keys.
3. **Integration** — run the version pairs with a real client and server in
   the project. During a capability change, replay a cached client and
   inspect requests before and after rollback.

## Evidence and handoff

Write each expected observation before implementing its change. Capture the
failure on the baseline, the passing replay on the candidate and an adjacent
behavior. Match each promised case to the actual output and source.

| Case ID | Requirement / step | Input | Expected | Actual | Revision and evidence location |
| --- | --- | --- | --- | --- | --- |
| [ID] | [IDs] | [setup] | [observable] | [observation] | [build and run] |

Ask a reviewer to start at the original request, trace each promise to a test,
inspect the diff for additional effects and try to disprove one claim.
For a changed approach, record the observation that forced it, the discarded
option, affected decisions and repeated checks. Record agreement with the
plan if it held. Refresh affected evidence when inputs change.

Hand over the goal, current revision and artifact, review findings and
dispositions, outstanding observation, next owner and [release plan](release.md).
