---
name: claude-runner
description: Run or resume Claude Code CLI from Codex, GitHub Copilot, or Antigravity with explicit sessions, permissions, logs, and recovery. Use for `claude -p`, PR reviews, explicit Claude delegation or rescue, and interrupted Claude sessions. Do not use for ordinary Codex, Copilot, Antigravity, or subagent delegation, generic process recovery, or non-Claude tasks.
---

# Claude Runner

Use `scripts/Invoke-ClaudeRunner.ps1`; it preserves Claude Code's native session and writes separate diagnostics outside target repositories.

## Happy path

```powershell
$runner = Join-Path $claudeRunnerSkillDirectory 'scripts/Invoke-ClaudeRunner.ps1'
if (-not (Get-Command claude -ErrorAction SilentlyContinue)) {
    throw 'Install and authenticate Claude Code CLI before a live run.'
}
$repo = git rev-parse --show-toplevel 2>$null
if ([string]::IsNullOrWhiteSpace($repo)) { throw 'Run from the target repository.' }
$pr = [int]'<requested-pr-number>'
& $runner -WorkingDirectory $repo -ReviewPr $pr -ModelAlias opus -Effort medium
```

- Resolve `$claudeRunnerSkillDirectory` to this `SKILL.md` file's directory.
- For large or multiline tasks, use `-PromptFile <path>` with PowerShell 7.4 or newer; file text travels through UTF-8 stdin instead of the native command line. `-ReviewPr` keeps its `/review` argument transport.
- To continue, append `-Resume "<session-id>"`; if that id is unavailable for the same PR, append `-FromPr $pr`.
- For a handoff, add `-OutputFile <new-reply-path>` in an existing directory. The runner writes the current invocation's final successful text as UTF-8 after a clean exit. Use a fresh path for each turn, including resumes.
- Keep normal permissions; bypass only with explicit authorization. `-ReviewPr` is read-only.
- Never pass `-MaxBudgetUsd` or `-MaxTurns`. The calling agent must not estimate or impose budget or turn caps on Claude runs.
- Keep the wrapper attached; use `managed-jobs` when the process must survive a turn or restart.
- Follow `managed-jobs` for process, native-session and artifact progress. A coordinator response alone is not worker completion. Keep required child work awaited through its terminal result before allowing harness/workspace cleanup.
- On an interruption, inspect the native event timeline and effective child lifetime/permission settings before attributing the cause. Recover through the printed session ID; distinguish a runtime cutoff from a model-quality failure.
- Report the exit status, verdict or findings, printed native session id, diagnostic-log path, and exact resume option when further work is needed.

Read [the runtime reference](references/runtime.md) for other modes, controls, examples, recovery, sessions, logs, and tests. Read [the prompt blocks](references/claude-prompt-blocks.md) only for complex custom prompts.
