## Claude Code runtime

- For a member on a Claude model this harness runs directly, launch a general-purpose subagent pinned to that model and save its final message to `round-<n>/reply-<member>.md`. Message the same subagent for follow-up review rounds or a user-requested continuation of that member's proposal round, or start fresh on the same model when it can no longer be reached.
- Run external CLI members under `managed-jobs` with `-Lifetime Session`.

With Codex: load `codex-app-review` to resolve `$codexReview` (`scripts/codex-app-review.mjs`). It saves the member's thread where Codex Desktop lists it, which `codex exec` does not:

```powershell
$node = (Get-Command node.exe).Source
& $jobs start -Name "panel-$member-r$n" -Executable $node -WorkingDirectory $workdir -Lifetime Session `
    -Arguments @($codexReview, '--cwd', $workdir, '--no-git-root', '--configured-sandbox', '--model', '<model-id>',
        '--client-name', 'convene-model-panel', '--title', "panel-<topic>-$member",
        '--prompt', $prompt, '--output-file', "$round/reply-$member.md", '--json')
```

Keep the thread ID from the `Thread ready:` line of the job log. On resumed rounds run the same command with `'--resume', '<thread-id>'` added. A failed run exits nonzero and writes no reply. When it reports that the thread has an active writer, the thread is open elsewhere, such as in Codex Desktop. Start a fresh thread and give it the member's earlier replies.
