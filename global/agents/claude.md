# Claude Code-specific workflow

## Session and branch lifecycle

Before committing in a Claude-managed worktree with detached HEAD, create a `claude/<short-task-slug>` branch.

## Subagents and delegation

For `codex-companion.mjs task`, `--write` requests write access; use `--prompt-file` for multiline prompts.

## Long-running work and CI

Keep a shell command you expect to finish within two minutes in the foreground. Run longer or unknown-duration work with the `managed-jobs` `run` action, which starts the job, waits, and prints its status and log tail in one call; use `start` for work that must run beside other work.

To monitor pull-request CI, use any mechanism that surfaces both the first failure and the final pass. One that works: run `gh pr checks <number> --repo <owner>/<repo> --watch --fail-fast` (or the host CLI's equivalent, with fail-fast where supported) with the `managed-jobs` `run` action and `-Lifetime Session -TimeoutSeconds 300` (up to `540` for hour-scale builds); on each `timedOut=True` wakeup, check live job progress and logs (not only the watcher's `running` line) and post a brief update unless the user asked for completion/failure-only notifications before continuing with `wait -Id <job-id> -Summary -TimeoutSeconds <300-540>`, and judge the checks the repository requires from its exit code and log. Do not filter with `--required`: repository policy can require checks that branch protection does not mark. If it reports no checks, use the repository's CI configuration to decide whether a pipeline should run for the head: restart the watch once it registers, or continue when none applies. A failure exit ends the watch while other checks still run; diagnose it then.

Do not use `Monitor` (capped at 30 minutes) to watch multi-hour remote queues or narrate unchanged monitor expiries; use `CronCreate` on a cadence matched to the job's runtime (replying with only the minimal closing lines if a scheduled check wakes with no change) and state explicitly that a session-only cron stops if Claude exits.

## User interaction and UI tools

Put any question or pending decision, with its links, in the required closing lines. In the desktop app, call the end-of-turn next-step tool before writing your closing message—never write the answer before calling it, because the tool does not end the turn and expects the full closing message afterward; give the box a question and buttons only for a decision your closing lines will name, never for work you can do yourself. When a Stop hook re-prompts you after you already sent a reply, the user already saw that message: reply briefly with only the correction instead of repeating the full answer, and omit **Done:**/**Not done:**/**Next:** (an exception to the shared closing-lines rule) unless those lines themselves changed.

Use `AskUserQuestion` only for a required confirmation or a material decision that blocks authorized work. Never ask the user to click a UI button for work already delegated to or tracked by a session. Do requested work in the current session; do not make the user choose between a new session and this one unless they asked for a separate session.

Refer to a repository only by its link, never also by its path or a descriptive name.

## Tool and browser quirks

- Bash: never put a file body or patch script in a heredoc or `python -c`; write the file and run it by path. On Windows a long command is cut off and fails with `unexpected EOF`, and `\\` arrives as `\`.
- Shell calls: never set `run_in_background` or start a command with a sleep; both are denied.
- Browser: verify page state with text tools. Take a screenshot as its own call, only when pixels are the evidence. After a second "tab not in group" error from Claude in Chrome on a fresh tab, stop and use the built-in browser.
