# Gather or refresh a batch

Example request

> Resume B001. Compare what the server sent with what the browser returned
> to the caller. Report the affected facts, conflicting evidence, remaining
> gaps and smallest useful project check.

## Start with the decision

1. Read the [tracker](batches.md). Reuse the batch ID and its checkpoint when
   continuing. For a new question, add an `in-progress` entry with its
   intended evidence, owner and next step. Before discovering the first
   source, start with `"sources": {}`, `"consumers": []` and a gap describing
   the missing evidence. Add the source editions as you identify them.
2. Check the [register](register.md) for the publisher, canonical URL, aliases
   and edition. Prefer original standards, release notes, implementation
   sources and tests. Resolve redirects during this step. Record an older URL
   in the optional `aliases` array. Use a distinct source ID for an edition
   that other consumers still need alongside the new one.
3. Choose a shared digest for a reusable fact or a technology digest for a
   specific toolchain. Follow the [HTTP example](digests/shared/http-semantics.md).
   Paraphrase the observation, give its precise section, scope, confidence,
   possible use and a counterexample or limitation. A source URL plus the
   unit's locator identifies the section to revisit.
4. Link each consumer to its evidence IDs. Write a reproducible check under
   `fixtures/<consumer-id>.md`. Cite each unit at the relevant step using
   its ID as the link text and its digest as the target, as in the
   [provider check](fixtures/provider-contract.md). For an unavailable source or disagreement,
   capture the conflicting versions, what is uncertain and how to resolve it.
   An interruption leaves the batch at its last confirmed step.
5. [Inspect the index and run the checks](README.md#inspect-impact-offline).
   Summarize changed units, affected consumers and gaps. Compare the candidate
   with the existing approach on the same input and an adjacent case. Record
   the evidence in the owning change, including any result that favored the
   earlier approach.

If work stops between extraction and the first check, record a gap for the
source edition in that batch. The index keeps the facts visible with an
empty `uses` list. When the check is ready, link its units and clear the gap.

## Keep the record small

Each register, tracker and digest document has one fenced JSON block.
Use the existing records as templates. The register and tracker each hold
an array. A digest describes one registered edition, with a checked date
(`YYYY-MM-DD`), a refresh trigger and a list of evidence units.

| Record | Meaning |
| --- | --- |
| Source | A registered edition is listed even before extraction. Its ID is the prefix of its units, for example `HTTP-SEM-U1`. |
| Digest | `extracted` records a reading. `reviewed` records maintainer review. `stale` flags a reading to recheck. Confidence in a fact is separate from review. |
| Batch | `in-progress` or `extracted` tracks collection. The sources map pins the editions in scope. For an edition with no consumer yet, start a gap with its ID and a colon, for example `FETCH: awaiting a browser trace`. |
| Consumer | `proposed`, `adopted` or `declined` tracks the use of the evidence. An adopted use carries the consuming revision in `revision`. |

When a release, changed source or failed example challenges a claim, use
its ID to find the affected consumers. Recheck the relevant sections and
perform the described checks. Keep an ID for the same meaning. Give a materially
different claim a new ID and link the old and new readings in the digest.
A replaced edition can stay marked stale for earlier consumers. Git records
the changes to the notes. The owning project records what actually shipped.
