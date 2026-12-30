---
name: sztafeta
description: Conduct a multi-model relay (Sztafeta, sztafetę) toward one product goal. The conductor picks the best-suited model for each change, has another model family review it, and carries the same evidence from diagnosis or mockup through repairs to a before/after comparison. Use when several models should share the diagnosis, design, implementation and checking of one outcome. Do not use for handing out or splitting tasks between models without cross-review or a shared comparison (use agent-delegation), opinions or proposals alone (use convene-model-panel), review of an already committed change (use cross-agent-review), or a tracker-led campaign (use orchestrate-work-campaigns).
---

# Sztafeta

You are the conductor. One thread holds the goal and the evidence while different models do the work.

Keep one short record: goal, requested endpoint, constraints, baseline revision, sample inputs, success criteria, and for each change its author, reviewer, thread link and state. Update it when the user steers the work.

## Run the relay

1. **Set the baseline.** Read the project's delivery rules. Save one failing example and one control that works. Compare the raw result, each transformation and the verdict, then run the smallest probe that separates the likely causes.
2. **Ask for independent diagnoses when the cause is disputed or the user wants a panel.** Use `convene-model-panel` with the same evidence. For a "full panel" name Astra, Sol, Fable, Opus and Neon unless the user gives a lineup.
3. **Mock up open design choices when asked.** Let the user switch between variants with the same input and selection, and try the switch yourself before sharing. Turn the feedback into observable checks. If the user asked only for advice or a design, deliver it and stop here.
4. **Hand each change to its author.** [Pick the author](#pick-the-author), then use `agent-delegation` to start them. Give every concurrent change its own worktree and branch, and record the parent revision of dependent ones.
5. **Review while CI runs.** Open the draft under the project's delivery rules, then use `cross-agent-review`, which owns reviewer selection, findings and rounds. Tell it the model that actually wrote the change. Send confirmed findings back to the same author. In a tracker-led campaign, `orchestrate-work-campaigns` owns the work units and their state.
6. **Compare with the baseline.** Replay the saved inputs on the candidate and try a fresh case. Report improvements and regressions in pairs. For a rubric change, regrade the saved outputs. Before widening a model sweep, estimate new and reused calls against the budget. Repeat close results when noise could change the decision. Show visual changes with `compare-screenshots` and code changes with `compare-code` or `review-by-change` when an interactive view helps the user judge them.

Close with the result against the success criteria, the PR and thread links, the tested revision, who wrote and reviewed each change, unknown costs, remaining risk and the next owner.

## Pick the author

Choose afresh for each change. There is no turn order, so one model may write several changes in a row. A lineup or rotation the user asks for wins. Weigh:

- **Task.** Which model suits this kind of work, judged by its results earlier in this relay before its general reputation?
- **Context.** Who already diagnosed the problem or wrote the neighboring code? Continuing that thread is often cheaper than briefing a new author. Check that the model can reach the files and tools it needs.
- **Quota.** Which models have enough left to finish the change and its repairs? Read quota where the client or T3 Code shows it. Report it as unknown otherwise.

Keep a model from another family available to review. A review by the author's own family does not count as independent. If only one family is available, continue the work, report the missing review and leave its gate open.

Record the choice with a one-line reason, such as "Opus: traced the exporter bug, quota available". Change authors when the evidence or quota changes, and pass on what the first one finished.

## Hand over the work

`agent-delegation` owns the routes, access and recovery. In T3 Code it starts a `delegate_task` child with `isolation: "worktree"`, which the user can open as a thread. If T3 Code has no route to the chosen model, use its native subagent or local script route for that assignment only and leave the other threads running. Link each thread, or give the session ID and app, as soon as it starts.

Put in the brief:

- the goal, baseline revision and accepted decisions
- the failing input, the control and the regression check to add
- the files in scope and what must keep working
- who commits, pushes and opens the draft
- which checks CI already covers

For repairs, continue the author's own thread or session. Check the actual diff and commit against the brief before review starts.

## Example

"Sztafeta: Find out why exports lose dates, fix it and take it through Ready."

Compare a dated record with its export and its grade. The date is there before the export and missing after it, so the exporter is at fault. Astra traced that code during the diagnosis and has quota left, so Astra writes the fix in its own worktree. Opus reviews the draft with the failing record and a control that has no date. Both exports and a new date format are then checked. If the grader needs a change next, choose its author again.
