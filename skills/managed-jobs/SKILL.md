---
name: managed-jobs
description: Contain, run, wait for completion, verify readiness, inspect, recover, and stop long-running local Windows processes with explicit lifetimes, optional visible output, and durable logs. Use for dev servers, watchers (including processes observing remote work), paid CLI agents, and lengthy builds or tests that may outlive a tool call. Do not use for ordinary short commands, non-Windows hosts, local polling loops that drive remote batches or queues, or shared-terminal interaction.
---

# Managed Jobs

Resolve `$managedJobsSkillDirectory` to this file's directory, then use:

```powershell
$jobs = Join-Path $managedJobsSkillDirectory 'scripts/Invoke-ManagedJob.ps1'
$repo = git rev-parse --show-toplevel 2>$null
if ([string]::IsNullOrWhiteSpace($repo)) { $repo = (Get-Location).Path }
```

## Delegate a CLI task

For panel replies and Claude writing tasks use `$delegate = Join-Path $managedJobsSkillDirectory 'scripts/Start-AgentJob.ps1'`.
Pass `-Role CodexPanel`, `ClaudePanel` or `ClaudeAuthor`, the provider's
`-Model`, a visible `-Name`, `-WorkingDirectory`, UTF-8 `-PromptFile`, new
`-OutputFile`, caller `-Entrypoint` and `-Lifetime` (Session with hooks,
Persistent with explicit cleanup otherwise). Resolve paths from the caller.
Use `-Plan` to inspect arguments or `-Resume` with the provider session ID
and a fresh output path for the next turn. Monitor the returned job as below.

## Run and inspect

For finite work the next step waits on, such as a build, a test run, or a script, use `run`. It starts the job, waits, and prints one status line and the end of the log:

```powershell
& $jobs run -Name build -Executable dotnet -Arguments @('build') -WorkingDirectory $repo `
    -TimeoutSeconds 540 -Tail 20
```

```text
job <job-id> status=completed exit=0 seconds=42 timedOut=False
log <log-path> (last 20 lines)
```

- Check `status` and `exit` on that line before treating the work as successful; a non-zero exit reads `status=failed`. `-Tail <n>` sets how many log lines follow, 20 by default and none with `0`. `-LogPattern <regex>` keeps only the matching lines before that tail is taken.
- `-TimeoutSeconds` bounds the wait and defaults to 100; keep it below the tool-call timeout. When it expires the line reads `status=running timedOut=True` and the job keeps running. Continue with `wait -Id <job-id> -Summary -TimeoutSeconds <seconds>`, which prints the same summary and takes the same `-Tail` and `-LogPattern`, or stop the job if it is no longer needed.

For work that runs beside other work, such as a server, a watcher, or several jobs at once, use `start`. It returns the job record at once:

```powershell
$job = (& $jobs start -Name api -Executable dotnet -Arguments @('run') `
    -WorkingDirectory $repo | Out-String) | ConvertFrom-Json
& $jobs status -Id $job.id
& $jobs logs -Id $job.id -Tail 100
```

- Keep short commands attached to the active tool call.
- Default long work to hidden supervised execution. On targets with installed lifecycle hooks, the startup hook reconciles global state asynchronously; do not run `reconcile` around normal starts.
- Use `managed-jobs` for local workstation processes—including processes that observe remote work (such as CI watchers or remote status/log streams)—not to host a local polling loop driving a multi-step remote batch or queue the server can schedule natively.
- `Auto` uses the current agent turn when turn/session ownership is available, and resolves to `persistent` on targets without installed lifecycle hooks. Use `-Lifetime Session` only when work must continue across turns with active session ownership (such as builds, tests, or watchers observing remote work); it ends when the agent session exits. Use `-Lifetime Persistent` for processes that must survive hours or a session/app restart (such as long-lived watchers observing remote work, or local execution confirmed unable to run server-side) or on targets without lifecycle hooks (stopping started jobs explicitly before finishing, and running `reconcile` after an interrupted session).
- Use the returned job instead of a global `list`; target `status` when needed. `list` prints a JSON array; narrow it with `-Status` and `-Name`, and add `-Table` only for a person to read.
- Use `wait -Id <job-id>` when the next step needs a started job to end. It blocks until the job is completed, failed, stopped, or orphaned and returns the final record as JSON, including `exitCode` when the host recorded one; with `-Summary` it prints the status line and log tail of `run` instead. Check that status and exit code before treating the work as successful; an orphan may have no exit code.
- To act on whichever of several jobs ends first, pass their ids together:

  ```powershell
  & $jobs wait -Id $build.id, $review.id -Summary -TimeoutSeconds 540
  ```

  It returns one record per job, in the order given, once the first of them has ended; with `-Summary`, every status line comes first and the log tails follow. A job that has not ended reads `status=running`; wait again on it.
- Keep that tool call pending until it returns. If its transport yields a session ID, wait on that session and, where supported, combine transport waits inside one tool invocation so the model stays idle. Do not make repeated agent-side `status` calls. A background job does not wake an idle agent by itself.
- `-TimeoutSeconds` bounds a wait. When the bound expires, `wait` returns the current record with `timedOut` set to `true` and leaves the job running. Wait again, or stop the job if it is no longer needed. An unknown id is still an error.
- `logs -Id <job-id> -LogPattern <regex> -Tail <n>` prints the last matching lines of a log.
- `wait` follows the job record, so it also finishes when a completed `-KeepTerminalOpen` job leaves its visible terminal open.
- Treat arguments, environment values, records, and logs as non-secret.
- Add `-Visible` only when the user asks to watch output. `-KeepTerminalOpen` leaves a completed terminal for the user to close manually.
- Never replace this controller with a detached/background launch. To run or resume Claude Code CLI sessions or reviews from another agent, use the `claude-runner` skill where it is installed.

Stop running work that is no longer needed. A job that already ended needs no stop call; one made anyway returns its record unchanged:

```powershell
& $jobs stop -Id <job-id>
```

Hand off the id, status, lifetime, log path, working directory, and exact status/logs/stop commands for any session or persistent job left running.

## Agent progress and completion

For a CLI agent or an agent-driven test, track three separate facts: the managed process state, the native session's latest completed tool/output event, and the required result artifacts. A live PID, startup log or heartbeat proves liveness, not useful progress. Inspect the returned job and its native session/log paths; use a filtered registry lookup such as `& $jobs list -Name api -Status running,starting` only to recover a lost job ID, not as routine polling. Preserve the PID/start identity when diagnosing a vanished supervisor.

A coordinator's final message does not establish that its child workers finished. Keep the owner waiting through the runtime's supported completion mechanism; check child terminal state and required artifacts before workspace teardown. Inspect interruption timestamps and effective child settings before assigning the failure to the model, wrapper or harness. Reuse a recoverable session rather than launching a duplicate paid attempt without the applicable retry authority.

If a final usage/export record is absent, inspect native usage events before calling it lost. For comparisons, report cost per completed attempt separately from failures/retries, orchestration and grading. Missing cost stays unknown. Retain failure evidence; cleanup may remove only this job's owned scratch paths, not another task's logs or review inputs.

## HTTP readiness

When downstream work needs a local service immediately, add a credential-free loopback HTTP(S) readiness gate to `start`:

```powershell
$job = (& $jobs start -Name api -Executable dotnet -Arguments @('run') `
    -WorkingDirectory $repo -ReadinessUri 'http://127.0.0.1:5000/health' `
    -ReadinessTimeoutSeconds 60 | Out-String) | ConvertFrom-Json
```

The gate returns after a 2xx/3xx response and stops only the newly created job on timeout. Use `wait-ready -Id <job-id> -ReadinessUri <loopback-url>` to probe an existing job without stopping it on failure.

## Advanced operations

On targets with installed lifecycle hooks, the session hook owns global reconciliation and retention. It reconciles active records and stale references, then at most once a day starts a hidden background prune of terminal records, and their managed logs, that finished more than 14 days ago; `.retention-prune.log` in the state root holds the last run's result. Run synchronous `reconcile` only to retry a reported hook failure or after an interrupted session on a target without lifecycle hooks. For requested cleanup, preview with `prune -OlderThanDays <days> -WhatIf`. Verify the affected records match the request, then run the same command without `-WhatIf` and check the result.

Set `MANAGED_JOBS_ROOT` before starting any agent when multiple agent targets must share a non-default registry. One-off `-StateRoot` overrides are only for persistent jobs; turn and session jobs must remain visible to their cleanup hooks.

The HTTP readiness workflow adapts Open Mercato's `om-prepare-test-env` under the MIT License; see [open-mercato-license.md](references/open-mercato-license.md).
