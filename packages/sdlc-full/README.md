# Full software delivery workflow

Use this optional route when people need to reconstruct why a change shipped,
which risks they tested and what happened afterward. Start at the question
you need to answer. Keep the project's own issue, design, review and release
records as the sources of truth. The templates can be pasted into them.

| Question | Working material |
| --- | --- |
| Who needs the result and what could we misunderstand? | [Intake, intent, glossary, requirements and independent challenge](guides/discovery.md) |
| What changes and how will we prove it? | [Architecture, decision, contract, implementation plan and verification](guides/delivery.md) |
| What happens in production and what can we retire? | [Rollout, recovery, measurement and learning](guides/release.md) |
| How does a complete change look? | [Catalog walkthrough](example/README.md), [worked record](example/record.json) and [implementation](example/catalog.mjs) |
| What can a mechanical check catch? | [Evidence audit and negative controls](audit/README.md) |

## Try it offline

From this directory with Node.js 20 or later, run the synthetic project and
check its record. All commands use built-in modules.

```sh
node --test
node check.mjs example/record.json design
node check.mjs example/record.json delivery
node check.mjs example/record.json outcome
```

For a new change, copy the [blank record](template.json) into the project as
`change.json` or use the individual Markdown templates above. Replace sample
rows and repeat them as needed. Run `node check.mjs change.json design` from
this directory with the path to your copy. The [checker](check.mjs) reads
one record for one goal. It can index evidence held elsewhere through the
source fields. Each stage adds information to the preceding stage.

- **Design** covers discovery, the proposed solution, cases and recovery plan.
- **Delivery** adds the implementation revision, review, deviations and case results.
- **Outcome** adds observations of the released artifact. This is the default.

Follow the owning project's instructions and the requested endpoint. For a
change ending at review, leave the production observation with the release
owner. A successful record check means the entries agree mechanically.
Validate the underlying behavior with the project's tools and actual users.
