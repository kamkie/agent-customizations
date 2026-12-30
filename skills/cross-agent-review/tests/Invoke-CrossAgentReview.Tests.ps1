[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$controller = Join-Path $PSScriptRoot '..\scripts\Invoke-CrossAgentReview.ps1'
$shellController = Join-Path $PSScriptRoot '..\scripts\invoke-cross-agent-review.sh'
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('cross-agent-review-tests-' + [guid]::NewGuid())
$target = Join-Path $testRoot 'target'
$origin = Join-Path $testRoot 'origin.git'
$fakeBin = Join-Path $testRoot 'bin'
$fakeCodexHome = Join-Path $testRoot 'codex-home'
$fakeCopilotHome = Join-Path $testRoot 'copilot-home'
$fakeAntigravityHome = Join-Path $testRoot 'antigravity-home'
$runnerPath = Join-Path $fakeCodexHome 'skills\claude-runner\scripts\Invoke-ClaudeRunner.ps1'
$runnerRecord = Join-Path $testRoot 'runner-record.json'
$focusFile = Join-Path $testRoot 'focus.md'
$oldPath = $env:PATH
$oldCodexHome = $env:CODEX_HOME
$oldCopilotHome = $env:COPILOT_HOME
$oldAntigravityHome = $env:ANTIGRAVITY_CONFIG_DIR
$oldRunnerRecord = $env:FAKE_RUNNER_RECORD
$oldPrHead = $env:FAKE_PR_HEAD
$oldPrBase = $env:FAKE_PR_BASE
$assertions = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
    $script:assertions++
}

function Invoke-Git {
    param([Parameter(Mandatory)][string]$WorkingDirectory, [Parameter(Mandatory)][string[]]$Arguments)
    $output = & git -C $WorkingDirectory @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git $($Arguments -join ' ') failed: $($output -join "`n")" }
    return @($output)
}

function Invoke-Controller {
    param(
        [Parameter(Mandatory)][string[]]$Arguments,
        [string]$ControllerPath = $controller
    )

    $startInfo = [Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = (Get-Command pwsh -ErrorAction Stop).Source
    $startInfo.WorkingDirectory = $target
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.Environment['CLAUDE_CONFIG_DIR'] = $testRoot
    foreach ($argument in @('-NoProfile', '-File', $ControllerPath) + $Arguments) {
        $startInfo.ArgumentList.Add($argument)
    }
    $process = [Diagnostics.Process]::Start($startInfo)
    $standardOutput = $process.StandardOutput.ReadToEnd()
    $standardError = $process.StandardError.ReadToEnd()
    $process.WaitForExit()
    return [pscustomobject]@{
        ExitCode = $process.ExitCode
        Stdout = $standardOutput
        Stderr = $standardError
    }
}

try {
    New-Item -ItemType Directory -Force -Path $target, $origin, $fakeBin, (Split-Path -Parent $runnerPath) | Out-Null

    @'
if ($args -contains 'headRefOid') {
    Write-Output $env:FAKE_PR_HEAD
    exit 0
}
if ($args -contains 'number,baseRefName') {
    $baseName = if ($env:FAKE_PR_BASE) { $env:FAKE_PR_BASE } else { 'main' }
    @{ number = 85; baseRefName = $baseName } | ConvertTo-Json -Compress
    exit 0
}
Write-Error "Unexpected fake gh invocation: $($args -join ' ')"
exit 1
'@ | Set-Content -LiteralPath (Join-Path $fakeBin 'gh.ps1') -Encoding utf8NoBOM

    @'
param(
    [string]$WorkingDirectory,
    [int]$ReviewPr,
    [string]$PromptFile,
    [string]$ModelAlias,
    [string]$Effort,
    [string]$PermissionMode,
    [string]$Entrypoint,
    [string[]]$AllowedTools = @(),
    [string]$Name
)
$promptText = if ($PromptFile) { Get-Content -LiteralPath $PromptFile -Raw } else { $null }
[ordered]@{
    RunnerPath = $PSCommandPath
    WorkingDirectory = $WorkingDirectory
    ReviewPr = $ReviewPr
    PromptFile = $PromptFile
    PromptText = $promptText
    ModelAlias = $ModelAlias
    Effort = $Effort
    PermissionMode = $PermissionMode
    AllowedTools = @($AllowedTools)
    Name = $Name
    Entrypoint = $Entrypoint
} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $env:FAKE_RUNNER_RECORD -Encoding utf8NoBOM
Write-Output 'mock review complete'
exit 0
'@ | Set-Content -LiteralPath $runnerPath -Encoding utf8NoBOM

    'review intent' | Set-Content -LiteralPath $focusFile -Encoding utf8NoBOM

    & git init --bare $origin 2>&1 | Out-Null
    & git init -b main $target 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not initialize the test repository.' }
    Invoke-Git $target @('config', 'user.name', 'Cross Review Test') | Out-Null
    Invoke-Git $target @('config', 'user.email', 'cross-review@example.invalid') | Out-Null
    'base' | Set-Content -LiteralPath (Join-Path $target 'change.txt') -Encoding utf8NoBOM
    Invoke-Git $target @('add', 'change.txt') | Out-Null
    Invoke-Git $target @('commit', '-m', 'base') | Out-Null
    Invoke-Git $target @('remote', 'add', 'origin', $origin) | Out-Null
    Invoke-Git $target @('push', '-u', 'origin', 'main') | Out-Null
    Invoke-Git $target @('symbolic-ref', 'refs/remotes/origin/HEAD', 'refs/remotes/origin/main') | Out-Null
    Invoke-Git $target @('checkout', '-b', 'feature') | Out-Null
    'round one' | Set-Content -LiteralPath (Join-Path $target 'change.txt') -Encoding utf8NoBOM
    Invoke-Git $target @('add', 'change.txt') | Out-Null
    Invoke-Git $target @('commit', '-m', 'round one') | Out-Null
    $roundOneHead = (Invoke-Git $target @('rev-parse', 'HEAD') | Select-Object -First 1).Trim()

    $env:PATH = "$fakeBin$([IO.Path]::PathSeparator)$oldPath"
    $env:CODEX_HOME = $fakeCodexHome
    $env:FAKE_RUNNER_RECORD = $runnerRecord
    $env:FAKE_PR_HEAD = $roundOneHead

    $baseHead = (Invoke-Git $target @('rev-parse', 'origin/main') | Select-Object -First 1).Trim()
    $roundOne = Invoke-Controller @('-Direction', 'to-claude', '-FocusFile', $focusFile, '-ModelAlias', 'opus', '-Effort', 'medium')
    Assert-True ($roundOne.ExitCode -eq 0) "Round 1 failed: $($roundOne.Stderr)"
    $roundOneJson = $roundOne.Stdout | ConvertFrom-Json
    $roundOneRecord = Get-Content -LiteralPath $runnerRecord -Raw | ConvertFrom-Json
    $roundOneTools = @($roundOneRecord.AllowedTools) -join ','
    Assert-True ($roundOneJson.scope -eq 'full-change') 'Round 1 did not report full-change scope.'
    Assert-True ($roundOneRecord.ReviewPr -eq 0) 'Round 1 unexpectedly fell back to the built-in PR reviewer without focus.'
    Assert-True ($roundOneRecord.PermissionMode -eq 'dontAsk') 'Round 1 did not use non-interactive read-only permissions.'
    Assert-True ($roundOneRecord.Name -eq 'review-pr-85') 'Round 1 did not use the PR full-change session name.'
    Assert-True ($roundOneRecord.Entrypoint -eq 'cross-agent-review') 'Round 1 would be hidden from the Claude Desktop session list.'
    Assert-True ($roundOneRecord.PromptText.Contains("``git diff --find-renames --unified=80 $baseHead..$roundOneHead``")) 'Round 1 prompt omitted backtick-delimited git diff command.'
    Assert-True ($roundOneRecord.PromptText.Contains('review intent')) 'Round 1 prompt omitted the focus text.'
    Assert-True ($roundOneRecord.PromptText.Contains('hardcoded examples or narrow heuristics')) 'Round 1 prompt omitted goal-fit checks.'
    Assert-True ($roundOneRecord.PromptText.Contains('ANOTHER ROUND: yes or no')) 'Round 1 prompt omitted the vote instruction.'
    Assert-True (-not $roundOneRecord.PromptText.Contains('Do not re-review the pull request')) 'Round 1 prompt unexpectedly applied the repair-only scope rule.'
    Assert-True ($roundOneTools.Contains('git diff') -and $roundOneTools.Contains('gh pr view')) 'Round 1 did not allow read-only Git and PR inspection.'
    Assert-True (-not $roundOneTools.Contains('git push')) 'Round 1 allowed a mutating Git command.'
    Assert-True (-not (Test-Path -LiteralPath ([string]$roundOneRecord.PromptFile))) 'Round 1 left its generated prompt behind.'

    $explicitFull = Invoke-Controller @(
        '-Direction', 'to-claude', '-FocusFile', $focusFile,
        '-Base', $baseHead, '-FullChange', '-ModelAlias', 'opus', '-Effort', 'medium'
    )
    Assert-True ($explicitFull.ExitCode -eq 0) "Explicit -FullChange failed: $($explicitFull.Stderr)"
    $explicitFullJson = $explicitFull.Stdout | ConvertFrom-Json
    $explicitFullRecord = Get-Content -LiteralPath $runnerRecord -Raw | ConvertFrom-Json
    Assert-True ($explicitFullJson.scope -eq 'full-change') 'Explicit -FullChange did not report full-change scope.'
    Assert-True ($explicitFullRecord.PromptText.Contains('hardcoded examples or narrow heuristics')) 'Explicit -FullChange omitted goal-fit checks.'
    Assert-True (-not $explicitFullRecord.PromptText.Contains('Do not re-review the pull request')) 'Explicit -FullChange used the repair-only prompt.'

    'round two' | Set-Content -LiteralPath (Join-Path $target 'change.txt') -Encoding utf8NoBOM
    Invoke-Git $target @('add', 'change.txt') | Out-Null
    Invoke-Git $target @('commit', '-m', 'round two') | Out-Null
    $roundTwoHead = (Invoke-Git $target @('rev-parse', 'HEAD') | Select-Object -First 1).Trim()
    $env:FAKE_PR_HEAD = $roundTwoHead

    $roundTwo = Invoke-Controller @(
        '-Direction', 'to-claude', '-FocusFile', $focusFile,
        '-Base', $roundOneHead, '-ModelAlias', 'opus', '-Effort', 'medium'
    )
    Assert-True ($roundTwo.ExitCode -eq 0) "Round 2 failed: $($roundTwo.Stderr)"
    $roundTwoJson = $roundTwo.Stdout | ConvertFrom-Json
    $roundTwoRecord = Get-Content -LiteralPath $runnerRecord -Raw | ConvertFrom-Json
    $allowedTools = @($roundTwoRecord.AllowedTools) -join ','
    Assert-True ($roundTwoJson.scope -eq 'range') 'Round 2 did not report range scope.'
    Assert-True ($roundTwoRecord.ReviewPr -eq 0) 'Round 2 reused the whole-PR reviewer.'
    Assert-True ($roundTwoRecord.PermissionMode -eq 'dontAsk') 'Round 2 did not use non-interactive read-only permissions.'
    Assert-True ($roundTwoRecord.PromptText.Contains("``git diff --find-renames --unified=80 $roundOneHead..$roundTwoHead``")) 'Round 2 prompt omitted backtick-delimited git diff command.'
    Assert-True ($roundTwoRecord.PromptText.Contains('review intent')) 'Round 2 prompt omitted the focus text.'
    Assert-True ($roundTwoRecord.PromptText.Contains('underlying defect class')) 'Round 2 prompt omitted the defect-class repair check.'
    Assert-True ($roundTwoRecord.PromptText.Contains('Do not re-review the pull request')) 'Round 2 prompt omitted the no-tour rule.'
    Assert-True ($allowedTools.Contains('git diff')) 'Round 2 did not allow range inspection.'
    Assert-True (-not $allowedTools.Contains('git push')) 'Round 2 allowed a mutating Git command.'
    Assert-True (-not (Test-Path -LiteralPath ([string]$roundTwoRecord.PromptFile))) 'Round 2 left its generated prompt behind.'

    # Stacked PR without -Base resolves against the PR's baseRefName, not origin/HEAD
    Invoke-Git $target @('branch', 'parent-branch', $roundOneHead) | Out-Null
    Invoke-Git $target @('push', 'origin', 'parent-branch') | Out-Null
    $env:FAKE_PR_BASE = 'parent-branch'
    try {
        $stackedPr = Invoke-Controller @('-Direction', 'to-claude', '-FocusFile', $focusFile, '-ModelAlias', 'opus', '-Effort', 'medium')
        Assert-True ($stackedPr.ExitCode -eq 0) "Stacked PR review without -Base failed: $($stackedPr.Stderr)"
        $stackedPrJson = $stackedPr.Stdout | ConvertFrom-Json
        Assert-True ($stackedPrJson.base -eq $roundOneHead) "Stacked PR review resolved base $($stackedPrJson.base) instead of PR baseRefName $roundOneHead."
        Assert-True ($stackedPrJson.scope -eq 'full-change') 'Stacked PR review did not report full-change scope.'
    } finally {
        Remove-Item Env:FAKE_PR_BASE -ErrorAction SilentlyContinue
    }

    Remove-Item -LiteralPath $runnerRecord -Force
    $emptyRange = Invoke-Controller @('-Direction', 'to-claude', '-FocusFile', $focusFile, '-Base', $roundTwoHead)
    Assert-True ($emptyRange.ExitCode -eq 1) 'An empty later-round range was not rejected.'
    Assert-True (-not (Test-Path -LiteralPath $runnerRecord)) 'The reviewer ran for an empty range.'

    $ghPath = Join-Path $fakeBin 'gh.ps1'
    $savedGh = Get-Content -LiteralPath $ghPath -Raw
    'Write-Error "gh should not be invoked with -NoPr"; exit 99' | Set-Content -LiteralPath $ghPath -Encoding utf8NoBOM
    try {
        $noPrFull = Invoke-Controller @(
            '-Direction', 'to-claude', '-FocusFile', $focusFile,
            '-NoPr', '-ModelAlias', 'opus', '-Effort', 'medium'
        )
        Assert-True ($noPrFull.ExitCode -eq 0) "-NoPr full-change review without -Base failed: $($noPrFull.Stderr)"
        $noPrFullJson = $noPrFull.Stdout | ConvertFrom-Json
        $noPrFullRecord = Get-Content -LiteralPath $runnerRecord -Raw | ConvertFrom-Json
        Assert-True ($noPrFullJson.scope -eq 'full-change') '-NoPr without -Base did not report full-change scope.'
        Assert-True ($noPrFullJson.base -eq $baseHead) '-NoPr without -Base did not resolve origin/HEAD merge-base.'
        Assert-True ($noPrFullRecord.Name -eq 'review-full') '-NoPr without -Base did not use review-full session name.'
        Assert-True (-not ((@($noPrFullRecord.AllowedTools) -join ',').Contains('gh pr'))) '-NoPr full-change unexpectedly included gh PR tools.'

        $noPrRun = Invoke-Controller @(
            '-Direction', 'to-claude', '-FocusFile', $focusFile,
            '-Base', $roundOneHead, '-NoPr', '-ModelAlias', 'opus', '-Effort', 'medium'
        )
        Assert-True ($noPrRun.ExitCode -eq 0) "-NoPr range review failed: $($noPrRun.Stderr)"
        $noPrJson = $noPrRun.Stdout | ConvertFrom-Json
        $noPrRecord = Get-Content -LiteralPath $runnerRecord -Raw | ConvertFrom-Json
        Assert-True ($noPrJson.scope -eq 'range') '-NoPr did not report range scope.'
        Assert-True ($noPrRecord.ReviewPr -eq 0) '-NoPr unexpectedly set ReviewPr.'
        Assert-True ($noPrRecord.Name -eq 'review-range') '-NoPr did not use review-range session name.'
        Assert-True (-not ((@($noPrRecord.AllowedTools) -join ',').Contains('gh pr'))) '-NoPr unexpectedly included gh PR tools.'
    } finally {
        $savedGh | Set-Content -LiteralPath $ghPath -Encoding utf8NoBOM
    }

    '[Console]::Error.WriteLine("no pull requests found"); exit 1' | Set-Content -LiteralPath $ghPath -Encoding utf8NoBOM
    try {
        $missingPr = Invoke-Controller @('-Direction', 'to-claude', '-FocusFile', $focusFile, '-ModelAlias', 'opus', '-Effort', 'medium')
        Assert-True ($missingPr.ExitCode -eq 1) 'Missing PR without -NoPr was not rejected.'
        $cleanMissingPrStderr = (($missingPr.Stderr -replace '\x1b\[[0-9;]*m', '') -replace '\r?\n\s*\|\s*', ' ') -replace '\s+', ' '
        Assert-True ($cleanMissingPrStderr.Contains('pass -NoPr for a bare branch')) "Missing PR error did not guide bare-branch callers to -NoPr: $($missingPr.Stderr)"
    } finally {
        $savedGh | Set-Content -LiteralPath $ghPath -Encoding utf8NoBOM
    }

    $copilotRunnerPath = Join-Path $fakeCopilotHome 'skills\claude-runner\scripts\Invoke-ClaudeRunner.ps1'
    $copilotCrossReviewDir = Join-Path $fakeCopilotHome 'skills\cross-agent-review\scripts'
    $copilotController = Join-Path $copilotCrossReviewDir 'Invoke-CrossAgentReview.ps1'
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $copilotRunnerPath), $copilotCrossReviewDir | Out-Null
    Copy-Item -LiteralPath $runnerPath -Destination $copilotRunnerPath -Force
    Copy-Item -LiteralPath $controller -Destination $copilotController -Force
    Copy-Item -LiteralPath (Join-Path (Split-Path $controller) 'claude-runner-script.mjs') -Destination $copilotCrossReviewDir
    $env:CODEX_HOME = Join-Path $testRoot 'empty-codex-home'
    $env:COPILOT_HOME = $fakeCopilotHome
    $copilotFallback = Invoke-Controller @('-Direction', 'to-claude', '-FocusFile', $focusFile, '-ModelAlias', 'opus', '-Effort', 'medium')
    Assert-True ($copilotFallback.ExitCode -eq 0) "Copilot home runner fallback failed: $($copilotFallback.Stderr)"
    Assert-True (Test-Path -LiteralPath $runnerRecord) 'Copilot home claude-runner was not invoked.'

    Remove-Item -LiteralPath $runnerRecord -Force
    'exit 1' | Set-Content -LiteralPath $runnerPath -Encoding utf8NoBOM
    $env:CODEX_HOME = $fakeCodexHome
    $siblingRun = Invoke-Controller -ControllerPath $copilotController -Arguments @('-Direction', 'to-claude', '-FocusFile', $focusFile, '-ModelAlias', 'opus', '-Effort', 'medium')
    Assert-True ($siblingRun.ExitCode -eq 0) "Installed Copilot sibling runner preference failed: $($siblingRun.Stderr)"
    Assert-True (Test-Path -LiteralPath $runnerRecord) 'Installed Copilot controller did not prefer its sibling claude-runner.'

    $antigravityPluginRoot = Join-Path $fakeAntigravityHome 'plugins\agent-customizations'
    $antigravityRunnerPath = Join-Path $antigravityPluginRoot 'skills\claude-runner\scripts\Invoke-ClaudeRunner.ps1'
    $antigravityCrossReviewDir = Join-Path $antigravityPluginRoot 'skills\cross-agent-review\scripts'
    $antigravityController = Join-Path $antigravityCrossReviewDir 'Invoke-CrossAgentReview.ps1'
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $antigravityRunnerPath), $antigravityCrossReviewDir | Out-Null
    Copy-Item -LiteralPath $copilotRunnerPath -Destination $antigravityRunnerPath -Force
    Copy-Item -LiteralPath $controller -Destination $antigravityController -Force
    Copy-Item -LiteralPath (Join-Path (Split-Path $controller) 'claude-runner-script.mjs') -Destination $antigravityCrossReviewDir

    Remove-Item -LiteralPath $runnerRecord -Force
    $env:CODEX_HOME = Join-Path $testRoot 'empty-codex-home'
    $env:COPILOT_HOME = Join-Path $testRoot 'empty-copilot-home'
    $env:ANTIGRAVITY_CONFIG_DIR = $fakeAntigravityHome
    $antigravityFallback = Invoke-Controller @('-Direction', 'to-claude', '-FocusFile', $focusFile, '-ModelAlias', 'opus', '-Effort', 'medium')
    Assert-True ($antigravityFallback.ExitCode -eq 0) "Antigravity config dir runner fallback failed: $($antigravityFallback.Stderr)"
    Assert-True (Test-Path -LiteralPath $runnerRecord) 'Antigravity plugin claude-runner was not invoked.'
    $antigravityFallbackRecord = Get-Content -LiteralPath $runnerRecord -Raw | ConvertFrom-Json
    Assert-True ([IO.Path]::GetFullPath([string]$antigravityFallbackRecord.RunnerPath).Equals([IO.Path]::GetFullPath($antigravityRunnerPath), [StringComparison]::OrdinalIgnoreCase)) 'Antigravity fallback did not resolve claude-runner from ANTIGRAVITY_CONFIG_DIR/plugins/agent-customizations/skills/.'

    Remove-Item -LiteralPath $runnerRecord -Force
    'exit 1' | Set-Content -LiteralPath $copilotRunnerPath -Encoding utf8NoBOM
    $env:CODEX_HOME = $fakeCodexHome
    $env:COPILOT_HOME = $fakeCopilotHome
    $env:ANTIGRAVITY_CONFIG_DIR = $fakeAntigravityHome
    $antigravitySiblingRun = Invoke-Controller -ControllerPath $antigravityController -Arguments @('-Direction', 'to-claude', '-FocusFile', $focusFile, '-ModelAlias', 'opus', '-Effort', 'medium')
    Assert-True ($antigravitySiblingRun.ExitCode -eq 0) "Installed Antigravity plugin sibling runner preference failed: $($antigravitySiblingRun.Stderr)"
    Assert-True (Test-Path -LiteralPath $runnerRecord) 'Installed Antigravity plugin controller did not prefer its sibling claude-runner.'
    $antigravitySiblingRecord = Get-Content -LiteralPath $runnerRecord -Raw | ConvertFrom-Json
    Assert-True ([IO.Path]::GetFullPath([string]$antigravitySiblingRecord.RunnerPath).Equals([IO.Path]::GetFullPath($antigravityRunnerPath), [StringComparison]::OrdinalIgnoreCase)) 'Installed Antigravity plugin controller did not invoke its sibling claude-runner.'

    # Invoke-Controller sets CLAUDE_CONFIG_DIR to $testRoot.
    $codexScript = "$testRoot/skills/codex-app-review/scripts/codex-app-review.mjs"
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $codexScript)
    $codexReport = @'
const value = name => process.argv[process.argv.indexOf(name) + 1]
if (!process.argv.includes('--json') || !value('--focus-file')) process.exit(1)
console.error('[codex-app-review] Thread ready: thread-1')
console.log(JSON.stringify({status: 'completed', base: value('--base'), head: 'HEAD_SHA', reviewOutcome: 'no findings', reviewText: 'No defects. ' + value('--model')}))
'@
    $codexReport.Replace('HEAD_SHA', $env:FAKE_PR_HEAD) | Set-Content $codexScript
    $pinned = Invoke-Controller @('-Direction','to-codex','-FocusFile',$focusFile,'-ExactModel','gpt-6.3-astra')
    Assert-True ($pinned.ExitCode -eq 0 -and $pinned.Stderr.Contains('Thread ready')) "Missing live Codex progress: $($pinned.Stderr)"
    Assert-True (($pinned.Stdout | ConvertFrom-Json).verdict -eq 'No defects. gpt-6.3-astra') 'Missing Codex verdict.'
    # A home that links into the checkout must not supply the reviewer.
    $trustedScript = Join-Path $fakeCopilotHome 'skills/codex-app-review/scripts/codex-app-review.mjs'
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $trustedScript) -Force
    $codexReport.Replace('HEAD_SHA', $env:FAKE_PR_HEAD).Replace('No defects. ', 'Trusted. ') | Set-Content $trustedScript
    $installedSkill = "$testRoot/skills/codex-app-review"
    $hostileSkill = Join-Path $target '.git/hostile-skill'
    Move-Item -LiteralPath $installedSkill -Destination $hostileSkill
    try {
        $null = New-Item -ItemType ($IsWindows ? 'Junction' : 'SymbolicLink') -Path $installedSkill -Target $hostileSkill
        $linkedRun = Invoke-Controller @('-Direction','to-codex','-FocusFile',$focusFile,'-ExactModel','gpt-6.3-astra')
        Assert-True (($linkedRun.Stdout | ConvertFrom-Json).verdict -like 'Trusted.*') "The checkout supplied the reviewer: $($linkedRun.Stderr)"
    } finally {
        if (Test-Path -LiteralPath $installedSkill) { (Get-Item -LiteralPath $installedSkill).Delete() }
        Move-Item -LiteralPath $hostileSkill -Destination $installedSkill
    }
    $codexReport.Replace('HEAD_SHA', $env:FAKE_PR_HEAD).Replace("reviewOutcome: 'no findings', ", '') | Set-Content $codexScript
    $oldRunner = Invoke-Controller @('-Direction','to-codex','-FocusFile',$focusFile)
    Assert-True ($oldRunner.ExitCode -eq 1 -and $oldRunner.Stderr.Contains('review outcome')) 'A report without an outcome was accepted.'
    $codexReport | Set-Content $codexScript
    $wrongRange = Invoke-Controller @('-Direction','to-codex','-FocusFile',$focusFile)
    Assert-True ($wrongRange.ExitCode -eq 1 -and $wrongRange.Stderr.Contains('different range')) 'A review of another range was accepted.'
    @'
console.error('[codex-app-review] Reasoning: authentication failed')
console.error('[codex-app-review] Codex error: 429 quota exceeded')
console.error('[codex-app-review] Failed: 429 quota exceeded\nRetry-After: 12')
console.log('{"reviewText":"Review about billing"}')
process.exitCode = 1
'@ | Set-Content $codexScript
    $failure = Invoke-Controller @('-Direction','to-codex','-FocusFile',$focusFile,'-ExactModel','gpt-6.3-astra')
    Assert-True ($failure.ExitCode -ne 0) 'A transport failure counted as a review.'
    Assert-True (($failure.Stdout | ConvertFrom-Json).transportError -eq "429 quota exceeded`nRetry-After: 12") 'Lost or mixed Codex diagnostic.'
    foreach ($case in @{ Exit = 1; Cause = 'codex-app-review exited 1' }, @{ Exit = 2; Cause = 'Reasoning: authentication failed' }) {
        "console.error('[codex-app-review] Reasoning: authentication failed'); process.exitCode = $($case.Exit)" | Set-Content $codexScript
        $cutOff = Invoke-Controller @('-Direction','to-codex','-FocusFile',$focusFile)
        Assert-True (($cutOff.Stdout | ConvertFrom-Json).transportError -eq $case.Cause) "Wrong cause for exit $($case.Exit): $($cutOff.Stdout)"
    }
    "console.error('HTTP 503'); process.exitCode = 1" | Set-Content $codexScript
    $startup = Invoke-Controller @('-Direction','to-codex','-FocusFile',$focusFile,'-ExactModel','gpt-6.3-astra')
    Assert-True (($startup.Stdout | ConvertFrom-Json).transportError -eq 'HTTP 503') 'Lost top-level Codex failure.'

    $gitBash = Join-Path (Split-Path -Parent (Split-Path -Parent (Get-Command git).Source)) 'bin\bash.exe'
    if (Test-Path -LiteralPath $gitBash -PathType Leaf) {
        & $gitBash -n $shellController
        Assert-True ($LASTEXITCODE -eq 0) 'The Bash entrypoint has invalid syntax.'
    }

    [ordered]@{ result = 'passed'; assertions = $assertions } | ConvertTo-Json
} finally {
    $env:PATH = $oldPath
    if ($null -eq $oldCodexHome) { Remove-Item Env:CODEX_HOME -ErrorAction SilentlyContinue } else { $env:CODEX_HOME = $oldCodexHome }
    if ($null -eq $oldCopilotHome) { Remove-Item Env:COPILOT_HOME -ErrorAction SilentlyContinue } else { $env:COPILOT_HOME = $oldCopilotHome }
    if ($null -eq $oldAntigravityHome) { Remove-Item Env:ANTIGRAVITY_CONFIG_DIR -ErrorAction SilentlyContinue } else { $env:ANTIGRAVITY_CONFIG_DIR = $oldAntigravityHome }
    if ($null -eq $oldRunnerRecord) { Remove-Item Env:FAKE_RUNNER_RECORD -ErrorAction SilentlyContinue } else { $env:FAKE_RUNNER_RECORD = $oldRunnerRecord }
    if ($null -eq $oldPrHead) { Remove-Item Env:FAKE_PR_HEAD -ErrorAction SilentlyContinue } else { $env:FAKE_PR_HEAD = $oldPrHead }
    if ($null -eq $oldPrBase) { Remove-Item Env:FAKE_PR_BASE -ErrorAction SilentlyContinue } else { $env:FAKE_PR_BASE = $oldPrBase }
    if (Test-Path -LiteralPath $testRoot) { Remove-Item -LiteralPath $testRoot -Recurse -Force }
}
