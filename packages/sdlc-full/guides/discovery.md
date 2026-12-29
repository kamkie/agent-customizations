# Discovery

## Intake and product brief

Reproduce the starting behavior from the original report. Separate observed
facts from hypotheses. Check related issues, current contracts and nearby
changes. Pick the owner who can tell whether the result worked.

Copy this brief into the issue or product requirements document.

| Field | Fill in |
| --- | --- |
| Intake | Source, author, owner, current observation and reproduction |
| Scope | Affected users, repositories, limits on effort, delivery endpoint |
| Intent | Stable goal ID, user, desired result and why it matters |
| Boundaries | What stays true, what falls outside this change, costly trade-off |
| Success | Observable result, baseline, comparison window and who can measure it |

Keep enduring purpose and invariants in the product guide. Link the change
to the existing goal ID across releases. A later correction to scope belongs
next to the original decision, with its impact on work already in progress.

## Vocabulary and requirements

Start with two people using the same word differently. Write a glossary row
for each contested term. Define it through examples including one near miss.

| Term | Operational meaning | Example | Near miss |
| --- | --- | --- | --- |
| Selection | Language plus sort keys in priority order | Polish, name then id | Polish, id then name |

For each rule, fill in this specification fragment.

> **Requirement ID / goal ID** · Given [state], when [actor and event],
> observe [result]. For [exception or missing input], observe [fallback or
> error]. Preserve [invariant]. Check with [case ID and expected value].

Exercise a normal path, a boundary and a counterexample. Consider errors,
permissions, latency and accessibility where they affect the result. Record
an unresolved assumption with its owner and the observation that resolves it.

## Independent semantic challenge

Give a fresh reader the draft contract and a difficult input. Keep the
author's prediction separate until the reader has written theirs. Ask what
they would see, which words imply that result and what other interpretation
fits. Compare the predictions against the goal and the existing behavior.

> **Reader / requirement** · Input […] · Prediction and rationale […] ·
> Author's expectation […] · Difference […] · Resolution and changed wording
> […] · Regression case […]

For example, “keep sort” permits retaining only the last repeated key.
“Preserve every sort key in priority order” rules out that interpretation.
Retest the difficult input after changing the wording. Carry the clarified
rule into the [contract and plan](delivery.md).
