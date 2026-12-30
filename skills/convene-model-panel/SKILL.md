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

Write one fixed brief per round. Include the goal, constraints, prior decisions,
scope, sources and reply format. Separate observations from assumptions and
proposed fixes. Ask members to challenge the framing and earlier decisions,
explain the impact of gaps and cite evidence or a test. Give all members the
same access to the original evidence. Collect advice in separate replies and
keep the source unchanged. Corrections start a new round.

### Proposal round

State the current stage and revisit it as evidence changes. Ask what each
member checked, remaining uncertainty, next steps and trade-offs. Include
material under assessment and honor the requested number of options.

- **Requirements:** Describe symptoms, affected users, workflows and constraints.
  Ask for competing needs, causes, success measures and missing evidence.
  Separate researchable gaps from user decisions and present alternatives
  before narrowing the design.
- **Fresh design:** Give requirements and ask for independent designs,
  feasibility evidence, risks and trade-offs. Keep your own draft private.
- **Existing idea:** Test the idea and its rationale against the original need,
  counterexamples and alternatives including keeping, changing or replacing
  it. Diagnose an uncertain need first. Use proposals unless approval was requested.
- **Implementation failure:** Share expected and actual behavior, revision,
  reproduction, logs, tests and attempts. Ask for independent reproduction,
  local versus design causes, a repair and a regression check. For uncertain
  causes request a distinguishing test and the decision for each outcome.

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

Launch in parallel with one line naming the role, brief path and reply
format. Keep other replies and the coordinator's preference out of each
context. Start fresh for proposals and the first draft review. Resume each
member's own context for follow-up reviews or when the user requests prior
reasoning on a proposal. If unavailable, restart on the same model.

For native models use the runtime's pinned worker and save its final reply
to `round-<n>/reply-<member>.md`. For requested standalone sessions have each
session write its own reply file.

**Cross-model members:** In T3 Code use the shared delegation workflow per seat.
Send the same brief and save each returned reply in the round folder.
For CLI fallback load `managed-jobs` for `$jobs` and its sibling `Start-AgentJob.ps1`.
Use the role and lifetime in the runtime section. Keep the exchange folder
inside the working directory for Claude.

```powershell
$n = 1
$round = (Resolve-Path -LiteralPath "<absolute-exchange-folder>/round-$n").ProviderPath
$member = '<member-name>'
$workdir = '<repository root when the brief names repository files, otherwise the exchange folder>'
$prompt = "You are the $member panelist. Read $round/brief.md and reply in the format it asks for. Your final message is your reply."
$launch = Join-Path (Split-Path $jobs) 'Start-AgentJob.ps1'
$inputPath = "$round/prompt-$member.txt"
Set-Content -LiteralPath $inputPath -Value $prompt -Encoding utf8NoBOM
& $launch -Role '<external-role>' -Model '<model-id>' -Lifetime $lifetime `
    -Name "panel-<topic>-$member" -WorkingDirectory $workdir -PromptFile $inputPath `
    -OutputFile "$round/reply-$member.md"
```

Record the job ID and the provider ID from `Thread ready:` or the session line.
For a continuation add `-Resume` with the provider ID. If a Codex thread
has an active writer, start fresh with the member's earlier replies. Claude
defaults to Read, Glob and Grep. Use `-AllowedTools` for additional diagnostic
commands. Check the exit status and the new reply before counting it.

Give any other CLI the same contract: a pinned model, a recorded session ID for resumed rounds, and the final reply captured to `$round/reply-$member.md`. Start it in `$workdir` too. For Copilot also pass `--name panel-<topic>-$member`. The GitHub Copilot app lists the session when `$workdir` is inside one of its projects.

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
