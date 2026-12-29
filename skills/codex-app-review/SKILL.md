---
name: codex-app-review
description: Run read-only Codex code reviews via `codex app-server` with persisted threads (`ephemeral: false`) that appear in the Codex Desktop app for interactive human inspection or follow-up. Use when Claude Code, GitHub Copilot, or Antigravity should ask Codex to review a branch range, commit, working tree, or custom prompt while keeping the live session visible in Codex Desktop, or resume an existing Codex review thread. Do not use for multi-round triage-and-fix review loops (use `cross-agent-review`, which calls this skill's script), same-engine Codex sessions, editing files with Codex, or non-Codex reviewers.
---

# Codex App Review

Run read-only Codex code reviews through `codex app-server` with `ephemeral: false` and an explicit title (`thread/name/set`). Because `codex app-server` persists `source = "vscode"` into the shared `~/.codex/state_5.sqlite`, each review session appears in Codex Desktop under the target repository's workspace so the user can inspect tool traces or continue chatting directly in the app.

## Requirements

- Node.js 20 or newer (`node`)
- Authenticated `codex` CLI sharing the same `CODEX_HOME` (default `~/.codex`) and account as Codex Desktop
- The target repository added as a workspace in Codex Desktop for sidebar grouping

## Run a review

Resolve `$skill` to this `SKILL.md` file's directory.

### Node.js (Claude Code / Bash / cross-platform)

```bash
skill="<path-to-this-skill-directory>"
repo=$(git rev-parse --show-toplevel)
node "$skill/scripts/codex-app-review.mjs" \
  --cwd "$repo" \
  --base origin/main \
  --client-name "Claude Code" \
  --focus "<describe the change intent and review focus>" \
  --json
```

### PowerShell (Antigravity / GitHub Copilot / Windows)

```powershell
$skill = '<path-to-this-skill-directory>'
$repo = git rev-parse --show-toplevel
if ([string]::IsNullOrWhiteSpace($repo)) { throw 'Run from inside a Git repository.' }
& "$skill/scripts/Invoke-CodexAppReview.ps1" `
    -Cwd $repo `
    -Base origin/main `
    -ClientName 'Antigravity' `
    -Focus '<describe the change intent and review focus>' `
    -Json
```

### Follow-up round in the same Codex Desktop thread

Pass `--resume <thread-id>` (or `-Resume '<thread-id>'`) with the `threadId` from round 1 so follow-up checks stay in the same Codex Desktop conversation:

```bash
node "$skill/scripts/codex-app-review.mjs" \
  --cwd "$repo" \
  --resume "<thread-id-from-round-1>" \
  --base "<previous-reviewed-head>" \
  --client-name "Claude Code" \
  --focus "<findings to recheck>" \
  --json
```

## Key options

- Scope (pick at most one; omit to auto-detect uncommitted changes if dirty, branch commits against the default branch if clean, or `HEAD` otherwise):
  - `--base <ref>` (optional `--head <ref>`, default `HEAD`): committed range review.
  - `--commit <sha>`: single-commit review.
  - `--uncommitted`: working-tree (staged, unstaged, and untracked) review.
  - `--prompt <text>` or `--prompt-file <path>`: full custom read-only review prompt (works outside Git too).
- `--mode adversarial` (default): runs `turn/start` with a read-only adversarial review prompt ending with `ANOTHER ROUND: yes|no`; supports `--focus`, `--focus-file`, and `--effort <none|minimal|low|medium|high|xhigh>`.
- `--mode native`: runs Codex's built-in `review/start` (`delivery: "inline"`) on the persisted thread.
- `--title <text>`: thread title shown in Codex Desktop (defaults to `CR: <repo> (<scope>)`).
- `--client-name <name>`: `clientInfo.name` recorded as `originator` (for example, `"Claude Code"`, `"GitHub Copilot"`, or `"Antigravity"`).
- `--model <model>`: optional Codex model override.
- `--output-file <path>`: also writes the final message of a completed run to a file.
- `--configured-sandbox`: runs a custom prompt under the sandbox from the user's Codex config, for callers such as `convene-model-panel` whose members need the user's usual access. Reviews reject it.

## Guardrails and handoff

- Every script-driven run enforces `sandbox: "read-only"` (except a custom prompt with `--configured-sandbox`) and `approvalPolicy: "never"`, and fails if `HEAD` moves during a committed-range review. An adversarial review also fails unless Codex states a `REVIEW OUTCOME` of findings or no findings.
- A review takes minutes and may outlive a short tool call. Stream progress to a log or run under `managed-jobs` (or native async execution) without a buffering filter; confirm startup from `[codex-app-review] Thread ready: <threadId>` on stderr.
- Progress writes to **stderr**; the final review writes to **stdout** (Markdown by default, or one JSON object with `--json` containing `threadId`, `turnId`, `title`, `cwd`, `mode`, `scope`, `base`, `head`, `status`, `commandsRunCount`, `error`, `reviewOutcome`, and `reviewText`).
- Always report the returned `threadId`, `title`, status, and findings so the user can open and inspect the thread in Codex Desktop.
