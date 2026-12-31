# Agent customizations

Version-controlled global guidance and reusable custom skills for Codex,
Claude Code, GitHub Copilot, and Antigravity on Windows. This repository is the
reviewed source of truth; the tools' live configuration directories are
deployment targets.

For work in a product checkout, start with [Engineering changes](packages/sdlc/README.md).
The one-page guide and four runnable examples work from a copied directory.
They are separate from the personal installation.

## Contents

- `AGENTS.md` with the root `CLAUDE.md` import — repository development and
  full-delivery policy shared by Codex, Claude Code, GitHub Copilot, and
  Antigravity.
- `global/shared.md` with target files in `global/agents/<target>.md`
  (`codex.md`, `claude.md`, `copilot.md`, `antigravity.md`) — canonical
  personal guidance composed into each target's installed instruction file.
- `skills/<name>/` — reusable skills, optionally customized per target via
  `skills/<name>/agents/<target>.md` and
  `skills/<name>/agents/<target>-references/` (deployment installs only the
  matching target's overlay files and excludes `tests/` and other targets'
  files):
  - `skills/agent-delegation` — hand one assignment to one model through T3
    Code, a native subagent, or the local Claude Code, Codex, Antigravity or
    Copilot CLI, with access profiles and one JSON receipt, shared by
    Codex, Claude Code, GitHub Copilot, and Antigravity. The CLI scripts need
    Node 20+. The review controller and model panel share this runtime
    for local clients, including persisted Codex Desktop threads.
  - `skills/clean-copy` — remove redundant interface copy while preserving
    information users need to act, shared by Codex, Claude Code, GitHub
    Copilot, and Antigravity.
  - `skills/closeout-merged-pr` — verify merged pull or merge requests on the
    fetched target, fast-forward clean checkouts, remove obsolete owned local
    and remote branches and worktrees with lease checks, and close verified
    superseded replacement PRs, shared by Codex, Claude Code, GitHub Copilot,
    and Antigravity.
  - [compare-code](skills/compare-code/SKILL.md) — a searchable split or
    unified HTML diff for a PR, a repair range or selected files.
  - [compare-screenshots](skills/compare-screenshots/SKILL.md) — matched
    browser captures with a slider, side-by-side and stacked views.
  - [review-by-change](skills/review-by-change/SKILL.md) — an agent groups
    a Git range by behavior and pairs related code, documentation and tests
    in a standalone HTML review with fragment progress. Requires Git and Python 3.10+.
  - `skills/convene-model-panel` — coordinate independent investigations
    during requirements gathering, fresh design, preliminary-solution review,
    and implementation troubleshooting, with version-bound draft reviews and
    user-steered selection, shared by Codex, Claude Code, GitHub Copilot, and
    Antigravity.
  - `skills/cross-agent-review` — [one to three independent reviewers](skills/cross-agent-review/references/panel.md)
    with per-finding triage, scoped repairs, automatic expansion after round three
    and a five-round ceiling. Requires Node 20+ and the selected clients.
  - `skills/deep-research` — Codex-specific, evidence-driven research with
    independent source collection, contradiction checks, and citation auditing.
  - `skills/dyslexia-friendly-formatter` — format text for dyslexia-friendly
    reading without changing its content, shared by Codex, Claude Code, GitHub
    Copilot, and Antigravity.
  - `skills/execute-campaign-work-item` — scoped execution and evidence-backed
    handoff for one controller-assigned campaign work item, shared by Codex,
    Claude Code, GitHub Copilot, and Antigravity.
  - [explain-test](skills/explain-test/SKILL.md) — turn a passing journey,
    failing assertion or diagnosis into a captioned MP4 and evidence timeline
    on all four agents. Uses Python 3.10+, Pillow and FFmpeg locally.
  - `skills/issue-triage` — audit open issues against live evidence, close
    resolved/obsolete/duplicate items, fix stale facts, remove overlap, and
    rank remaining work, shared by Codex, Claude Code, GitHub Copilot, and
    Antigravity.
  - `skills/jira-closeout` — maintain and close out primary Jira tickets
    anchored to authorized delivery work, cross-team handoffs, split
    follow-ups, and completed project epics, shared by Codex, Claude Code,
    GitHub Copilot, and Antigravity.
  - `skills/lavish` — pinned, loopback-only HTML artifact review with
    annotations and guarded publishing, setup, and update operations for Codex.
  - `skills/managed-jobs` — durable supervision for long-running local
    processes, shared by Codex, Claude Code, GitHub Copilot, and Antigravity.
  - `skills/modernize-pr` — audit base-branch drift for conceptual conflicts,
    choose `MODERNIZE`, `REWORK`, or `CLOSE` before pushing, and rebase stale
    pull or merge requests safely, shared by Codex, Claude Code, GitHub
    Copilot, and Antigravity.
  - `skills/orchestrate-work-campaigns` — visible, coordinator-only control of
    multi-task delivery campaigns, shared by Codex, Claude Code, GitHub
    Copilot, and Antigravity.
  - [publish-pr-evidence](skills/publish-pr-evidence/SKILL.md) — share
    review, test and comparison reports as commit-linked GitHub PR artifacts
    with a short summary and a Markdown comment fallback.
  - `skills/shape-product-decisions` — evidence-labeled product shaping from an
    ambiguous request to a concrete decision and implementation handoff, shared
    by Codex, Claude Code, GitHub Copilot, and Antigravity.
  - `skills/shared-term` — a focused collaborative Windows Terminal workflow,
    shared by Codex, Claude Code, GitHub Copilot, and Antigravity.
  - `skills/store-secret-from-dialog` — a masked Windows dialog that sends a
    secret the user types to a command's standard input without it passing
    through chat, shared by Codex, Claude Code, GitHub Copilot, and
    Antigravity.
  - [Sztafeta](skills/sztafeta/SKILL.md) — conduct a multi-model relay from
    diagnosis through implementation, cross-family review and a before/after
    comparison, shared by Codex, Claude Code, GitHub Copilot, and Antigravity.
    See the [examples and diagram](docs/multi-model-iteration-workflow.md#examples).
  - `skills/take-over-work` — take over an existing pull or merge request,
    branch, or agent handoff while preserving contributor authorship and
    co-author credit and independently verifying behavior, shared by Codex,
    Claude Code, GitHub Copilot, and Antigravity.
  - `skills/teams-graph-connector` — shared Teams reading, history coverage,
    and message delivery guidance, with separate Codex Teams app and Claude
    Microsoft 365 (Graph) MCP connector customizations.
  - `skills/ux-review` — Codex-specific browser walkthroughs with
    evidence-backed, acceptance-testable UX findings.
- `plugins/claude/session-cost` — Claude Code plugin that shows the app and
  transcript session IDs, with copy buttons, and the session cost estimate in
  a band above the prompt.
- `hooks/codex` — Codex-specific managed-job lifecycle hooks.
- `hooks/claude` — Claude Code-specific managed-job lifecycle cleanup scripts.
- `hooks/shared` — shared hooks across targets:
  - `hooks/shared/closing-phrase` — Stop hook for Codex and Claude Code that,
    once per turn, requires rewriting an ending that dictates a reply phrase,
    offers a check instead of running it, or violates the 3-line closing footer
    consistency contract.
- `config/manifest.json` — the exact files, plugins, and hook registrations
  managed for each supported agent.
- `docs/customization-ownership.md` — classification, admission, ownership,
  precedence, and authoring rules for proposed customizations.
- `docs/deployment.md` — validation, drift inspection, explicit activation,
  backups, hook application, and deployment scope.
- `docs/maintaining-customizations.md` — maintenance rules for agent
  instructions, skill entrypoints, references, and progressive-disclosure
  validation.
- [Multi-model iteration](docs/multi-model-iteration-workflow.md) — a kickoff
  prompt, example model assignments and a worked evaluation plan.
- `scripts/verify.ps1` — validates structure and scans managed sources for
  common publication hazards.
- `scripts/evaluate-instructions.ps1` — runs input-only scenarios in fresh,
  read-only Codex or Claude sessions and scores their structured behavior
  against separately stored expectations; `-Suite skill-routing` scores which
  skill each request would load.
- `scripts/evaluate-instruction-actions.ps1` — exercises a bounded tool protocol
  in disposable repositories and scores file effects and call order.
- `scripts/status.ps1` — reports drift between this repository and live agent
  installations.
- `scripts/install.ps1` — explicitly deploys reviewed sources to one or all
  live installations.
- `scripts/test.ps1` — exercises verification, sandbox installations, clean
  status, target isolation, and drift detection.
- `tests` — repository-local regressions plus separately stored behavioral
  evaluation prompts, expectations, and response contracts; none are installed
  into agent homes.

Claude Code loads personal instructions from `~/.claude/CLAUDE.md` and
personal skills from `~/.claude/skills`. Codex uses `~/.codex/AGENTS.md` and
`~/.codex/skills`. The [verifier](scripts/verify.ps1) checks the compiled global
and repository `AGENTS.md` files separately against the 32,768-byte limit.
GitHub Copilot uses `~/.copilot/copilot-instructions.md` and
`~/.copilot/skills`. Antigravity loads a single reviewed plugin at
`~/.gemini/config/plugins/agent-customizations/` containing `plugin.json`,
`rules/AGENTS.md` (subject to Antigravity's 24,000-byte per-file rule limit),
and `skills/`. The manifest composes `global/shared.md` with the applicable
`global/agents/<target>.md` during installation, filters per-skill target
overlays, reuses portable skills where possible, and keeps tool-specific skills
on their compatible targets. Codex uses each selected model's built-in prompt.
For an existing installation, see
[switch to stock Codex prompts](docs/deployment.md#switch-to-stock-codex-prompts).

## Why deployment is explicit

Symlinks and junctions are not the default because switching branches or
editing a worktree could otherwise change global agent behavior immediately.
The install step creates a deliberate boundary between reviewing a change and
activating it.

## Requirements

- PowerShell 7
- Git for clean-branch deployment checks
- A local Codex, Claude Code, GitHub Copilot, and/or Antigravity installation

All four agents share the three PR evidence skills. Their helpers use Node 20+.
GitHub publication uses authenticated `gh api`. For viewing, enable Pull Request
Artifacts under Feature preview on GitHub.com. The [GitHub examples](https://github.com/github/pr-artifacts-getting-started)
inspired the assessment prompt and matched screenshot walkthrough. Both HTML
reports also work locally. The code report includes both split and unified
rows in the HTML. Native radio controls switch the code and screenshot layouts
even in previews that skip startup scripts.

## Quick start

Repository changes follow the [delivery workflow](AGENTS.md). Validate, commit,
push, open a draft PR, run CI and opposite-agent review in parallel, triage
findings and mark the PR ready when its gates pass. For a requested merge,
follow the [current-head merge rules](AGENTS.md#checks-and-merge).

Validate the repository:

```powershell
pwsh ./scripts/verify.ps1
```

Run the full deterministic test suite (runs `verify.ps1` plus all deterministic
checks and deployment smoke tests, matching CI):

```powershell
pwsh ./scripts/test.ps1
```

Run live behavioral instruction evaluations (these invoke the selected agent
CLI and may incur usage):

```powershell
pwsh ./scripts/evaluate-instructions.ps1 -Target all
```

Run the live skill-routing suite after adding a skill or changing a skill
description, once per Claude model expected to load the skill:

```powershell
pwsh ./scripts/evaluate-instructions.ps1 -Suite skill-routing -Target claude -ClaudeModel haiku
```

Run the small live action suite for a consequential instruction change:

```powershell
pwsh ./scripts/evaluate-instruction-actions.ps1 -Target all
```

Both live suites consume CLI usage and should run under `managed-jobs` when
launched by an agent. Select a bounded case set with `-CaseId` and explicit
identities with `-CodexModel` / `-ClaudeModel` (and optional
`-CodexReasoningEffort` / `-ClaudeEffort`); empty or unknown case filters
fail before any client launches. Each invocation creates a unique run beneath
`-OutputDirectory` (or the printed temporary parent). Runs retain private raw
stdout/stderr, prompts, responses, per-invocation identity metadata, and an
incremental `summary.json`, including on failure. Do not commit these artifacts.
Native output is flushed to logs as it arrives; START means invocation began,
not that useful output or a validated response exists. Requested model aliases
and observed effective models are separate; missing native identity is unknown.
The action suite uses a controlled JSON tool protocol: requests execute real
bounded file edits and local checks; publication always returns unavailable
without contacting a remote. User messages are injected between tool requests
to test authorization and stop boundaries. It retains traces and disposable
repositories at its printed artifact path. It does not test native CLI tool
integration or real-time interruption of an in-flight tool. The deterministic
dispatcher/scorer tests run in `test.ps1` without paid agents. On Windows the
Codex action client selects the documented elevated sandbox; prepare that
sandbox before running the suite. It does not fall back to full access. Failed
behavior checks remain failures with traces; do not weaken their expectations
just because the agent answered classification cases correctly.

Compare live installations:

```powershell
pwsh ./scripts/status.ps1
```

Deploy live guidance when requested or when the owner reports a merged
change to managed sources. Use `scripts/status.ps1` for inspection. See
the [deployment guide](docs/deployment.md) for previews, target selection,
activation, backups, and post-install hook requirements.

## Scope boundary

The manifest defines the reviewed instructions, skills, hook scripts, and hook
registrations managed for each target. Unrelated machine-local settings and
runtime state remain outside the repository. See the
[deployment scope](docs/deployment.md#scope-boundary) for the complete boundary.

Before adding guidance, use the [customization ownership and skill-admission
policy](docs/customization-ownership.md) to decide whether it belongs in global
guidance, a portable skill, a repository-local contract, or private/local
material. In particular, generic skills may coordinate repeated workflows and
discover target policy, but must not carry repository merge rules or private and
machine-specific state.

## License

MIT

Individual skill directories may include notices for adapted third-party
material.
