# Evidence audit

From the [package root](../README.md), run `node --test audit/check.test.mjs`
for the [negative controls](check.test.mjs). Run
`node check.mjs example/record.json` for the complete synthetic change.
The CLI prints diagnostics and exits 1 on missing or inconsistent data.
A consistent record exits 0.

To inspect one failure, copy the [worked record](../example/record.json)
to `change.json`. Remove the evidence row for `tie`. Run
`node check.mjs change.json design` and then
`node check.mjs change.json delivery`. The design is intact. Delivery
reports missing evidence. Restore the row and change its actual value to
`200 pl id 2` to see the promised and observed values side by side.

The [template](../template.json) lists required fields. Text fields take
nonblank strings. Repeat rows for terms, requirements, ordered steps, cases
and evidence. Each step's dependencies name earlier step IDs. Each case
names a step and requirement. Each evidence row names one case and the
candidate revision. Use the release target and candidate identity for the
outcome. Store prior attempts in the owning history.

The checker compares references and exact observations. A reviewer still
checks source authenticity, independence, coverage and whether the chosen
expectation answers the user's question. The [catalog tests](../example/catalog.test.mjs)
also replay the implementation to check recorded outputs.
