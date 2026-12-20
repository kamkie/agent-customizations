---
name: convene-model-panel
description: Convene a panel or council of several named AI models as independent panelists that investigate a problem and present separate proposals for the user to choose from, or review a draft in rounds for version-specific approval. Use when the user asks for a panel, a council, or several models' opinions or approval on a text, design, plan, or change. Do not use for an opposite-engine review of a committed change or any review gate a repository requires, for web research, for handing implementation work to agents or sessions, or for a second opinion from a single model or subagent.
---

# Convene a model panel

The coordinator runs the panel. The user steers proposal rounds. In draft reviews the coordinator revises the text against the panel's feedback. This skill supports Claude Code as the coordinator.

Every round starts one paid model run per member, so convene a panel only when the user asks for one.

For proposals, replace the part and version with `proposals` in the progress line: `Panel: <members> | part <name> v<version> | round <round> | replies <received>/<members> | <member>=<status or verdict>, ...`.

## Set up the panel

1. Read the active repository's and the user's instructions; they outrank this skill. A panel does not satisfy a review gate a repository defines, such as an opposite-agent review, unless that repository says so. Its approval authorizes nothing: publishing, sending, and merging keep their own rules.
2. Use the requested count, models and providers. Resolve identifiers against the runtime's model list or configuration. Keep named seats assigned to their original members. Fill unspecified seats with distinct available models from the named providers, defaulting to the current provider. With no count or lineup, use three members. Announce the lineup and launch without a second approval. Report unavailable members and proceed with the available panel as described below.
3. The coordinator does not vote. A member on the coordinator's own model runs in a fresh context.
4. Identify the requested outcome. Use a proposal round for solutions, options or independent opinions. Use a review round when asked to assess a specific draft. State any user limits. For approval reviews, explain the decision rule. By default a part is approved when every member but at most one approves the same version and every BLOCKING change is applied or rejected with a recorded reason.
5. Choose an exchange folder that every member can read and Git does not track: an ignored folder inside the repository (confirm with `git check-ignore`) or a scratch folder outside it. Use one folder per round: `round-<n>/brief.md` and `round-<n>/reply-<member>.md`.
6. For revision work, fix known errors before sending a version and split large drafts into parts a member can judge in one read.

## Write the round brief

Write one shared brief with the file tool. Keep it fixed after launch. A correction starts a new round. Include the user's goal, constraints, settled decisions the panel should treat as fixed, scope, relevant facts, source locations and reply format. Panelists advise through their own replies and leave source files unchanged.

### Proposal round

Describe the problem in the user's terms. Leave the coordinator's proposed solution, preferred approach and other members' answers out of the brief and launch context. Give each member the same original evidence and access to the relevant files or tools. Start each independent round in fresh contexts, including when a previous session saw a suggested solution.

Ask each member to investigate the problem, check feasibility against the available evidence and develop their own solution. Request the same fields for each proposal:

- What did you check, what did you learn and what remains uncertain?
- How would your solution work and meet the user's requirements?
- What are its trade-offs and risks?

Honor any requested number of options. For independent opinions on existing material, include the material and ask for each member's own assessment.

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

Start every member of a round in parallel with the same brief. When moving from proposals to draft review, start fresh so each member assesses the shared draft on its merits. No member reads another member's reply. The launch prompt is one plain line: the member's role, the brief path, and how to deliver the reply. Everything else belongs in the brief.

**A member on a model this harness runs:** start a general-purpose subagent pinned to that model. Its final message is its reply; save it as the member's reply file yourself. For follow-up reviews, message the same subagent, or start a fresh one on the same model when it can no longer be reached. Start a session per member only when the user asks for sessions, and have each session write its own reply file.

**A member on another provider's CLI:** run it under `managed-jobs` with session lifetime and its final message captured as the reply file. Load `managed-jobs` for `$jobs`. With the Codex CLI:

```powershell
$n = 1
$round = "<exchange-folder>/round-$n"
$member = '<member-name>'
$workdir = '<repository root when the brief names repository files, otherwise the exchange folder>'
$exe = (Get-Command codex.exe -ErrorAction SilentlyContinue).Source
$entry = @()
if (-not $exe) {
    $exe = (Get-Command node.exe).Source
    $entry = @(Join-Path (Split-Path (Get-Command codex.cmd).Source) 'node_modules/@openai/codex/bin/codex.js')
}
$prompt = "You are the $member panelist. Read $round/brief.md and reply in the format it asks for. Your final message is your reply."
& $jobs start -Name "panel-$member-r$n" -Executable $exe -WorkingDirectory $workdir -Lifetime Session `
    -Arguments ($entry + @('exec', '-m', '<model-id>', '-C', $workdir, '-o', "$round/reply-$member.md", $prompt))
```

Never launch through the `codex.cmd` shim: `cmd` rewrites `%name%` tokens in paths and prompts. Add `--skip-git-repo-check` after `exec`, or after `resume` in the second call, when `$workdir` is not inside a Git repository. Keep the `session id:` line from the job log: follow-up reviews resume that thread, and a member that has no thread yet starts with the first call. Run the same lines with the new `$n` and this call, where `exec resume` takes no `-C` option:

```powershell
& $jobs start -Name "panel-$member-r$n" -Executable $exe -WorkingDirectory $workdir -Lifetime Session `
    -Arguments ($entry + @('exec', 'resume', '-m', '<model-id>',
        '-o', "$round/reply-$member.md", '<session-id>', $prompt))
```

Give any other CLI the same contract: a pinned model and the reply captured to the member's file.

## Run the round

- Confirm each member started from its job log or session within the first minutes; diagnose one that did not instead of waiting.
- Do not wait idle. Read each reply as it lands and check its claims against the evidence and any draft. Leave the brief and every file the members are reading unchanged until all of them have replied or failed.
- Ignore whatever follows the requested items in a reply; a CLI member's final message often carries closing text of its own.
- In a review round, take a verdict only from the `VERDICT` line. A reply with no verdict line is not a vote: ask that member once to restate it, by message or by resuming its thread. That is not a new round.
- Report unreachable members. Continue with at least two available members, counting missing votes as unapproved in reviews. If fewer than two are available, report the missing coverage and complete independent work.

## Present proposals

Show every proposal separately under its member's name, including similar or dissenting proposals. Preserve each member's evidence, feasibility gaps and trade-offs. Flag any discrepancies you verified alongside the relevant proposal. Report missing replies and link the round files. Proposals carry no votes.

Choosing a design is part of the panel discussion. Follow any next step the user already specified. Otherwise ask which proposal to pursue, what to investigate in another independent round, or how to develop a joint solution together. Wait for their input before selecting, combining or launching another round. Carry their feedback into the chosen path. Start review rounds on a resulting draft when requested.

## Decide and revise a draft

- The coordinator handles review feedback. Give every proposed change a disposition: applied, or rejected with a reason.
- The user's rulings and the stated facts outrank the panel. Reject a change that contradicts one and report it as kept against panel advice. When several members dispute the same ruling, tell the user; do not overturn it.
- Check a proposed change against the facts before applying it. Do not apply a change that brings in a fact the brief did not supply.
- Hold the scope to what the brief asked. Park suggestions that widen the work and list them in the report.
- A vote belongs to the exact version it names. Any change to a part, including one an approving member suggested, clears every vote on it: run a confirmation round on the new version whose brief shows what changed and asks only for a verdict and BLOCKING changes. Every member votes again in that round. A verdict that names any version other than the current brief's is input, never a vote.
- Leave an approved version as approved. Apply a remaining TASTE change only together with a confirmation round.
- A part is done when the approval rule holds for one version. Then open the next part. One round may carry the confirmation of one part and the first read of the next, each with its own verdict line.
- Continue through actionable findings. If objections recur, address their shared cause and verify a different approach. If the panel still repeats the same objections without new evidence, close the disagreement as unresolved and move to independent work. Report the last reviewed version, verdicts and remaining issues, including when a user limit applies.

## Report and close

Send the progress line after each round. For draft reviews, summarize what changed each round and close with:

- each member's final verdict per part and the version it applies to;
- the changes made on the panel's advice, the changes rejected and why, the rulings kept against it, and the parked suggestions;
- members that could not be reached and rounds that failed; and
- where the briefs and replies are.

Call a version approved by the panel only when the approval rule holds for exactly that version.

Stop panel jobs that are still running. Leave member sessions open for the user to archive. Keep the exchange folder until the user has the result, and do not commit or publish it. A brief goes to every member's provider, so put in it only the private material the task needs.

Some round rules adapt the tstack `council` skill under the MIT License; see [tstack-license.md](references/tstack-license.md).
