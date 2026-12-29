# Claude Runner Runtime Reference

## Contents

- [Select a mode](#select-a-mode)
- [Runtime rules](#runtime-rules)
- [Permissions](#permissions)
- [Inputs and controls](#inputs-and-controls)
- [Invocation examples](#invocation-examples)
- [Prompting](#prompting)
- [Sessions, recovery, and logs](#sessions-recovery-and-logs)
- [Regression tests](#regression-tests)

## Select a mode

- PR review/cross-review: `-ReviewPr <number>` from the correct repository root.
- Delegated investigation or implementation: `-PromptFile <path>` with one concise task.
- Resume/follow-up: prefer `-Resume <session-id>`, then `-FromPr <number>` for a PR-linked review, then `-ContinueLatest` only when the working directory identifies the intended session. When combined with `-ReviewPr`, `-FromPr` must name that same PR.
- Fresh session: use only when no usable prior session exists or the user explicitly asks.

## Runtime rules

- Run the wrapper in the foreground. If it must outlive the current turn, run the wrapper through `managed-jobs`; do not use raw `Start-Process`, `Start-Job`, `--bg`, `--background`, hidden windows, scheduled tasks, or detached execution.
- Keep session persistence. Do not pass `--no-session-persistence` or use `--fork-session` to continue prior work.
- Use `--output-format stream-json --verbose --include-partial-messages` with `-p`; the wrapper supplies these controls.
- Avoid short timeouts for paid runs. Use the `managed-jobs` progress contract: process liveness, native tool events and completed result artifacts are separate evidence. Keep required child work awaited and inspect the native interruption timeline before deciding which layer caused a failure.
- Never pass `-MaxBudgetUsd` or `-MaxTurns`. Codex must not estimate or impose budget or turn caps on Claude runs.
- Use `-PromptFile` for large, multiline, XML, or shell-hostile prompts (PowerShell 7.4+). The wrapper sends decoded file text as UTF-8 stdin with no added newline; mixed line endings and any existing trailing newline are preserved. The file must contain task text. Keep temporary prompt files outside the repository.
- Do not use `-Bare` for cross-reviews or runs that need `CLAUDE.md`, skills, plugins, hooks, or project settings.
- Pass model, effort, resume source, prompt file, and PR number as typed runtime controls, not task prose or `-ClaudeArgs`.
- Preserve task text except routing controls. Text beginning with `/` remains Claude task text.
- File prompts use Claude's `--input-format text`; do not override that through `-ClaudeArgs`. `-Prompt` and `-ReviewPr` retain positional prompt arguments, including `/review`, so existing slash-command invocation stays unchanged. For a built-in PR review use `-ReviewPr`, not a prompt file.
- If Claude fails, report the failure and resume command or diagnostic-log path; do not silently replace the delegated run with Codex work.

## Permissions

- Normal Claude permissions are the default.
- `-BypassPermissions` requires explicit authorization and is conspicuous in the invocation and output. It cannot be combined with `-ReviewPr`.
- `-ReviewPr` uses `dontAsk` with a fixed read-only allowlist for file inspection, `gh pr view/diff`, and non-mutating Git inspection. It cannot post reviews, use unrestricted `gh api`, update refs, edit sources, or accept caller-supplied tools.
- For other non-interactive work, use typed `-AllowedTools` rules with the narrowest normal `-PermissionMode`. `acceptEdits` does not authorize arbitrary build, Git, or GitHub commands.
- Add a mutation rule only when that exact mutation is authorized. Otherwise, let Codex record Claude's returned verdict.

## Inputs and controls

Resolve the requested repository rather than hard-coding paths, PR numbers, or session IDs:

```powershell
$runner = Join-Path $claudeRunnerSkillDirectory 'scripts/Invoke-ClaudeRunner.ps1'
$repo = git rev-parse --show-toplevel 2>$null
if ([string]::IsNullOrWhiteSpace($repo)) { $repo = (Get-Location).Path }
$pr = <pr-number>
```

Resolve `$claudeRunnerSkillDirectory` to the loaded skill's directory. Before a paid run, confirm Claude Code CLI is installed and authenticated, then identify the repository, task or PR, model, effort, session/resume source, Claude configuration directory, diagnostic log, and permission profile.

- Moving model alias: `-ModelAlias fable|haiku|opus|sonnet`.
- Exact model: `-ExactModel claude-...`. Do not combine it with `-ModelAlias`.
- Effort: `-Effort low|medium|high|xhigh|max`.
- Claude Desktop visibility: `-Entrypoint <calling-skill>` with `-Name <title>` records the caller as the session's origin. Desktop hides the `claude -p` default, `sdk-cli`, and must use the same Claude config directory. Use it for sessions the user will want to open, and leave it out for routine jobs. This relies on undocumented Desktop behavior.

## Invocation examples

PR review:

```powershell
& $runner -WorkingDirectory $repo -ReviewPr $pr -ModelAlias opus -Effort medium
```

Resume by native session id:

```powershell
& $runner -WorkingDirectory $repo -ReviewPr $pr -ModelAlias opus -Effort medium -Resume "<printed-session-id>"
```

Resume a PR-linked session when the id is unavailable:

```powershell
& $runner -WorkingDirectory $repo -ReviewPr $pr -ModelAlias opus -Effort medium -FromPr $pr
```

Use an exact model:

```powershell
& $runner -WorkingDirectory $repo -ReviewPr $pr -ExactModel claude-opus-4-6 -Effort medium
```

Custom task:

```powershell
& $runner -WorkingDirectory $repo -PromptFile "$env:TEMP/claude-task.md" -ModelAlias opus -Effort high
```

Exceptional explicit bypass for a non-review task:

```powershell
& $runner -WorkingDirectory $repo -Prompt "Run the authorized task" -ModelAlias opus -Effort medium -BypassPermissions
```

## Prompting

Use one clear task per run, define done, and include only relevant constraints. Plain text is enough for `/review <pr>` or a simple task. For complex custom prompts, use the optional blocks in [claude-prompt-blocks.md](claude-prompt-blocks.md).

For a resumed follow-up, send only the delta instruction unless the task changed materially.

## Sessions, recovery, and logs

Claude Code owns the canonical transcript under `$CLAUDE_CONFIG_DIR/projects`, or `~/.claude/projects` when the variable is unset. The wrapper keeps persistence enabled and prints the native session id and directory. Resume with this wrapper or `claude --resume <session-id>`.

Claude Code CLI and Claude Desktop keep separate histories. Use Claude Code's `/desktop` command when an interactive CLI session must move into Desktop. Codex imports and continuity must use supported native artifacts, not the wrapper's raw diagnostic stream.

After an interruption:

1. Check whether `claude` is still running.
2. If it is running, inspect native progress and the attached/managed output; preserve the active run rather than killing it or starting a duplicate.
3. If it exited without the result, use `-Resume`, `-FromPr`, or `-ContinueLatest`.
4. Start fresh only when no session exists or the user explicitly asks.

The separate diagnostic JSONL defaults to `$CLAUDE_CONFIG_DIR/logs/claude-runner`, or `~/.claude/logs/claude-runner`. Its reported summary omits prompts, allowlist contents, and passthrough values. Raw events can still be sensitive; never commit the log.

`-DryRun` reports the invocation without creating configuration or log paths. `-SelfTest` exercises rendering without a working directory and creates nothing. Tests may use `-ClaudeConfigDirectory`; intentional log overrides use `-LogDir` or `-LogPath`, resolved relative to the working directory when needed.

## Regression tests

The deterministic mock harness performs no paid work:

```powershell
pwsh ./skills/claude-runner/tests/Invoke-ClaudeRunner.Tests.ps1
```

It covers default and bypass permissions, the read-only review profile, rejection of bare or cross-PR recovery reviews, diagnostic placement, mutation-free dry-run/self-test, typed model and effort controls, streaming, budgets, interrupted resume, and PR-linked recovery. On Windows, a native-process mock separately captures stdin and arguments for synthetic Unicode prompts larger than 40 KiB, checking exact text, mixed line endings, trailing newlines, literal paths, summary redaction, stderr, and exit status. This proves wrapper transport, not how a model interprets the task.
