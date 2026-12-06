# Agent customizations repository

This repository is the reviewed source for the global guidance, skills, plugins, and hook registrations in `config/manifest.json`. Live Codex, Claude Code, GitHub Copilot, and Antigravity directories are deployment targets, not editing locations.

## Working rules

- Put shared defaults in `global/shared.md`, target guidance in `global/agents/<target>.md`, each skill in `skills/<name>/` (with optional target overlays in `skills/<name>/agents/<target>.md` and `skills/<name>/agents/<target>-references/`), and each plugin in `plugins/<target>/<name>/`. Classify changes with [customization ownership](docs/customization-ownership.md); portable skills discover repository contracts rather than embed them.
- Follow [maintenance guidance](docs/maintaining-customizations.md). Keep each skill's common path executable from `SKILL.md` alone; references hold uncommon branches and detail. Respect instruction budgets (32,768 UTF-8 bytes combined for Codex `AGENTS.md`; 24,000 UTF-8 bytes per rule file for Antigravity).
- Never import sessions, memories, logs, artifacts, managed-job records, credentials, plugin caches, or machine-generated configuration. Keep examples portable: no usernames, home paths, repository-specific absolute paths, tokens, or session identifiers.
- Develop on an agent-owned branch or worktree. `install.ps1` activates live configuration and requires deployment authority under [Request authority](#request-authority); it is not validation. Deploy from clean `main` unless explicitly authorized otherwise.

The manifest owns the managed-jobs, closing-phrase, and session-ledger hooks for Codex and Claude Code, the Git closeout hooks for Codex, and the session-ledger plugin hooks inside Antigravity's managed `plugins/agent-customizations/hooks.json` bundle, preserving unrelated machine-local entries. GitHub Copilot receives `managed-jobs` and `session-ledger` without automatic lifecycle hooks, and Antigravity receives `managed-jobs` without automatic lifecycle hooks (see [hook application](docs/deployment.md#apply-hook-changes) and their target overlays). Other machine-specific hooks stay outside this repository unless given a portable reviewed installer.

## Request authority

Explicit implementation commands authorize the full workflow through Ready (commit, push, PR, cross-review, readiness) unless limited. Questions, investigation, review, and design remain read-only or proposal-only until implementation is explicitly authorized.

Installation, live deployment, release, repository administration, protection bypass, and fabricated approval never fall under delivery authority; each requires explicit authority.

One standing grant: the owner's own report in this conversation that a PR changing manifest-deployed sources has merged authorizes one installation of current `main`. Confirm the merge is on fetched `origin/main`, fast-forward clean local `main` to that commit, install under the [deployment guide](docs/deployment.md), and report the installed commit and `status.ps1` state. This installs everything merged up to that commit and grants nothing else (no other source, safeguard override, or discarding of live-only guidance). A merge the agent performed or merely observed is not that report. If any precondition fails, report it instead of installing.

## Full delivery workflow

Use **Prepare -> Implement -> Validate -> Review -> Ready** in progress updates with stage, evidence, and remaining work. Merge and deployment are separate authorized stages. This file owns repository gates; global guidance supplies defaults and skills own reusable execution.

### Prepare: establish the exact starting state

1. Confirm scope. Before editing, read this file, `README.md`, `config/manifest.json`, and each changed skill's `SKILL.md` and directly required references.
2. Fetch `origin`, identify `origin/main`, and record remote, branch or worktree owner, HEAD, upstream, and `git status --short --branch`.
3. For instruction corrections, check for an open instruction PR for the same outcome before branching. Reuse an agent-owned branch if this task owns it, the prior owner handed it off, or the prior task is verified finished. Confirm no active writer, use a clean checkout at the verified remote PR head, add the fix as its own commit, and reapply the [Ready gates](#ready-gate-and-refresh-points).
4. Otherwise, branch from verified `origin/main` in a clean agent-owned checkout or worktree:

| Target | Branch convention |
| --- | --- |
| `codex` | `codex/<short-task-slug>` |
| `claude` | `claude/<short-task-slug>` |
| `copilot` | `copilot/<short-task-slug>` (Copilot App worktree: rename via `rename_branch` to `<owner>-<short-task-slug>`) |
| `antigravity` | `antigravity/<short-task-slug>` |

Preserve dirty user checkouts; use an isolated worktree when unrelated changes and ownership are clear. Clarify overlapping work or required inputs before writing. Never reset, stash, overwrite, or absorb unrelated work. Stop on a stale, ambiguous, or mismatched base.

### Implement, validate, and commit

- Complete the scoped change and affected tests/docs. Keep one coherent problem per PR, preserve the public/private boundary, and separate distinct skill changes into separate commits when practical.
- Run `pwsh ./scripts/test.ps1` (runs `verify.ps1` plus all deterministic tests, matching CI) and `git diff --check` before committing. Run directly affected behavioral checks under [maintenance guidance](docs/maintaining-customizations.md).
- Inspect live drift with `pwsh ./scripts/status.ps1` (evidence, not install authority).
- Record validation results, skipped commands with causes, and remaining risk. Commit intentionally and push; local commits are intermediate.

### Pull-request identity

`kamkie` is owner, reviewer, approver, and administrator, and the active GitHub CLI account opens and mutates agent-authored PRs. Because `GH_TOKEN`/`GITHUB_TOKEN` override the stored account, verify `gh api user --jq .login` returns `kamkie` before PR mutations. Never switch accounts or substitute credentials; stop and report any login or access blocker.

### Review: opposite-agent review and triage

Every agent-authored PR needs initial opposite-agent review before Ready. After opening the draft PR, verify its head and start CI monitoring and initial opposite-agent review in parallel (separate managed jobs or native async tasks). Keep the review checkout clean and fixed until the round ends. Triage findings as they arrive; after a repair moves the head, re-monitor CI and apply `cross-agent-review` rules for later commits.

| Author target | Opposite-agent review and round 1 | Repair-commit trailer |
| --- | --- | --- |
| `codex` | `claude-runner` (Opus, medium effort): `/review <PR number>` from authoring checkout; later rounds read-only on repairs since last reviewed head | `Co-Authored-By: Claude <noreply@anthropic.com>` |
| `claude` | Codex branch review without leaving the assigned checkout | `Co-Authored-By: Codex <noreply@openai.com>` |
| `copilot` | `claude-runner` (Opus, medium effort) on non-Claude models (or Codex branch review when Claude is unauthenticated, out of quota, or still failing after one retry on a non-OpenAI model); Codex branch review on Claude models | Matching reviewer trailer |
| `antigravity` | `claude-runner` (Opus, medium effort) on non-Claude models (or Codex branch review when Claude is unauthenticated, out of quota, or still failing after one retry on a non-OpenAI model); Codex branch review on Claude models | Matching reviewer trailer |

- Beyond functional and safety defects in scripts, hooks, plugins, and tooling, reviewers check for: unintended behavioral changes or contradictory rules ([maintenance guidance](docs/maintaining-customizations.md#maintain-agent-instructions)); misplaced ownership or embedded repository contracts in portable skills ([customization ownership](docs/customization-ownership.md#classify-the-candidate)); private, machine-local, or generated material in reviewed sources ([Working rules](#working-rules)); a `SKILL.md` whose common path needs a reference ([skill entrypoints](docs/maintaining-customizations.md#maintain-skill-entrypoints-and-references)); or tooling mutating unowned machine-local entries ([deployment scope](docs/deployment.md#scope-boundary)). Wording preferences that change no agent decision are not findings.
- `cross-agent-review` owns triage, rejected findings, proportional re-review, post-review commit classification, and round limits. Behavior-neutral repairs may close with targeted validation and a recorded disposition.
- Record review results and every finding's disposition on the PR (the author posts evidence if the reviewer cannot). Evidence-backed rejection counts as triage without reviewer agreement; formal blocking reviews still gate Ready/merge and must never be bypassed.

### Ready gate and refresh points

Keep one delivery record. Refresh after a push or review, immediately before and after marking Ready, immediately before merge, and when feedback, checks, ownership, or policy invalidate evidence. Fetch remote head, thread-aware unresolved feedback, latest reviews and SHAs, required checks, draft state, mergeability, and blocking-review state; reuse valid evidence between events.

Mark Ready only for the intended remote head with passing required checks, review coverage or documented `cross-agent-review` disposition, all findings triaged, no unresolved blocking feedback or applicable `CHANGES_REQUESTED`, and clean mergeability. Reassess if the head moves; return to draft if a gate fails after Ready. Formal blocking reviews must be cleared. Owner authorization is a merge gate, never invented by the author.

### Owner approval, checks, and merge

GitHub disallows self-approval by `kamkie` on PRs it authored, so owner authorization is `kamkie`'s explicit merge instruction for the current head (lapsing if the head moves). Never fabricate approval or reuse stale authority.

When current-head owner authorization, review disposition, triage, passing required checks, non-draft state, and clean mergeability all pass, merge with `--merge --match-head-commit <sha>`. If only required checks are pending, wait and merge the authorized SHA; never enable auto-merge (which could merge a later head). Otherwise leave unmerged and report the unmet gate.

After merge, fetch `origin/main`, prove the landed commit is reachable, and report it before cleanup. Live deployment remains separately authorized.

### Delegated work inherits the whole workflow

Delegated prompts carry discovered base/ownership, scope, validation, commit/push/PR authority, review disposition, Ready gates, and merge/deployment limits. Reference canonical rules rather than inventing sequences. The coordinator verifies handoffs and finishes missing authorized stages; "implement and test" alone is incomplete.
