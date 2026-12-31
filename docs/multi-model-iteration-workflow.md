# Multi-model iteration

Use this playbook when a failure has several plausible causes, or when changing
both a product and its evaluation could make the score misleading. For a code
change with a clear regression test, go straight to implementation and review.

## Examples

Use [`$sztafeta`](../skills/sztafeta/SKILL.md) in Codex or describe the
relay in your client's usual syntax. The examples follow one search feature
at three different stages.

| Request | What you get |
| --- | --- |
| `Sztafeta: Ask the full panel why search misses accented names. Compare the explanations and give me a recommendation.` | A shared failing query, independent hypotheses and a probe that distinguishes indexing from display errors. |
| `Sztafeta: Mock up inline filters and a side drawer. Let me switch between them on a narrow screen.` | An interactive comparison that preserves the query and selection, with a recommendation about which layout leaves enough room for results. |
| `Sztafeta: Deliver the chosen drawer and the indexing fix through Ready. Pick the best author for each and replay the saved searches.` | Linked drafts, each with an author chosen for that change and a reviewer from another model family, CI results and a before/after comparison of the same queries. |

For example, if the index returns the right record but the results list
hides it, give the UI author that observation and drop the proposed index
change. The probe changes the work plan.

## Which skill owns the work?

Sztafeta keeps one product goal, the baseline and the handoffs together.
It uses the same specialist workflows available on their own.

| If you need only… | Start with | What it owns |
| --- | --- | --- |
| One assignment to one model | [agent-delegation](../skills/agent-delegation/SKILL.md) | T3 Code, native and script routes, access, session recovery |
| Independent proposals or a draft critique | [convene-model-panel](../skills/convene-model-panel/SKILL.md) | Member selection, independent replies and draft decisions |
| Review of a committed change | [cross-agent-review](../skills/cross-agent-review/SKILL.md) | Reviewer selection, repair rounds and dispositions |
| A tracker-led delivery campaign | [orchestrate-work-campaigns](../skills/orchestrate-work-campaigns/SKILL.md) | Work units, dependencies and tracker state |

For example, the panel can explain why a search fails. The author then
fixes it and the reviewer checks the committed change against that evidence.
The panel's recommendation and the reviewer's findings answer different
questions.

## How the work moves

```mermaid
flowchart TD
    A["Goal, evidence and endpoint"] --> B{"What is needed?"}
    B -->|Disputed cause| C["Probe that tells the causes apart"]
    B -->|Panel requested| R["Independent diagnoses, then a probe"]
    B -->|Design choice| D["Switchable mockup"]
    B -->|Known change| E["Pick author by task, context and quota"]
    E --> Q{"Can another family review this author?"}
    Q -->|No| E
    C --> F{"Requested endpoint"}
    R --> F
    D --> F
    F -->|Advice or design| G["Recommendation or mockup"]
    F -->|Delivery| E
    Q -->|Yes| N["Author works in own thread and worktree"]
    N --> H["Push draft"]
    H --> I["CI"]
    H --> J["Review by another model family"]
    I --> K{"Check current revision"}
    J --> K
    K -->|Repair| L["Same author fixes and retests"]
    L --> H
    K -->|Gates pass| O["Compare with baseline"]
    O --> P{"Another change needed?"}
    P -->|Yes| E
    P -->|No| M["Report outcome and hand off"]
```

## Who writes the next change?

The conductor chooses an author for each change by task, context and remaining
quota. There is no turn order. The reviewer always comes from another model
family. For example:

| Change | Author | Why | Reviewer |
| --- | --- | --- | --- |
| Index accented names | Astra | Found the cause during the diagnosis, so its thread already holds the evidence | Opus |
| Show the matched name in results | Astra | Same code path, and enough quota for repairs | Opus |
| Build the filter drawer | Opus | Made the mockup, while Astra's quota is nearly used up | Astra |

Before the author starts, the conductor checks that the project's review tool
accepts the pair. For example, Haiku may know the code and have quota left, but
the [cross-agent-review](../skills/cross-agent-review/SKILL.md) controller does
not accept Haiku as an author. If the project requires that controller, the
conductor picks an author it can review, such as Astra with Opus as reviewer.

If the user names an author or asks for a rotation, follow that instead and say
up front when it leaves a review missing.

## Kickoff prompt

Copy this into the conductor's thread and fill in the brackets. Keep the
panel sentences only if you want to pay for several independent diagnoses.
Include the mockup sentence when you want to explore a UI decision.

> Coordinate a multi-model iteration on [goal]. Start from [revision and
> evidence]. Success means [observable outcome], while [invariants] still hold.
> Use [budget and available models] and deliver through [endpoint].
> Run panelists, authors and reviewers in separate visible sessions where
> supported. Link each thread so I can follow and steer the work.
> Convene Astra, Sol, Fable, Opus and Neon for independent diagnoses. Give them the
> same evidence. Resolve disagreements with the smallest distinguishing test.
> Choose the author of each change by task, existing context and remaining
> quota, and tell me why. Have another model family review it. Push each
> coherent change as a draft before review and share CI coverage with everyone.
> For [UI decision], show [variants] in a switchable mockup and carry the
> chosen behavior into the acceptance checks. Compare the candidate with the
> baseline on saved examples, then on fresh cases where needed. Report what
> changed, what it cost, what remains uncertain and your recommendation.

## Example defaults

Use the model identifiers available in the active runtime. These are example
assignments at medium effort. Record the actual models and effort used.

[agent-delegation](../skills/agent-delegation/SKILL.md) starts each worker, with
T3 Code first. For example, if T3 Code can run Astra and Opus but has no route
to Neon, keep both T3 threads and start only the Neon seat through the local
script. Link each result to its assignment. Reviews of committed changes
follow [cross-agent-review](../skills/cross-agent-review/SKILL.md), which uses
one of two routes:

| Situation | Review route |
| --- | --- |
| The project asks for an independent review and T3 Code can run another family, even if that family's local client is missing | A T3 Code reviewer thread, with the range and verdict recorded on the PR |
| T3 Code has no model from another family, and a local client does | The controller script |
| The project requires the controller, a pinned local client or a native App review | The controller script, even if T3 Code could run the reviewer |
| Neither route can run another family | None. The draft stays open and the missing review is reported |

| Role | Starting lineup | Deliverable |
| --- | --- | --- |
| Conductor | The model in the thread where you start, such as Gemini 4 Neon | Plan, author choices, decision record and final recommendation |
| Full diagnostic panel | GPT-6.3 Astra, Sol, Claude Fable 5.2, Claude Opus 5.6, Gemini 4 Neon | Independent explanations and counterexamples |
| Implementation | Best fit for each change by task, context and quota | One owner per change with regression evidence |
| Cross-review | Another family, such as Opus for an Astra change or Astra for an Opus change | Reproduction, severity and proposed repair |
| Evaluation | Astra and Opus, with Neon for a three-family comparison | Per-case verdicts with quoted evidence and uncertainty |

Use a fresh context for each panel member, including Neon when it also
conducts. The conductor synthesizes replies. Each judge grades the same
anonymized output independently. With three judges, give each equal weight and
show individual results alongside the aggregate. Track disagreements by model
family, especially when a judge also generated a candidate.

## From a symptom to a change

1. **Freeze the baseline.** Record the revision, inputs, outputs, expected
   behavior, scoring rules and failing examples. Reserve fresh cases for the
   final check. Keep one short record of decisions, owners and evidence.
2. **Settle the cause.** Run the smallest probe that tells the likely causes
   apart. When the user asks for a panel, give each member the same input packet.
   Ask for a cause, a specific observation supporting it, a counterexample
   and a test that would change their mind. Run a small feasibility experiment
   when the answer depends on a library, device or runtime. For a second round, circulate
   the conflicting claims and new evidence only on disputed points. Record
   the remaining minority view and what would settle it.
3. **Isolate the cause.** For example, a summary may lose a deadline, an
   exporter may clip its final sentence or a grader may reject an equivalent
   date. Compare the original output, exported text and verdict. Fix the
   first layer where the evidence diverges. Separate product, validator and
   rubric changes when attribution matters.
4. **Deliver in parallel where independent.** Give each writer a branch and
   worktree from the verified base. For dependent changes, record the parent
   revision and target the parent branch. Keep the session links in the
   decision record so the user can return to each worker after handoff.
   Label work by feature until the host assigns a number, then link the real
   PR or MR and its parent in each handoff. Open a draft on the first
   coherent push. Start CI and independent review together under the
   project's delivery rules. Give reviewers the
   revision, relevant invariants, existing results and remaining questions.
5. **Resolve findings.** Reproduce the issue, add a focused regression check,
   push the repair and review the affected range. Leave covered full suites
   to CI on each revision. Track each finding with its disposition and evidence.

## Compare a design before building it

When the user wants a mockup, start with the decision they need to make.
For example, can someone find the active tool in a narrow window while
keeping the document visible?

1. **Make alternatives switchable.** Put the current layout and two proposals
   in one interactive mockup. Try icons alone, a label on the active tab and
   labels on every tab. Keep the same content, selection, scroll position and
   window size as the user switches. Provide a reset to the starting state.
2. **Make the interaction real.** Let the user open, switch and collapse
   panels and resize the window. Show which settings apply in each mode.
   Use sample data and label simulated values. Check the target toolkit's
   layout capabilities before recommending a variant.
3. **Iterate on the same example.** Update the mockup as feedback arrives.
   Record the chosen defaults and turn each correction into an observable
   check. For example, switching tools in the lower group leaves the upper
   group open, and reopening a hidden document restores its selection.
4. **Try the implemented behavior.** With implementation in scope, replay
   the same actions on the baseline and candidate builds. If the choice
   depends on speed or accuracy, compare working variants on the same saved
   inputs. Report the revision, active variant, observed result and remaining
   differences from the mockup. Recheck the latest build after a repair.

Choose the comparison that answers the outstanding question.

| Question | Interactive comparison |
| --- | --- |
| Which interaction feels clearer? | Switch variants in the mockup while performing the same task. |
| What moved in the build? | Use [compare-screenshots](../skills/compare-screenshots/SKILL.md) for a slider or side-by-side view at matching dimensions, theme and state. |
| Which changes explain the behavior? | Use [review-by-change](../skills/review-by-change/SKILL.md) to group related UI, logic and test changes. |
| What changed since the last review? | Use [compare-code](../skills/compare-code/SKILL.md) for a searchable diff between the reviewed and repaired revisions. |

Open the comparison and exercise its controls before sharing it. Include a
short task to try, the version labels and the trade-off to look for.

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
