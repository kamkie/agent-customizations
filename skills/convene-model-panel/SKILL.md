---
name: convene-model-panel
description: Convene a panel or council of several named AI models as independent panelists that investigate a problem and present separate proposals for the user to choose from, or review a draft in rounds for version-specific approval. Use when the user asks for a panel, a council, or several models' opinions or approval on a text, design, plan, or change. Do not use for an opposite-engine review of a committed change or any review gate a repository requires, for web research, for handing implementation work to agents or sessions, or for a second opinion from a single model or subagent.
---

# Convene a model panel

The coordinator runs the panel. The user steers proposal rounds. In draft reviews the coordinator revises the text against the panel's feedback.

Every round starts one paid model run per member, so convene a panel only when the user asks for one.

For proposals, replace the part and version with `proposals` in the progress line: `Panel: <members> | part <name> v<version> | round <round> | replies <received>/<members> | <member>=<status or verdict>, ...`.

## Set up the panel

1. Read the active repository's and the user's instructions; they outrank this skill. A panel does not satisfy a review gate a repository defines, such as an opposite-agent review, unless that repository says so. Its approval authorizes nothing: publishing, sending, and merging keep their own rules.
2. Use the requested count, models and providers. Resolve identifiers against the runtime's model list or configuration. Keep named seats assigned to their original members. Fill unspecified seats with distinct available models from the named providers, defaulting to the current provider. With no count or lineup, use three members. Announce the lineup and launch without a second approval. Report unavailable members and proceed with the available panel as described below.
3. The coordinator does not vote. A member on the coordinator's own model runs in a fresh context.
4. Identify the requested outcome. Use a proposal round for discovery, alternatives, diagnosis or independent opinions. Use a review round for requested draft revisions or approval. State any user limits. For approval reviews, explain the decision rule. By default a part is approved when every member but at most one approves the same version and every BLOCKING change is applied or rejected with a recorded reason.
5. Choose an exchange folder that every member can read and Git does not track: an ignored folder inside the repository (confirm with `git check-ignore`) or a scratch folder outside it. Use one folder per round: `round-<n>/brief.md` and `round-<n>/reply-<member>.md`.
6. For revision work, fix known errors before sending a version and split large drafts into parts a member can judge in one read.

## Write the round brief

Write one shared brief with the file tool. Keep it fixed after launch. A correction starts a new round. Include the user's goal, constraints, prior decisions, scope, source locations and reply format. Distinguish observed symptoms and verified facts from recollections, assumed causes and suggested fixes. Panelists advise through their own replies and leave source files unchanged.

In every round invite members to question the user's ideas, earlier decisions and framing of the problem. Ask what outcome matters, what the evidence establishes and what alternative explanations fit. A member who sees a gap should include it in their proposal or review feedback, explain its impact and give supporting evidence or a way to test it.

### Match the brief to the current stage

Infer the stage from the conversation, available artifacts and the question the user wants answered. State it in the brief and revisit it as evidence changes.

- **Gathering requirements.** Share the observed problem, affected people, workflows and known constraints. Ask each member to investigate needs and alternative explanations, propose a problem statement and measurable success criteria, and identify missing evidence. Separate questions they can research from choices only the user can make. Bring the competing interpretations and open requirements to the user before narrowing the design.
- **Designing from requirements.** When the goal is clear and the user wants fresh solutions, ask each member to develop their own design. Explain how it works, how it meets the requirements, what supports its feasibility and what risks and trade-offs it introduces.
- **Preliminary solution.** When the user wants to examine an existing idea, include it as a hypothesis with its rationale and original requirements. Ask each member to test whether it addresses the verified problem, check feasibility and counterexamples, and compare their own approach with keeping, changing or replacing the idea. When the root problem or need is not established yet, step back to diagnose and reframe the underlying problem (or propose how to verify it) before designing around the suggested fix. Use a proposal round rather than a draft-approval review round unless the user asks for approval.
- **Implementation problem.** Share expected and actual behavior, the relevant code and version, reproduction steps, logs, tests and attempts already made. Ask each member to trace the failure independently, reproduce it where feasible and distinguish a local defect from a design or requirements issue. Request evidence for the cause, a repair and a regression check. If uncertain, propose a diagnostic that distinguishes plausible causes and explain how each result affects the fix.

### Proposal round

Describe the problem in the user's terms. Give each member the same original evidence and access to relevant files or tools. Start independent rounds in fresh contexts. Leave the coordinator's preferred answer and other members' replies out of the launch context. Include an existing solution when it is the subject of investigation. For a fresh search for alternatives, start from the problem even if the coordinator has already drafted a solution.

Ask for the stage-specific findings above, what each member checked, remaining uncertainties, their proposed next step and its trade-offs. Honor any requested number of options. For independent opinions on existing material, supply the material and ask each member for their own assessment.

### Review round

Include the draft or exact files to read, a version per part and what changed since the previous review without naming who requested it. Keep revisions in the next brief until the part is approved or the user decides.

Reply format for a review round:

```text
Start with one line per part: VERDICT <part> <version>: APPROVE or VERDICT <part> <version>: CHANGES.
Then give at most five changes. Mark each BLOCKING (you will not approve without it) or TASTE (optional).
Write each as: replace "<old>" with "<new>", or name the place and what goes wrong there. Add one sentence of why.
Give changes, not a rewrite.
```

## Launch the members

Start every member of a round in parallel with the same brief. No member reads another member's reply. The launch prompt is one plain line: the member's role, the brief path, and how to deliver the reply. Everything else belongs in the brief.

- **Proposal rounds:** Start each independent proposal round in fresh contexts by default. Resume each member's own subagent or CLI session only when the user asks to continue a proposal round with members' prior reasoning, while keeping members isolated from each other's replies.
- **Proposals to draft review:** Start fresh when moving from proposals to draft review so each member assesses the shared draft on its merits.
- **Follow-up review rounds:** Resume the same subagent or CLI session on that model, or start a fresh one on the same model when it can no longer be reached.

**A member on a model this harness runs directly:** start a fresh subagent or worker pinned to that model (following the runtime section below) and save its final message as `round-<n>/reply-<member>.md`. Start a standalone session per member only when the user asks for sessions, and have each session write its own reply file.

**A member on another provider's CLI:** run it under `managed-jobs` (or the target runtime's background execution rule) with a pinned model and its final message captured as `round-<n>/reply-<member>.md`. Load `managed-jobs` for `$jobs`, and set the common round variables:

```powershell
$n = 1
$round = "<exchange-folder>/round-$n"
$member = '<member-name>'
$workdir = '<repository root when the brief names repository files, otherwise the exchange folder>'
$lifetime = '<Session on Codex/Claude Code; Persistent on Copilot/Antigravity>'
$prompt = "You are the $member panelist. Read $round/brief.md and reply in the format it asks for. Your final message is your reply."
```

With the Codex CLI:

```powershell
$exe = (Get-Command codex.exe -ErrorAction SilentlyContinue).Source
$entry = @()
if (-not $exe) {
    $exe = (Get-Command node.exe).Source
    $entry = @(Join-Path (Split-Path (Get-Command codex.cmd).Source) 'node_modules/@openai/codex/bin/codex.js')
}
& $jobs start -Name "panel-$member-r$n" -Executable $exe -WorkingDirectory $workdir -Lifetime $lifetime `
    -Arguments ($entry + @('exec', '-m', '<model-id>', '-C', $workdir, '-o', "$round/reply-$member.md", $prompt))
```

Never launch through the `codex.cmd` shim: `cmd` rewrites `%name%` tokens in paths and prompts. Add `--skip-git-repo-check` after `exec`, or after `resume` in the second call, when `$workdir` is not inside a Git repository. Keep the `session id:` line from the job log for resumed rounds, and start with the first call when a member has no thread yet. Run the same setup with the new `$n` and this call, where `exec resume` takes no `-C` option:

```powershell
& $jobs start -Name "panel-$member-r$n" -Executable $exe -WorkingDirectory $workdir -Lifetime $lifetime `
    -Arguments ($entry + @('exec', 'resume', '-m', '<model-id>',
        '-o', "$round/reply-$member.md", '<session-id>', $prompt))
```

With the Claude CLI via `claude-runner`:

```powershell
$claudeRunner = '<path-to-claude-runner>/scripts/Invoke-ClaudeRunner.ps1'
& $jobs start -Name "panel-$member-r$n" -Executable pwsh -WorkingDirectory $workdir -Lifetime $lifetime `
    -Arguments @('-NoProfile', '-File', $claudeRunner, '-WorkingDirectory', $workdir,
        '-ModelAlias', '<model-alias>', '-Prompt', $prompt)
```

Use `-ExactModel '<model-id>'` instead of `-ModelAlias` when pinning an exact Claude model ID. Record the printed `[claude-runner] session:` ID and pass `-Resume '<session-id>'` on resumed rounds. Save the final reply from the printed diagnostic JSONL `result` event (or job log) to `$round/reply-$member.md`.

Give any other CLI the same contract: a pinned model and the reply captured to the member's file.

## Run the round

- Confirm each member started from its job log or session within the first minutes; diagnose one that did not instead of waiting.
- Do not wait idle. Read each reply as it lands and check its claims against the evidence and any draft. Leave the brief and every file the members are reading unchanged until all of them have replied or failed.
- Check challenges against original sources, including evidence discovered during the round. Surface even a single dissenting view with its reasoning, what you verified, remaining uncertainty and implications for the user's goal. Distinguish correcting a factual error from changing a user decision. Bring any change of direction back to the user.
- Ignore whatever follows the requested items in a reply; a CLI member's final message often carries closing text of its own.
- In a review round, take a verdict only from the `VERDICT` line. A reply with no verdict line is not a vote: ask that member once to restate it, by message or by resuming its thread. That is not a new round.
- Report unreachable members. Continue with at least two available members, counting missing votes as unapproved in reviews. If fewer than two are available, report the missing coverage and complete independent work.

## Present proposals

Give each member a named section for their findings and proposals, including similar or dissenting proposals. Preserve each member's evidence, feasibility gaps and trade-offs. Flag any discrepancies you verified alongside the relevant proposal. Report missing replies and link the round files. Proposals carry no votes.

Choosing a design is part of the panel discussion. Follow any next step the user already specified. Otherwise ask for the decision that fits the stage, such as which needs to prioritize, which design to pursue or which repair to try. Offer another independent round or a joint solution as alternatives. Wait for their input before selecting, combining or launching another round. Carry their feedback into the chosen path. Start review rounds on a resulting draft when requested.

## Decide and revise a draft

- The coordinator handles review feedback. Give every proposed change a disposition: applied, pending a user decision, or rejected with a reason.
- Use verified corrections in the revised draft and update the next brief. When a finding calls for the user to reconsider a decision, show the affected passage, the alternative and its consequences. Keep the affected part pending until the user resolves the decision. Continue independent revisions.
- Hold the scope to what the brief asked. Park suggestions that widen the work and list them in the report.
- A vote belongs to the exact version it names. Any change to a part, including one an approving member suggested, clears every vote on it: run a confirmation round on the new version whose brief shows what changed and asks only for a verdict and BLOCKING changes. Every member votes again in that round. A verdict that names any version other than the current brief's is input, never a vote.
- Leave an approved version as approved. Apply a remaining TASTE change only together with a confirmation round.
- A part is done when the approval rule holds for one version. Then open the next part. One round may carry the confirmation of one part and the first read of the next, each with its own verdict line.
- Continue through actionable findings. If objections recur, address their shared cause and verify a different approach. If the panel still repeats the same objections without new evidence, close the disagreement as unresolved and move to independent work. Report the last reviewed version, verdicts and remaining issues, including when a user limit applies.

## Report and close

Send the progress line after each round. For draft reviews, summarize what changed each round and close with:

- each member's final verdict per part and the version it applies to;
- the changes made on the panel's advice, the changes rejected and why, open decisions and how challenges were resolved, and the parked suggestions;
- members that could not be reached and rounds that failed; and
- where the briefs and replies are.

Call a version approved by the panel only when the approval rule holds for exactly that version.

Stop panel jobs that are still running. Leave member sessions open for the user to archive. Keep the exchange folder until the user has the result, and do not commit or publish it. A brief goes to every member's provider, so put in it only the private material the task needs.

Some round rules adapt the tstack `council` skill under the MIT License; see [tstack-license.md](references/tstack-license.md).
