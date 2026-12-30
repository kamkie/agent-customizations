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
4. For implementation, [launch the author](#launch-an-author) with the scope, baseline, accepted choices,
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

## Launch an author

In T3 Code use the shared delegation workflow with the implementation
role and a worktree for an isolated change. Otherwise use the host's
write-capable worker or task session pinned to the author
in the assigned worktree. Give it the brief and retain its ID for repairs.
When using Claude Code with the Codex companion installed, resolve its
`codex-companion.mjs` and use `task --write --prompt-file` with the brief
from that worktree. If the planned author has no writing route, report the
gap and use a capable native author with independent review where available.

For a Claude CLI fallback on Windows, load `managed-jobs` to resolve
`$jobs` and its sibling launcher. Use the installed `claude-runner` and
PowerShell 7.4+. Set `$lifetime` to `Session` with hooks or `Persistent` with
explicit cleanup. The author runs with `acceptEdits`. Pass project-specific
test and Git rules via `-AllowedTools` when authorized. The coordinator
runs outstanding checks and commits any remaining work in the author worktree.

```powershell
$launch = Join-Path (Split-Path $jobs) 'Start-AgentJob.ps1'
& $launch -Role ClaudeAuthor -Model opus -Name 'export-repair' -Entrypoint sztafeta `
    -Lifetime $lifetime -WorkingDirectory '<author-worktree>' `
    -PromptFile '<absolute-brief-path>' -OutputFile '<new-reply-path>'
```

Monitor the job through completion. For repairs add `-Resume` with the
printed Claude session ID and fresh brief and reply paths. Check the actual
worktree diff and commit against the handoff before starting review.

## Example

“Sztafeta: Diagnose why exports lose dates, repair the cause and deliver
through Ready.” Compare a dated record with its export and grade. If the
date disappears during export, assign the exporter fix to Astra. Give Opus
the draft, the failing input and a control with no date. Verify both exports
and a fresh date format, then report the review and CI evidence.
