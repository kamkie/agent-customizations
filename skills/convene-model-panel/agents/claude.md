## Claude Code runtime

- For a member on a Claude model this harness runs directly, launch a general-purpose subagent pinned to that model and save its final message to `round-<n>/reply-<member>.md`. Message the same subagent for follow-up review rounds or a user-requested continuation of that member's proposal round, or start fresh on the same model when it can no longer be reached.
- Run external CLI members under `managed-jobs` with `-Lifetime Session`.

With the Codex CLI:

```powershell
$exe = (Get-Command codex.exe -ErrorAction SilentlyContinue).Source
$entry = @()
if (-not $exe) {
    $exe = (Get-Command node.exe).Source
    $entry = @(Join-Path (Split-Path (Get-Command codex.cmd).Source) 'node_modules/@openai/codex/bin/codex.js')
}
& $jobs start -Name "panel-$member-r$n" -Executable $exe -WorkingDirectory $workdir -Lifetime Session `
    -Arguments ($entry + @('exec', '-m', '<model-id>', '-C', $workdir, '-o', "$round/reply-$member.md", $prompt))
```

Never launch through the `codex.cmd` shim: `cmd` rewrites `%name%` tokens in paths and prompts. Add `--skip-git-repo-check` after `exec`, or after `resume` below, when `$workdir` is not inside a Git repository. Keep the `session id:` line from the job log for resumed rounds, and start with the first call when a member has no thread yet. On resumed rounds, `exec resume` takes no `-C` option:

```powershell
& $jobs start -Name "panel-$member-r$n" -Executable $exe -WorkingDirectory $workdir -Lifetime Session `
    -Arguments ($entry + @('exec', 'resume', '-m', '<model-id>',
        '-o', "$round/reply-$member.md", '<session-id>', $prompt))
```
