## Codex runtime

- For a member on a Codex/OpenAI model this harness runs directly, launch a fresh subagent with `spawn_agent` (`fork_turns="none"`), pin the requested model, and save its final reply to `round-<n>/reply-<member>.md`. Resume the same subagent only for follow-up review rounds or a user-requested continuation of that member's proposal round.
- Run external CLI members under `managed-jobs` with `-Lifetime Session`.

With the Claude CLI: load `claude-runner` to resolve `$claudeRunner` (`scripts/Invoke-ClaudeRunner.ps1`). Keep the exchange folder inside `$workdir` (a Git-ignored folder confirmed with `git check-ignore`, or `$workdir` itself) so headless `claude -p` can read `$round/brief.md`, and pass `-PermissionMode dontAsk` with `-AllowedTools` covering the read/search tools (plus any diagnostic commands) the round needs:

```powershell
$allowedTools = 'Read,Glob,Grep'
& $jobs start -Name "panel-$member-r$n" -Executable pwsh -WorkingDirectory $workdir -Lifetime Session `
    -Arguments @('-NoProfile', '-File', $claudeRunner, '-WorkingDirectory', $workdir,
        '-ModelAlias', '<model-alias>', '-PermissionMode', 'dontAsk', '-AllowedTools', $allowedTools,
        '-Entrypoint', 'convene-model-panel', '-Name', "panel-<topic>-$member", '-Prompt', $prompt)
```

`-Entrypoint` lets Claude Desktop list the member's session under `$workdir` with the `-Name` title. Keep both on resumed rounds. Use `-ExactModel '<model-id>'` instead of `-ModelAlias` when pinning an exact Claude model ID. Record the printed `[claude-runner] session:` ID and pass `'-Resume', '<session-id>'` on resumed rounds. After the job finishes, read the **last** `result` event from the printed `[claude-runner] diagnostic log:` JSONL file (resumed sessions append to the same file), confirm it did not error, and write its `.result` text to `$round/reply-$member.md` before counting the round:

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
