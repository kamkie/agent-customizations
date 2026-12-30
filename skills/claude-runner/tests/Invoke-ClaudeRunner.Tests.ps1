[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$runner = Join-Path $PSScriptRoot "..\scripts\Invoke-ClaudeRunner.ps1"
$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("claude-runner-tests-" + [guid]::NewGuid())
$fakeBin = Join-Path $testRoot "bin"
$target = Join-Path $testRoot "target"
$claudeConfig = Join-Path $testRoot "claude-config"
$argsLog = Join-Path $testRoot "claude-args.jsonl"
$configLog = Join-Path $testRoot "claude-config-paths.txt"
$oldPath = $env:PATH

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Invoke-RunnerProcess {
    param([string[]]$Arguments)

    $output = & pwsh -NoProfile -ExecutionPolicy Bypass -File $runner @Arguments 2>&1
    return [pscustomobject]@{
        ExitCode = $LASTEXITCODE
        Output = ($output -join "`n")
    }
}

try {
    New-Item -ItemType Directory -Force -Path $fakeBin, $target | Out-Null
    @'
$args | ConvertTo-Json -Compress | Add-Content -LiteralPath $env:FAKE_CLAUDE_ARGS_LOG
$env:CLAUDE_CONFIG_DIR | Add-Content -LiteralPath $env:FAKE_CLAUDE_CONFIG_LOG
"entrypoint=$env:CLAUDE_CODE_ENTRYPOINT"
Write-Output $env:FAKE_CLAUDE_EVENT
exit [int]$env:FAKE_CLAUDE_EXIT
'@ | Set-Content -LiteralPath (Join-Path $fakeBin "claude.ps1") -Encoding utf8NoBOM

    $env:PATH = "$fakeBin$([System.IO.Path]::PathSeparator)$oldPath"
    $env:FAKE_CLAUDE_ARGS_LOG = $argsLog
    $env:FAKE_CLAUDE_CONFIG_LOG = $configLog
    $env:FAKE_CLAUDE_EVENT = '{"type":"result","session_id":"11111111-1111-4111-8111-111111111111","result":"mock complete","total_cost_usd":0}'
    $env:FAKE_CLAUDE_EXIT = "0"

    $selfTarget = Join-Path $testRoot "self-target-must-not-exist"
    $selfConfig = Join-Path $testRoot "self-config-must-not-exist"
    $self = Invoke-RunnerProcess @("-SelfTest", "-WorkingDirectory", $selfTarget, "-ClaudeConfigDirectory", $selfConfig)
    Assert-True ($self.ExitCode -eq 0) "SelfTest failed: $($self.Output)"
    Assert-True (-not (Test-Path -LiteralPath $selfTarget)) "SelfTest created its working directory."
    Assert-True (-not (Test-Path -LiteralPath $selfConfig)) "SelfTest created its Claude configuration directory."

    $dryConfig = Join-Path $testRoot "dry-config-must-not-exist"
    $dryLog = Join-Path $dryConfig "nested\dry.jsonl"
    $secretPrompt = "PROMPT-MUST-NOT-APPEAR-7d641d"
    $secretArgument = "--settings=ARGUMENT-MUST-NOT-APPEAR-5af09e"
    $dry = Invoke-RunnerProcess @(
        "-Prompt", $secretPrompt,
        "-WorkingDirectory", $target,
        "-ClaudeConfigDirectory", $dryConfig,
        "-LogPath", $dryLog,
        "-ExactModel", "claude-opus-4-6",
        "-Effort", "medium",
        "-ClaudeArgs", $secretArgument,
        "-DryRun"
    )
    Assert-True ($dry.ExitCode -eq 0) "DryRun failed: $($dry.Output)"
    Assert-True (-not (Test-Path -LiteralPath $dryConfig)) "DryRun created a Claude configuration directory."
    Assert-True (-not ($dry.Output.Contains($secretPrompt))) "DryRun leaked the prompt in its summary."
    Assert-True (-not ($dry.Output.Contains($secretArgument))) "DryRun leaked a passthrough argument in its summary."
    Assert-True ($dry.Output.Contains("permissions: default")) "DryRun did not report normal permissions."
    Assert-True ($dry.Output.Contains("--effort medium")) "DryRun did not bind typed medium effort."
    Assert-True ($dry.Output.Contains("--model claude-opus-4-6")) "DryRun did not select the exact model."

    $typedOverride = Invoke-RunnerProcess @(
        "-Prompt", "safe",
        "-WorkingDirectory", $target,
        "-ClaudeConfigDirectory", (Join-Path $testRoot "typed-override-config-must-not-exist"),
        "-ClaudeArgs", "--permission-mode=bypassPermissions",
        "-DryRun"
    )
    Assert-True ($typedOverride.ExitCode -ne 0) "An equals-form typed control bypassed -ClaudeArgs validation."
    Assert-True ($typedOverride.Output.Contains("typed claude-runner parameter for --permission-mode")) "Equals-form typed control failure was not explicit."
    Assert-True (-not $typedOverride.Output.Contains("bypassPermissions")) "Equals-form typed control leaked its value in the error summary."

    $reviewPermissionOverride = Invoke-RunnerProcess @(
        "-ReviewPr", "17",
        "-PermissionMode", "default",
        "-WorkingDirectory", $target,
        "-ClaudeConfigDirectory", (Join-Path $testRoot "review-permission-config-must-not-exist"),
        "-DryRun"
    )
    Assert-True ($reviewPermissionOverride.ExitCode -ne 0) "PR review silently accepted a weaker explicit permission mode."

    $reviewBypass = Invoke-RunnerProcess @(
        "-ReviewPr", "17",
        "-BypassPermissions",
        "-WorkingDirectory", $target,
        "-ClaudeConfigDirectory", (Join-Path $testRoot "review-bypass-config-must-not-exist"),
        "-DryRun"
    )
    Assert-True ($reviewBypass.ExitCode -ne 0) "PR review silently accepted bypass permissions."

    $reviewAllowedTools = Invoke-RunnerProcess @(
        "-ReviewPr", "17",
        "-AllowedTools", "Bash(git push *)",
        "-WorkingDirectory", $target,
        "-ClaudeConfigDirectory", (Join-Path $testRoot "review-tools-config-must-not-exist"),
        "-DryRun"
    )
    Assert-True ($reviewAllowedTools.ExitCode -ne 0) "PR review silently accepted caller-supplied tools."
    Assert-True ($reviewAllowedTools.Output.Contains("fixed read-only review profile")) "PR review tool rejection was not explicit."

    $reviewBare = Invoke-RunnerProcess @(
        "-ReviewPr", "17",
        "-Bare",
        "-WorkingDirectory", $target,
        "-ClaudeConfigDirectory", (Join-Path $testRoot "review-bare-config-must-not-exist"),
        "-DryRun"
    )
    Assert-True ($reviewBare.ExitCode -ne 0) "PR review silently accepted bare mode."
    Assert-True ($reviewBare.Output.Contains("PR-linked reviews require repository instructions")) "Bare review rejection was not explicit."

    $crossPrRecovery = Invoke-RunnerProcess @(
        "-ReviewPr", "17",
        "-FromPr", "18",
        "-WorkingDirectory", $target,
        "-ClaudeConfigDirectory", (Join-Path $testRoot "cross-pr-config-must-not-exist"),
        "-DryRun"
    )
    Assert-True ($crossPrRecovery.ExitCode -ne 0) "PR review silently resumed another PR's session."
    Assert-True ($crossPrRecovery.Output.Contains("-FromPr must match -ReviewPr")) "Cross-PR recovery rejection was not explicit."

    $hadOriginalClaudeConfig = Test-Path Env:CLAUDE_CONFIG_DIR
    $originalClaudeConfig = $env:CLAUDE_CONFIG_DIR
    try {
        $env:CLAUDE_CONFIG_DIR = ".claude-relative"
        $relativeConfig = Invoke-RunnerProcess @(
            "-Prompt", "safe",
            "-WorkingDirectory", $target,
            "-DryRun"
        )
        $expectedRelativeProjects = Join-Path $target ".claude-relative\projects"
        Assert-True ($relativeConfig.ExitCode -eq 0) "Relative CLAUDE_CONFIG_DIR DryRun failed."
        Assert-True ($relativeConfig.Output.Contains($expectedRelativeProjects)) "Relative CLAUDE_CONFIG_DIR was not resolved against the working directory."
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $target ".claude-relative"))) "Relative CLAUDE_CONFIG_DIR DryRun created state."
    } finally {
        if ($hadOriginalClaudeConfig) {
            $env:CLAUDE_CONFIG_DIR = $originalClaudeConfig
        } else {
            Remove-Item Env:CLAUDE_CONFIG_DIR -ErrorAction SilentlyContinue
        }
    }

    $bypass = Invoke-RunnerProcess @(
        "-Prompt", "safe",
        "-WorkingDirectory", $target,
        "-ClaudeConfigDirectory", (Join-Path $testRoot "bypass-config-must-not-exist"),
        "-BypassPermissions",
        "-DryRun"
    )
    Assert-True ($bypass.ExitCode -eq 0) "Explicit bypass DryRun failed: $($bypass.Output)"
    Assert-True ($bypass.Output.Contains("permissions: bypassPermissions (EXPLICIT BYPASS)")) "Bypass was not conspicuous in output."
    Assert-True (-not $bypass.Output.Contains("--permission-mode")) "Bypass emitted a contradictory normal permission mode."
    Assert-True ($bypass.Output.Contains("--dangerously-skip-permissions")) "Bypass flag was not explicit in the invocation."

    $before = @(Get-ChildItem -Force -Recurse -LiteralPath $target | ForEach-Object FullName)
    $session = "11111111-1111-4111-8111-111111111111"
    $run = Invoke-RunnerProcess @(
        "-Prompt", "mock run",
        "-SessionId", $session,
        "-WorkingDirectory", $target,
        "-ClaudeConfigDirectory", $claudeConfig,
        "-MaxBudgetUsd", "1.25",
        "-MaxTurns", "4"
    )
    Assert-True ($run.ExitCode -eq 0) "Default mock execution failed: $($run.Output)"
    $after = @(Get-ChildItem -Force -Recurse -LiteralPath $target | ForEach-Object FullName)
    Assert-True (($before -join "`n") -eq ($after -join "`n")) "Default execution mutated the target repository."
    Assert-True ($run.Output.Contains("permissions: default")) "Default execution did not use normal permissions."
    Assert-True (-not $run.Output.Contains("dangerously-skip-permissions")) "Default execution enabled bypass permissions."
    $logPath = Join-Path $claudeConfig "logs\claude-runner\claude-$session.jsonl"
    Assert-True (Test-Path -LiteralPath $logPath -PathType Leaf) "Agent-native diagnostic log was not created."
    Assert-True (-not $logPath.StartsWith($target, [StringComparison]::OrdinalIgnoreCase)) "Default log was written inside the target repository."
    Assert-True ($run.Output.Contains((Join-Path $claudeConfig "projects"))) "Claude's native session directory was not reported."
    Assert-True (((Get-Content -LiteralPath $configLog | Select-Object -First 1)) -eq $claudeConfig) "Claude did not receive the reported native configuration directory."

    $firstArgs = (Get-Content -LiteralPath $argsLog | Select-Object -First 1) | ConvertFrom-Json
    Assert-True ($firstArgs.Contains("--permission-mode") -and $firstArgs.Contains("default")) "Claude did not receive default permission mode."
    Assert-True ($firstArgs.Contains("--effort") -and $firstArgs.Contains("medium")) "Claude did not receive typed medium effort."
    Assert-True ($firstArgs.Contains("--max-budget-usd") -and $firstArgs.Contains("1.25")) "Claude did not receive the budget control."
    Assert-True ($firstArgs.Contains("--max-turns") -and $firstArgs.Contains("4")) "Claude did not receive the turn control."
    Assert-True ($run.Output.Contains("mock complete")) "Claude stream output was not rendered."

    $hadOriginalEntrypoint = Test-Path Env:CLAUDE_CODE_ENTRYPOINT
    $originalEntrypoint = $env:CLAUDE_CODE_ENTRYPOINT
    try {
        $env:CLAUDE_CODE_ENTRYPOINT = "inherited-origin"
        $entrypointArgs = @("-Prompt", "origin", "-WorkingDirectory", $target, "-ClaudeConfigDirectory", $claudeConfig)
        $inheritedOrigin = Invoke-RunnerProcess $entrypointArgs
        Assert-True ($inheritedOrigin.Output.Contains("entrypoint=inherited-origin")) "Omitting -Entrypoint changed the inherited session origin."
        $namedOrigin = Invoke-RunnerProcess ($entrypointArgs + @("-Entrypoint", "convene-model-panel"))
        Assert-True ($namedOrigin.Output.Contains("entrypoint=convene-model-panel")) "Claude did not receive the requested session origin."
        & $runner -Prompt "origin" -WorkingDirectory $target -ClaudeConfigDirectory $claudeConfig -Entrypoint "convene-model-panel" *> $null
        Assert-True ($env:CLAUDE_CODE_ENTRYPOINT -eq "inherited-origin") "The runner leaked its session origin into the caller."
    } finally {
        if ($hadOriginalEntrypoint) {
            $env:CLAUDE_CODE_ENTRYPOINT = $originalEntrypoint
        } else {
            Remove-Item Env:CLAUDE_CODE_ENTRYPOINT -ErrorAction SilentlyContinue
        }
    }

    $env:FAKE_CLAUDE_EVENT = '{"type":"system","subtype":"init","session_id":"11111111-1111-4111-8111-111111111111"}'
    $env:FAKE_CLAUDE_EXIT = "130"
    $interrupted = Invoke-RunnerProcess @(
        "-Prompt", "interrupted mock",
        "-SessionId", $session,
        "-WorkingDirectory", $target,
        "-ClaudeConfigDirectory", $claudeConfig,
        "-AppendLog"
    )
    Assert-True ($interrupted.ExitCode -eq 130) "Interrupted mock did not preserve the Claude exit code."

    $env:FAKE_CLAUDE_EVENT = '{"type":"result","session_id":"11111111-1111-4111-8111-111111111111","result":"resumed","total_cost_usd":0}'
    $env:FAKE_CLAUDE_EXIT = "0"
    $resumed = Invoke-RunnerProcess @(
        "-Prompt", "resume delta",
        "-Resume", $session,
        "-WorkingDirectory", $target,
        "-ClaudeConfigDirectory", $claudeConfig,
        "-AppendLog"
    )
    Assert-True ($resumed.ExitCode -eq 0) "Interrupted-session resume failed: $($resumed.Output)"
    $lastArgs = (Get-Content -LiteralPath $argsLog | Select-Object -Last 1) | ConvertFrom-Json
    Assert-True ($lastArgs.Contains("--resume") -and $lastArgs.Contains($session)) "Resume did not reuse the interrupted session id."
    Assert-True (-not $lastArgs.Contains("--session-id")) "Resume incorrectly created a new session."
    Assert-True ((Get-Content -LiteralPath $logPath).Count -ge 3) "Resume did not append to the durable session log."

    $fromPr = Invoke-RunnerProcess @(
        "-ReviewPr", "17",
        "-FromPr", "17",
        "-WorkingDirectory", $target,
        "-ClaudeConfigDirectory", $claudeConfig
    )
    Assert-True ($fromPr.ExitCode -eq 0) "PR-linked recovery failed: $($fromPr.Output)"
    $prArgs = (Get-Content -LiteralPath $argsLog | Select-Object -Last 1) | ConvertFrom-Json
    Assert-True ($prArgs.Contains("--from-pr") -and $prArgs.Contains("17")) "PR-linked recovery did not pass --from-pr 17."
    Assert-True ($prArgs.Contains("--permission-mode") -and $prArgs.Contains("dontAsk")) "PR review did not use the non-interactive least-privilege mode."
    Assert-True ($fromPr.Output.Contains("permissions: review-read-only")) "PR review did not report its permission profile."
    $allowedIndex = [Array]::IndexOf([object[]]$prArgs, "--allowedTools")
    Assert-True ($allowedIndex -ge 0) "PR review did not pass a typed allowlist."
    $reviewAllowlist = [string]$prArgs[$allowedIndex + 1]
    Assert-True ($reviewAllowlist.Contains("Read") -and $reviewAllowlist.Contains("Grep")) "PR review omitted read-only file tools."
    Assert-True ($reviewAllowlist.Contains("gh pr view *") -and $reviewAllowlist.Contains("gh pr diff *")) "PR review omitted read-only GitHub commands."
    Assert-True (-not $reviewAllowlist.Contains("gh pr review")) "PR review silently allowed posting a review."
    Assert-True (-not $reviewAllowlist.Contains("gh api")) "PR review silently allowed unrestricted GitHub API calls."
    Assert-True (-not $reviewAllowlist.Contains("git fetch") -and -not $reviewAllowlist.Contains("git push")) "PR review silently allowed Git ref mutations."
    Assert-True ($prArgs.Contains('/review 17')) "PR review no longer passes its slash command as an argument."

    # Use an OS process boundary: the .cmd shim invokes a separate pwsh process.
    # An in-process claude.ps1 mock cannot expose Windows' native argv limit or
    # prove the bytes written to stdin. No model or network request is made.
    Remove-Item -LiteralPath (Join-Path $fakeBin 'claude.ps1')
    $nativeMock = Join-Path $fakeBin 'capture.ps1'
    @'
$stream = [IO.File]::Create($env:FAKE_CLAUDE_STDIN)
try { [Console]::OpenStandardInput().CopyTo($stream) } finally { $stream.Dispose() }
$args | ConvertTo-Json -Compress | Add-Content -LiteralPath $env:FAKE_CLAUDE_ARGS_LOG
(Get-Location).Path | Set-Content -LiteralPath $env:FAKE_CLAUDE_CWD
[Console]::Error.WriteLine('native stderr marker')
$raw = [Text.Encoding]::UTF8.GetBytes($env:FAKE_CLAUDE_EVENT + [Environment]::NewLine)
[Console]::OpenStandardOutput().Write($raw, 0, $raw.Length)
exit [int]$env:FAKE_CLAUDE_EXIT
'@ | Set-Content -LiteralPath $nativeMock -Encoding utf8NoBOM
    '@echo off', ('"{0}" -NoProfile -File "%~dp0capture.ps1" %*' -f (Get-Command pwsh).Source), 'exit /b %errorlevel%' |
        Set-Content -LiteralPath (Join-Path $fakeBin 'claude.cmd') -Encoding ascii
    $env:FAKE_CLAUDE_STDIN = Join-Path $testRoot 'stdin.bin'
    $env:FAKE_CLAUDE_CWD = Join-Path $testRoot 'native-cwd.txt'
    $nativeTarget = Join-Path $testRoot 'target [literal] with spaces'
    New-Item -ItemType Directory -Path $nativeTarget | Out-Null
    $promptPath = Join-Path $nativeTarget 'prompt [literal] with spaces.txt'
    $literalLine = 'Synthetic Żółć 日本語 🦊 "quotes" ''single'' `backtick` $(not-code) $variable'
    $largePrompt = "/synthetic-task`r`n" + (($literalLine + "`r`n" + $literalLine + "`n") * 400)
    Assert-True ($largePrompt.Length -gt 40KB) 'Native test must exceed 40 KiB even before UTF-8 encoding.'
    $utf8 = [Text.UTF8Encoding]::new($false)
    foreach ($ending in @('', "`n", "`r`n")) {
        $expectedText = $largePrompt + 'final line' + $ending
        [IO.File]::WriteAllText($promptPath, $expectedText, $utf8)
        $nativeRun = Invoke-RunnerProcess @(
            '-PromptFile', (Split-Path -Leaf $promptPath), '-WorkingDirectory', $nativeTarget,
            '-ClaudeConfigDirectory', $claudeConfig, '-Resume', $session,
            '-ExactModel', 'claude-opus-4-6', '-Effort', 'medium'
        )
        Assert-True ($nativeRun.ExitCode -eq 0) "Native prompt transport failed: $($nativeRun.Output)"
        $captured = [IO.File]::ReadAllBytes($env:FAKE_CLAUDE_STDIN)
        Assert-True ([Convert]::ToBase64String($captured) -ceq [Convert]::ToBase64String($utf8.GetBytes($expectedText))) 'Native stdin changed Unicode, line endings, or the trailing newline.'
        $nativeArgs = (Get-Content -LiteralPath $argsLog | Select-Object -Last 1) | ConvertFrom-Json
        Assert-True (-not (($nativeArgs -join ' ').Contains('Synthetic'))) 'File prompt leaked into native argv.'
        Assert-True (-not $nativeRun.Output.Contains('Synthetic')) 'File prompt leaked into the command summary.'
        Assert-True ($nativeRun.Output.Contains('<stdin-prompt:')) 'Summary did not identify stdin transport.'
        Assert-True ($nativeRun.Output.Contains('--output-format stream-json')) 'Stdin summary incorrectly redacted a runtime control.'
        Assert-True ($nativeArgs.Contains('--input-format') -and $nativeArgs.Contains('text')) 'Native prompt did not select text stdin.'
        Assert-True ($nativeArgs.Contains('--resume') -and $nativeArgs.Contains($session) -and -not $nativeArgs.Contains('--session-id')) 'File prompt lost native resume identity.'
        Assert-True ($nativeArgs.Contains('claude-opus-4-6') -and $nativeArgs.Contains('medium') -and $nativeArgs.Contains('default')) 'File prompt changed model, effort or permission controls.'
        Assert-True ($nativeRun.Output.Contains('native stderr marker') -and $nativeRun.Output.Contains('resumed')) "Native stdout/stderr were not rendered: $($nativeRun.Output)"
        Assert-True ((Get-Content -LiteralPath $env:FAKE_CLAUDE_CWD -Raw).Trim() -eq $nativeTarget) 'Native working directory changed.'
    }
    # npm-style PowerShell launchers forward $input into a native executable.
    # Exercise that extra pipeline too, rather than assuming native resolution.
    @'
if ($MyInvocation.ExpectingInput) {
    $input | & (Join-Path $PSScriptRoot 'claude.cmd') @args
} else {
    & (Join-Path $PSScriptRoot 'claude.cmd') @args
}
exit $LASTEXITCODE
'@ | Set-Content -LiteralPath (Join-Path $fakeBin 'claude.ps1') -Encoding utf8NoBOM
    $shimRun = Invoke-RunnerProcess @('-PromptFile', $promptPath, '-WorkingDirectory', $nativeTarget, '-ClaudeConfigDirectory', $claudeConfig)
    Assert-True ($shimRun.ExitCode -eq 0) "PowerShell forwarding shim failed: $($shimRun.Output)"
    Assert-True ([Convert]::ToBase64String([IO.File]::ReadAllBytes($env:FAKE_CLAUDE_STDIN)) -ceq [Convert]::ToBase64String($utf8.GetBytes($expectedText))) 'PowerShell forwarding shim corrupted stdin bytes.'
    Remove-Item -LiteralPath (Join-Path $fakeBin 'claude.ps1')
    $beforeDryArgs = [IO.File]::ReadAllText($argsLog)
    $fileDry = Invoke-RunnerProcess @('-PromptFile', $promptPath, '-WorkingDirectory', $nativeTarget, '-ClaudeConfigDirectory', $dryConfig, '-DryRun')
    Assert-True ($fileDry.ExitCode -eq 0 -and -not (Test-Path -LiteralPath $dryConfig)) 'File DryRun created runtime state.'
    Assert-True ([IO.File]::ReadAllText($argsLog) -ceq $beforeDryArgs) 'File DryRun launched Claude.'
    $formatOverride = Invoke-RunnerProcess @('-PromptFile', $promptPath, '-WorkingDirectory', $nativeTarget, '-ClaudeArgs', '--input-format=stream-json', '-DryRun')
    Assert-True ($formatOverride.ExitCode -ne 0 -and $formatOverride.Output.Contains('Prompt files use text stdin')) 'File prompt accepted an incompatible stdin format.'
    $env:FAKE_CLAUDE_EXIT = '23'
    $nativeFailure = Invoke-RunnerProcess @('-PromptFile', $promptPath, '-WorkingDirectory', $nativeTarget, '-ClaudeConfigDirectory', $claudeConfig)
    Assert-True ($nativeFailure.ExitCode -eq 23 -and $nativeFailure.Output.Contains('native stderr marker')) 'File prompt lost the native exit code or stderr.'

    $reply = Join-Path $testRoot 'round one.md'
    $replyArgs = @('-PromptFile',$promptPath,'-WorkingDirectory',$nativeTarget,'-ClaudeConfigDirectory',$claudeConfig,'-OutputFile',$reply)
    $failed = Invoke-RunnerProcess $replyArgs
    Assert-True ($failed.ExitCode -eq 23 -and !(Test-Path -LiteralPath $reply)) 'Failed process published a reply.'
    $env:FAKE_CLAUDE_EXIT = '0'
    $env:FAKE_CLAUDE_EVENT = '{"type":"result","result":"old"}' + "`n" + '{"type":"result","result":"żółć"}'
    $encodingTest = Join-Path $testRoot 'encoding.ps1'
    @'
param($runner, $brief, $workdir, $config, $reply)
[Console]::OutputEncoding = [Text.Encoding]::ASCII
& $runner -PromptFile $brief -WorkingDirectory $workdir -ClaudeConfigDirectory $config -OutputFile $reply
if ([Console]::OutputEncoding.CodePage -ne 20127) { throw 'Output encoding was not restored.' }
exit $LASTEXITCODE
'@ | Set-Content -LiteralPath $encodingTest -Encoding utf8NoBOM
    $output = & pwsh -NoProfile -File $encodingTest $runner $promptPath $nativeTarget $claudeConfig $reply 2>&1
    Assert-True ($LASTEXITCODE -eq 0 -and [IO.File]::ReadAllText($reply) -ceq 'żółć') "Missing last reply: $output"
    $existing = Invoke-RunnerProcess $replyArgs
    Assert-True ($existing.ExitCode -ne 0) 'Overwrote an existing reply.'
    $second = Join-Path $testRoot 'round two.md'
    $replyArgs[-1] = $second
    foreach ($event in @('{"type":"result","is_error":true,"result":"failure"}','{"type":"system"}','{"type":"result","result":" "}')) {
        $env:FAKE_CLAUDE_EVENT = $event
        $bad = Invoke-RunnerProcess $replyArgs
        Assert-True ($bad.ExitCode -ne 0 -and !(Test-Path -LiteralPath $second)) 'Invalid reply published.'
    }
    Write-Host "claude-runner regression tests passed"
} finally {
    $env:PATH = $oldPath
    Remove-Item Env:FAKE_CLAUDE_ARGS_LOG -ErrorAction SilentlyContinue
    Remove-Item Env:FAKE_CLAUDE_CONFIG_LOG -ErrorAction SilentlyContinue
    Remove-Item Env:FAKE_CLAUDE_EVENT -ErrorAction SilentlyContinue
    Remove-Item Env:FAKE_CLAUDE_EXIT -ErrorAction SilentlyContinue
    Remove-Item Env:FAKE_CLAUDE_STDIN -ErrorAction SilentlyContinue
    Remove-Item Env:FAKE_CLAUDE_CWD -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $testRoot) {
        Remove-Item -Recurse -Force -LiteralPath $testRoot
    }
}
