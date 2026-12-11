# Claude Code

## Session and branch lifecycle

Default new task branches to `claude/<slug>`. Branch before committing from detached HEAD in Claude worktrees.

## Subagents and delegation

`codex-companion.mjs task` requests write access with `--write`. Use `--prompt-file` for multiline prompts.

## Long-running work and CI

Keep commands expected within two minutes foreground. Otherwise use `managed-jobs run`, or `start` for parallel work.
Watch for first failure and final pass, e.g. `gh pr checks <n> --repo <owner/repo> --watch --fail-fast` without `--required` (repo policy may require more). Use session lifetime and 300s waits, up to 540s for hour-scale builds. On wait expiry inspect live logs and continue `wait -Id <id> -Summary`. Judge exit and log. If no checks, inspect CI rules and watch when expected checks register.
For multi-hour remote queues use `CronCreate`, not `Monitor`. Disclose that session cron ends on exit.

## User interaction and UI tools

Stay in this session unless asked otherwise. Never request clicks for tracked work. Use `AskUserQuestion` only for blocking decisions. In Desktop call the next-step tool before the closing message, with buttons only for a decision in the footer. Then send the full message. After a Stop reprompt send only the correction. If any footer line or required archive sentence was missing or wrong, restore the applicable archive sentence and all three adjacent lines. Otherwise omit the unchanged footer. Link repositories without restating name or path.

## Tool and browser quirks

- Write files and patch scripts by path. Never use Bash heredocs or `python -c` for file bodies or patches. Never set `run_in_background` or start commands with sleep.
- Verify pages with text. Take pixel evidence in a separate screenshot call. After a second fresh-tab Chrome "tab not in group" error switch to the built-in browser.
