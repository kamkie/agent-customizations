# Agent customizations

## Working rules

This repo owns the reviewed customizations mapped by `config/manifest.json`. Edit sources here, never installations. Follow [ownership](docs/customization-ownership.md) and [maintenance](docs/maintaining-customizations.md). Use `global/shared.md` for defaults, `global/agents/<target>.md` for overlays, `skills/<name>/` for portable workflows (discover repo contracts, keep the common path in SKILL.md, target adapters under agents/), `plugins/<target>/<name>/` for plugins. `verify.ps1` checks global and repo Codex AGENTS.md separately at 32,768 UTF-8 bytes. Antigravity caps each rule at 24,000.

Exclude private, generated and machine-local material, including sessions, credentials, artifacts, logs and identifiable examples. Preserve unrelated local entries. The manifest owns managed-job and closing hooks for Codex and Claude. Copilot and Antigravity manage jobs manually. See [deployment](docs/deployment.md).

## Request authority

Apply the [shared workflow](global/shared.md#authority). Carry repository changes through Ready without permission prompts. Continue through merge and deployment when included in the requested outcome.

When the owner reports a merged PR changing manifest-deployed sources, install current main once, including intervening changes. Verify the merge on fetched origin/main, fast-forward clean main to that exact tip and follow the deployment guide. Report the installed commit and `status.ps1` result. Preserve live-only guidance.

## Full delivery workflow

Report stage, evidence and remaining work through Prepare -> Implement -> Validate -> Review -> Ready. Track any requested merge and deployment. Pass delegates the verified state, goal and canonical gates. Verify and finish handoffs.

### Prepare: establish the exact starting state

Read this file, README, manifest and affected skills and required references. Fetch origin. Record remote, origin/main, owner, HEAD, upstream and `git status --short --branch`. For instruction corrections check open PRs first. Reuse a matching agent branch only if owned, handed off or prior work verified finished, no active writer and clean at verified PR head. Add a separate commit and reapply gates.

Else start clean at verified origin/main as `<target>/<slug>` (codex, claude, copilot, antigravity). For Copilot App use the [worktree exception](global/agents/copilot.md#session-and-branch-lifecycle). Isolate clearly unrelated dirty work by worktree. Stop for overlap, missing inputs or uncertain or stale base. Never reset, stash, overwrite or absorb others' work.

### Implement, validate, and commit

One problem per PR with affected docs and tests. Separate distinct skills by commit when practical. Before commit run `git diff --check` and affected maintenance behavioral checks. Run `pwsh ./scripts/test.ps1` before commit except for small changes going straight to a new or existing PR. For those, first confirm the Verify workflow covers the planned PR event and leave the suite to CI. If coverage is uncertain, run it before commit. If the event falls through or Verify never starts, run it locally and report the missing CI check. Inspect drift via `pwsh ./scripts/status.ps1`. Record results, skips and risk. Commit and push.

Before PR mutations verify `gh api user --jq .login` returns `kamkie`. Stop on access or identity failure. Never switch credentials.

### Review

Open a draft, verify its head and start CI monitoring and opposite-agent review concurrently. Keep checkout clean and fixed per round. Codex authors use `claude-runner` Opus medium `/review <number>` in author checkout. Claude authors use Codex branch review in place. Copilot and Antigravity use Codex for Claude models, otherwise the Opus route above.

Use the installed cross-review panel with the PR number. Pin the primary with `--models '!opus' --primary claude` for OpenAI authors and `--primary codex` for Claude authors. For Gemini authors use `--primary opus-or-codex` to fall back to Codex immediately on Claude access/quota failure or after one retry for other failures. These constraints apply to the primary only. Use the skill's automatic expansion for additional reviewers.

Check behavior, safety, ownership, private data, skill self-sufficiency and unowned entries. Ignore stylistic preferences. Apply `cross-agent-review` for triage, repair scope, rounds and dispositions.

Credit repairs with `Co-Authored-By: Claude <noreply@anthropic.com>`, `Co-Authored-By: Codex <noreply@openai.com>` or `Co-Authored-By: Gemini <noreply@google.com>` matching reviewer. Record every result and disposition on PR, including evidenced rejections. Rewatch new heads and scope later read-only reviews to repairs.

### Ready gate and refresh points

Refresh one record after push/review, before and after Ready, immediately before merge and on invalidation. Mark Ready only after checking all three.

- Intended remote SHA, draft state, passing required checks and clean mergeability.
- Mandatory initial opposite-agent review, later coverage or documented dispositions and every finding triaged.
- Unresolved threads and latest reviews with SHAs. No unresolved blocker or applicable CHANGES_REQUESTED.

Reassess moved heads and return to draft on failure.

### Checks and merge

For a requested merge, follow checks to completion, verify the current reviewed head is ready and use `--merge --match-head-commit <sha>`. Refresh moved heads and resolve unmet gates. Fetch origin/main, prove the landed commit reachable and report it before cleanup.
