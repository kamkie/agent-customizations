## GitHub Copilot runtime

- For a member on a model this harness runs directly, launch a subagent via `task` (or `create_session` when the user asks for sessions) pinned to that model and save its final reply to `round-<n>/reply-<member>.md`. For follow-up review rounds or a user-requested continuation of a proposal round, resume the member's session when started via `create_session`; otherwise start a fresh `task` pinned to the same model with the round brief (which includes what changed since the previous round).
- GitHub Copilot has no installed `managed-jobs` hooks. Run external CLI members under `managed-jobs` with `-Lifetime Persistent`, and stop every started job explicitly before finishing.

With the Codex CLI:

```powershell
$exe = (Get-Command codex.exe -ErrorAction SilentlyContinue).Source
$entry = @()
if (-not $exe) {
    $exe = (Get-Command node.exe).Source
    $entry = @(Join-Path (Split-Path (Get-Command codex.cmd).Source) 'node_modules/@openai/codex/bin/codex.js')
}
& $jobs start -Name "panel-$member-r$n" -Executable $exe -WorkingDirectory $workdir -Lifetime Persistent `
    -Arguments ($entry + @('exec', '-m', '<model-id>', '-C', $workdir, '-o', "$round/reply-$member.md", $prompt))
```

Never launch through the `codex.cmd` shim. Add `--skip-git-repo-check` after `exec` (or `resume`) outside a Git repository. Keep the job log's `session id:` line for resumed rounds, using `exec resume` without `-C`:

```powershell
& $jobs start -Name "panel-$member-r$n" -Executable $exe -WorkingDirectory $workdir -Lifetime Persistent `
    -Arguments ($entry + @('exec', 'resume', '-m', '<model-id>',
        '-o', "$round/reply-$member.md", '<session-id>', $prompt))
```

With the Claude CLI: load `claude-runner` to resolve `$claudeRunner` (`scripts/Invoke-ClaudeRunner.ps1`). Keep the exchange folder inside `$workdir` (confirmed with `git check-ignore`, or `$workdir` itself) so headless `claude -p` can read `$round/brief.md`, and pass `-PermissionMode dontAsk` with `-AllowedTools` covering the read/search tools (plus any diagnostic commands) the round needs:

```powershell
$allowedTools = 'Read,Glob,Grep'
& $jobs start -Name "panel-$member-r$n" -Executable pwsh -WorkingDirectory $workdir -Lifetime Persistent `
    -Arguments @('-NoProfile', '-File', $claudeRunner, '-WorkingDirectory', $workdir,
        '-ModelAlias', '<model-alias>', '-PermissionMode', 'dontAsk', '-AllowedTools', $allowedTools,
        '-Entrypoint', 'convene-model-panel', '-Name', "panel-<topic>-$member", '-Prompt', $prompt)
```

`-Entrypoint` lets Claude Desktop list the member's session under `$workdir` with the `-Name` title. Keep both on resumed rounds. Use `-ExactModel '<model-id>'` instead of `-ModelAlias` for an exact model ID, and pass `'-Resume', '<session-id>'` from `[claude-runner] session:` on resumed rounds. After completion, extract the **last** `result` event from the printed `[claude-runner] diagnostic log:` JSONL file (resumed sessions append to the same file), confirm it did not error, and write its `.result` text to `$round/reply-$member.md` before counting the round:

```powershell
$diagnosticLog = '<printed-[claude-runner]-diagnostic-log-path>'
$last = Get-Content -LiteralPath $diagnosticLog |
    ForEach-Object { $_ | ConvertFrom-Json -ErrorAction SilentlyContinue } |
    Where-Object { $_ -and $_.PSObject.Properties['type'] -and $_.type -eq 'result' } | Select-Object -Last 1
$isError = $last -and $last.PSObject.Properties['is_error'] -and [bool]$last.is_error
$resultText = if ($last -and $last.PSObject.Properties['result']) { [string]$last.result } else { '' }
if (-not $last -or $isError -or [string]::IsNullOrWhiteSpace($resultText)) {
    throw "Claude member '$member' produced no usable result."
}
[IO.File]::WriteAllText("$round/reply-$member.md", $resultText, [Text.UTF8Encoding]::new($false))
```
