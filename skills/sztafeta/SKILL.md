---
name: sztafeta
description: Coordinate a multi-model iteration (Sztafeta, sztafetę) for one product goal. Use for a relay of models alternating implementation and independent review, or a multi-model investigation that carries evidence through repairs and paired evaluation. Standalone panels, committed-change reviews and tracker-led campaigns have their own skills.
---

# Sztafeta

Coordinate the handoffs from one thread. Keep a short record of the goal,
requested endpoint, constraints, baseline revision, sample inputs, success
criteria and current owner. Update it when the user steers the work.

## Run a relay

1. Read the project's delivery rules. Discover available models, delegation
   tools and installed skills. Use the user's lineup. Example defaults are
   the current coordinator, Astra as first author and Opus as reviewer.
   Swap author and reviewer on the next change. Report unavailable roles
   and what that means for independent coverage.
2. Freeze one failing example and a control. Compare the raw result, any
   transformation and the verdict. Run the smallest probe that separates
   the likely causes. For a requested panel, use `convene-model-panel` with
   the same evidence and disputed questions. For “full panel”, pass Astra,
   Sol, Fable, Opus and Neon explicitly unless the user specifies a lineup.
3. For a requested mockup, let the user switch designs with the same input
   and selection. Exercise the switch before sharing. Turn feedback into
   observable checks. For advice or design,
   deliver the findings or mockup at that endpoint.
4. For implementation, give each author the scope, baseline, accepted choices,
   regression case, CI coverage and project gates. Link visible worker
   sessions where supported. Isolate concurrent edits and identify dependent
   branches by parent revision. Push a coherent draft before review under
   the project's workflow. Link the actual PR or MR and its current head.
5. Run CI alongside `cross-agent-review` for the committed change. Pass the
   intended reviewer and project requirements. Report any difference between
   the planned and actual reviewer. That skill owns reviewer selection,
   findings, repair rounds and dispositions. Send
   the evidence back to the author for focused repairs. Reuse matching
   results and leave covered suites to CI. For a tracker-led campaign,
   `orchestrate-work-campaigns` owns the work units and their delivery state.
6. Replay the baseline inputs on the candidate and check a fresh case.
   Compare paired improvements and regressions. For a rubric change, regrade
   saved outputs. Before expanding a model sweep, estimate new and reused
   calls against the budget. Repeat close contenders when uncertainty could
   change the decision. Report missing evidence and unknown costs explicitly.

Close with the outcome against the success criteria, handoff links, tested
revision, remaining risk and the next owner through the requested endpoint.

## Example

“Sztafeta: Diagnose why exports lose dates, repair the cause and deliver
through Ready.” Compare a dated record with its export and grade. If the
date disappears during export, assign the exporter fix to Astra. Give Opus
the draft, the failing input and a control with no date. Verify both exports
and a fresh date format, then report the review and CI evidence.
