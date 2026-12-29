## GitHub Copilot runtime

- For a member on a model this harness runs directly, launch a subagent via `task` (or `create_session` when the user asks for sessions) pinned to that model and save its final reply to `round-<n>/reply-<member>.md`. For follow-up review rounds or a user-requested continuation of a proposal round, resume the member's session when started via `create_session`; otherwise start a fresh `task` pinned to the same model with the round brief (which includes what changed since the previous round).
- GitHub Copilot has no installed `managed-jobs` hooks. Run external CLI members under `managed-jobs` with `-Lifetime Persistent`, and stop every started job explicitly before finishing.

With Codex: load `codex-app-review` to resolve `$codexReview` (`scripts/codex-app-review.mjs`). It saves the member's thread where Codex Desktop lists it, which `codex exec` does not:

```powershell
$node = (Get-Command node.exe).Source
& $jobs start -Name "panel-$member-r$n" -Executable $node -WorkingDirectory $workdir -Lifetime Persistent `
    -Arguments @($codexReview, '--cwd', $workdir, '--no-git-root', '--configured-sandbox', '--model', '<model-id>',
        '--client-name', 'convene-model-panel', '--title', "panel-<topic>-$member",
        '--prompt', $prompt, '--output-file', "$round/reply-$member.md", '--json')
```

Keep the thread ID from the `Thread ready:` line of the job log. On resumed rounds run the same command with `'--resume', '<thread-id>'` added. A failed run exits nonzero and writes no reply. When it reports that the thread has an active writer, the thread is open elsewhere, such as in Codex Desktop. Start a fresh thread and give it the member's earlier replies.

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
