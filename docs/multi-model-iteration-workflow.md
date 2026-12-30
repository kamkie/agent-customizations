# Multi-model iteration

Use this playbook when a failure has several plausible causes, or when changing
both a product and its evaluation could make the score misleading. For a code
change with a clear regression test, go straight to implementation and review.

## Kickoff prompt

Copy this into the coordinating thread and fill in the brackets.

> Coordinate a multi-model iteration on [goal]. Start from [revision and
> evidence]. Success means [observable outcome], while [invariants] still hold.
> Use [budget and available models] and deliver through [endpoint].
> Convene Astra, Opus, Neon and Fable for independent diagnoses. Give them the
> same evidence. Resolve disagreements with the smallest distinguishing test.
> Assign each change an author and a reviewer from another family. Open drafts
> early and share CI coverage with everyone. Compare the candidate with the
> baseline on saved examples, then on fresh cases where needed. Report what
> changed, what it cost, what remains uncertain and your recommendation.

## Example defaults

Use the model identifiers available in the active runtime. These are example
assignments at medium effort. Record the actual models and effort used.

| Role | Starting lineup | Deliverable |
| --- | --- | --- |
| Coordinator | Gemini 4 Neon | Plan, assignments, decision record and final recommendation |
| Diagnostic panel | GPT-6.3 Astra, Claude Opus 5.6, Gemini 4 Neon, Claude Fable 5.2 | Independent explanations and counterexamples |
| Implementation | Astra for product behavior, Opus for evaluation code | Separate changes with regression evidence |
| Cross-review | Opus reviews Astra, Astra reviews Opus | Reproduction, severity and proposed repair |
| Evaluation | Astra and Opus, with Neon for a three-family comparison | Per-case verdicts with quoted evidence and uncertainty |

Use a fresh context for each panel member, including Neon when it also
coordinates. The coordinator synthesizes replies. Each judge grades the same
anonymized output independently. With three judges, give each equal weight and
show individual results alongside the aggregate. Track disagreements by model
family, especially when a judge also generated a candidate.

## From a symptom to a change

1. **Freeze the baseline.** Record the revision, inputs, outputs, expected
   behavior, scoring rules and failing examples. Reserve fresh cases for the
   final check. Keep one short record of decisions, owners and evidence.
2. **Ask for independent diagnoses.** Give each member the same input packet.
   Ask for a cause, a specific observation supporting it, a counterexample
   and a test that would change their mind. For a second round, circulate
   the conflicting claims and new evidence only on disputed points. Record
   the remaining minority view and what would settle it.
3. **Isolate the cause.** For example, a summary may lose a deadline, an
   exporter may clip its final sentence or a grader may reject an equivalent
   date. Compare the original output, exported text and verdict. Fix the
   first layer where the evidence diverges. Separate product, validator and
   rubric changes when attribution matters.
4. **Deliver in parallel where independent.** Give each writer a branch and
   worktree from the verified base. For dependent changes, record the parent
   revision. Open a draft on the first coherent push. Start CI and independent
   review together under the project's delivery rules. Give reviewers the
   revision, relevant invariants, existing results and remaining questions.
5. **Resolve findings.** Reproduce the issue, add a focused regression check,
   push the repair and review the affected range. Leave covered full suites
   to CI on each revision. Track each finding with its disposition and evidence.

## Choose the cheapest experiment that answers the question

| Question | Experiment | Evidence to keep |
| --- | --- | --- |
| Did a deterministic check improve? | Replay saved outputs through both versions offline. | Both directions of pass/fail changes and inspected examples |
| Did the rubric change the verdict? | Regrade frozen outputs on changed criteria. | Paired decisions and grading cost |
| Does the product behave differently? | Generate once on a few previously failing cases and controls. | Fresh outputs and targeted scores |
| Does it generalize? | Expand across cases, families and effort levels with one repeat. | Per-case results and held-out performance |
| Is the lead stable and worth the cost? | Bring the leading two or three variants to three repeats, counting the first. | Spread, judge disagreement, latency and cost per usable result |
| Is a new judge useful? | Try two saved cases with opposite disagreements plus a weak control. | Reasons, token use and quota change |

### Worked example

Two generators × two cases × one repeat produce **4 outputs**. Three judges
each grading one criterion give **12 verdicts**. Expanding to six cases with
the same settings adds **8 outputs and 24 verdicts**. Taking one generator
from one to three repeats across all six cases adds **12 outputs and 36
verdicts**. The cumulative total is **24 outputs and 72 verdicts**.

Before spending, dry-run the plan and reconcile new and reused counts.
Match generation by input, product version, model, settings and repeat.
Match verdicts separately by output content, criterion, judge and settings.
A rubric edit can reuse an output while invalidating its verdict. Recover
completed records after infrastructure failures. Count refusals, malformed
outputs and invalid grades as observed outcomes. Report unpriced usage as
unknown and separate new spend from historical spend.

## Decide when to stop

Compare paired results against the original success criteria. When a small
lead disappears across repeats, report the uncertainty. When the remaining
failures come from the grader, improve measurement. When held-out examples
meet the goal, close with the smallest supported change and its trade-offs.

Use one row per decision in the handoff.

| Revision | Hypothesis | Evidence | Decision | Remaining risk | Next owner |
| --- | --- | --- | --- | --- | --- |
| Candidate B | Export clips the last sentence | Deadline present in raw text and missing after export | Repair exporter | Very long inputs still untested | Export author |

For detailed procedures see [model panels](../skills/convene-model-panel/SKILL.md)
and [cross-agent review](../skills/cross-agent-review/SKILL.md).
