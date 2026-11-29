[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'AgentCustomization.Common.ps1')

$temporaryRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$sandbox = Join-Path $temporaryRoot ('agent-customizations-test-' + [guid]::NewGuid().ToString('N'))
$resolvedSandbox = [IO.Path]::GetFullPath($sandbox)
if (-not $resolvedSandbox.StartsWith($temporaryRoot, [StringComparison]::OrdinalIgnoreCase)) {
    throw "Refusing to use a test path outside the system temporary directory: $resolvedSandbox"
}
$codexSandbox = Join-Path $resolvedSandbox 'codex'
$claudeSandbox = Join-Path $resolvedSandbox 'claude'
$copilotSandbox = Join-Path $resolvedSandbox 'copilot'
$antigravitySandbox = Join-Path $resolvedSandbox 'antigravity'

# Several managed handlers share the Stop event, so find one by its identity, never by its position.
function Get-ManagedJobsStopGroup {
    param([Parameter(Mandatory)]$Config)
    @($Config.hooks.Stop | Where-Object { @($_.hooks).command -match 'ManagedHookId "managed-jobs-stop"' })[0]
}

try {
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'verify.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Repository verification test failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\tests\MarkdownLinks.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Markdown file-link tests failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\tests\SkillStructure.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Skill structure verification tests failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\tests\InstructionInstallation.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Instruction installation precondition tests failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\tests\InstructionBehavior.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Instruction behavior evaluation contract test failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\tests\SkillRouting.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Skill routing evaluation contract test failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\tests\InstructionActions.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Instruction action dispatcher and observation test failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\skills\claude-runner\tests\Invoke-ClaudeRunner.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Claude runner tests failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\skills\cross-agent-review\tests\Invoke-CrossAgentReview.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Cross-agent review range-routing test failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\skills\lavish\tests\Invoke-Lavish.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Lavish tests failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\skills\managed-jobs\tests\ManagedJobs.Profile.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Managed-job profile regression tests failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\skills\managed-jobs\tests\ManagedJobs.AtomicWrite.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Managed-job atomic record write test failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\skills\managed-jobs\tests\ManagedJobs.ControllerContract.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Managed-job controller contract test failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\skills\managed-jobs\tests\ManagedJobs.GuardCache.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Managed-job guard cache serialization test failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\skills\session-ledger\tests\Invoke-SessionLedger.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Session ledger skill tests failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\skills\store-secret-from-dialog\tests\Send-SecretFromDialog.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Secret dialog tests failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\hooks\codex\managed-jobs\tests\CodexManagedJobHooks.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Codex managed-job hook lifecycle test failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\hooks\claude\managed-jobs\tests\ClaudeManagedJobHooks.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Claude managed-job hook lifecycle test failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\hooks\codex\git-closeout\tests\GitCloseout.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Git closeout hook tests failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\hooks\shared\closing-phrase\tests\ClosingPhrase.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Closing-phrase Stop hook test failed.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '..\hooks\shared\session-ledger\tests\SessionLedgerHook.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Session ledger hook tests failed.' }

    $null = New-Item -ItemType Directory -Path $codexSandbox -Force
    $lookalikeStopCommand = 'pwsh -NoProfile -ExecutionPolicy Bypass -File "' +
        (Join-Path $codexSandbox 'hooks\managed-jobs\ManagedJob.StopHook.ps1') +
        '" -UnrelatedMode'
    $legacyPreToolCommand = 'pwsh -NoProfile -ExecutionPolicy Bypass -File "' +
        (Join-Path $codexSandbox 'skills\managed-jobs\scripts\ManagedJob.PreToolUseHook.ps1') +
        '"'
    [ordered]@{
        hooks = [ordered]@{
            PreToolUse = @(
                [ordered]@{
                    matcher = '^Bash$'
                    hooks = @(
                        [ordered]@{
                            type = 'command'
                            command = $legacyPreToolCommand
                            commandWindows = $legacyPreToolCommand
                            timeout = 10
                            statusMessage = 'Checking long-running process ownership'
                        }
                    )
                }
            )
            UserPromptSubmit = @(
                [ordered]@{
                    hooks = @(
                        [ordered]@{
                            type = 'command'
                            command = 'unrelated-hook'
                            commandWindows = 'unrelated-hook'
                            timeout = 5
                        },
                        [ordered]@{
                            type = 'command'
                            command = $lookalikeStopCommand
                            commandWindows = $lookalikeStopCommand
                            timeout = 7
                        }
                    )
                }
            )
        }
    } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $codexSandbox 'hooks.json') -Encoding utf8

    $null = New-Item -ItemType Directory -Path $claudeSandbox -Force
    $claudeSettingsPath = Join-Path $claudeSandbox 'settings.json'
    $claudeLegacyPreToolCommand = 'pwsh -NoProfile -ExecutionPolicy Bypass -File "' +
        (Join-Path $claudeSandbox 'skills\managed-jobs\scripts\ManagedJob.PreToolUseHook.ps1') +
        '"'
    [ordered]@{
        model = 'opus'
        permissions = [ordered]@{ allow = @('Read') }
        hooks = [ordered]@{
            PreToolUse = @(
                [ordered]@{
                    matcher = '^Bash$'
                    hooks = @(
                        [ordered]@{
                            type = 'command'
                            command = $claudeLegacyPreToolCommand
                            timeout = 10
                        }
                    )
                }
            )
            UserPromptSubmit = @(
                [ordered]@{
                    hooks = @(
                        [ordered]@{
                            type = 'command'
                            command = 'claude-unrelated-hook'
                            timeout = 5
                        }
                    )
                }
            )
        }
    } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $claudeSettingsPath -Encoding utf8

    $antigravityBundleSandbox = Join-Path $antigravitySandbox 'plugins\agent-customizations'
    $null = New-Item -ItemType Directory -Path $antigravityBundleSandbox -Force
    [ordered]@{
        name = 'agent-customizations'
        managedBy = 'agent-customizations'
    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $antigravityBundleSandbox 'plugin.json') -Encoding utf8
    [ordered]@{
        'custom-lint' = [ordered]@{
            PostToolUse = @(
                [ordered]@{
                    matcher = '^Bash$'
                    hooks = @(
                        [ordered]@{
                            type = 'command'
                            command = 'antigravity-custom-lint'
                            timeout = 5
                        }
                    )
                }
            )
        }
        'session-ledger' = [ordered]@{
            PreInvocation = @(
                [ordered]@{
                    type = 'command'
                    command = 'antigravity-unrelated-pre-invocation'
                    timeout = 3
                }
            )
        }
    } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $antigravityBundleSandbox 'hooks.json') -Encoding utf8

    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'install.ps1') `
        -Target All `
        -CodexHome $codexSandbox `
        -ClaudeHome $claudeSandbox `
        -CopilotHome $copilotSandbox `
        -AntigravityHome $antigravitySandbox `
        -AllowDirty `
        -AllowNonMain
    if ($LASTEXITCODE -ne 0) { throw 'Sandbox installation test failed.' }

    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'status.ps1') `
        -Target All `
        -CodexHome $codexSandbox `
        -ClaudeHome $claudeSandbox `
        -CopilotHome $copilotSandbox `
        -AntigravityHome $antigravitySandbox `
        -SummaryOnly
    if ($LASTEXITCODE -ne 0) { throw 'Installed sandboxes should be in sync.' }

    $sandboxHomes = @{
        codex = $codexSandbox
        claude = $claudeSandbox
        copilot = $copilotSandbox
        antigravity = $antigravitySandbox
    }

    foreach ($targetName in @('codex', 'claude', 'copilot', 'antigravity')) {
        $target = Get-CustomizationTarget -Name $targetName
        $targetHome = $sandboxHomes[$targetName]
        $installedInstructions = Join-Path $targetHome ([string]$target.instructions.destination)
        $sourceParts = foreach ($source in @($target.instructions.sources)) {
            $sourcePath = Join-Path $PSScriptRoot "..\$source"
            [IO.File]::ReadAllText($sourcePath).Replace("`r`n", "`n").TrimEnd([char[]]"`r`n")
        }
        $expectedInstructions = ($sourceParts -join "`n`n") + "`n"
        $actualInstructions = [IO.File]::ReadAllText($installedInstructions).Replace("`r`n", "`n")
        if ($actualInstructions -cne $expectedInstructions) {
            throw "$($target.displayName) installation did not compose its shared and target instruction sources."
        }
    }

    $antigravityPluginJsonPath = Join-Path $antigravitySandbox 'plugins\agent-customizations\plugin.json'
    if (-not (Test-Path -LiteralPath $antigravityPluginJsonPath -PathType Leaf)) {
        throw 'Antigravity installation did not write plugins/agent-customizations/plugin.json.'
    }
    $antigravityPluginJson = Get-Content -LiteralPath $antigravityPluginJsonPath -Raw | ConvertFrom-Json
    if ([string]$antigravityPluginJson.name -cne 'agent-customizations' -or
        [string]$antigravityPluginJson.managedBy -cne 'agent-customizations') {
        throw 'Antigravity plugin.json does not declare name=agent-customizations and managedBy=agent-customizations.'
    }
    $antigravityRulesPath = Join-Path $antigravitySandbox 'plugins\agent-customizations\rules\AGENTS.md'
    if ([IO.File]::ReadAllBytes($antigravityRulesPath).Length -gt 24000) {
        throw 'Installed Antigravity rules/AGENTS.md exceeds 24000 UTF-8 bytes.'
    }
    $antigravityHooksPath = Join-Path $antigravitySandbox 'plugins\agent-customizations\hooks.json'
    $antigravityHookScriptPath = Join-Path $antigravitySandbox 'plugins\agent-customizations\hooks\session-ledger\SessionLedger.Hook.ps1'
    if (-not (Test-Path -LiteralPath $antigravityHooksPath -PathType Leaf)) {
        throw 'Antigravity installation did not write plugins/agent-customizations/hooks.json.'
    }
    if (-not (Test-Path -LiteralPath $antigravityHookScriptPath -PathType Leaf) -or
        -not (Test-FilesEqual -Source (Join-Path $PSScriptRoot '..\hooks\shared\session-ledger\SessionLedger.Hook.ps1') -Target $antigravityHookScriptPath)) {
        throw 'Antigravity installation did not copy hooks/session-ledger/SessionLedger.Hook.ps1 cleanly.'
    }
    $antigravityHooks = Get-Content -LiteralPath $antigravityHooksPath -Raw | ConvertFrom-Json
    if ($null -ne $antigravityHooks.PSObject.Properties['hooks'] -or
        $null -eq $antigravityHooks.PSObject.Properties['session-ledger']) {
        throw 'Antigravity hooks.json must use top-level hook-name keys (session-ledger), not a Codex-style hooks wrapper.'
    }
    if ($null -eq $antigravityHooks.PSObject.Properties['custom-lint'] -or
        [string]$antigravityHooks.'custom-lint'.PostToolUse[0].matcher -cne '^Bash$' -or
        [string]$antigravityHooks.'custom-lint'.PostToolUse[0].hooks[0].command -cne 'antigravity-custom-lint') {
        throw 'Antigravity hook installation must preserve unrelated top-level hook groups in hooks.json.'
    }
    $agySessionLedger = $antigravityHooks.'session-ledger'
    if ($agySessionLedger.PreInvocation -isnot [System.Array] -or @($agySessionLedger.PreInvocation).Count -ne 2 -or
        $agySessionLedger.Stop -isnot [System.Array] -or @($agySessionLedger.Stop).Count -ne 1) {
        throw 'Antigravity session-ledger PreInvocation must preserve the unrelated handler alongside the managed handler, and Stop must be a flat single-handler array.'
    }
    $agyUnrelatedPre = @($agySessionLedger.PreInvocation | Where-Object { [string]$_.command -ceq 'antigravity-unrelated-pre-invocation' })
    $agyManagedPre = @($agySessionLedger.PreInvocation | Where-Object { [string]$_.command -match 'ManagedHookId "session-ledger-pre-invocation"' })
    if ($agyUnrelatedPre.Count -ne 1 -or [int]$agyUnrelatedPre[0].timeout -ne 3) {
        throw 'Antigravity hook installation must preserve unrelated handlers inside shared session-ledger events.'
    }
    if ($agyManagedPre.Count -ne 1) {
        throw 'Antigravity session-ledger PreInvocation must contain exactly one managed handler.'
    }
    $agyPre = $agyManagedPre[0]
    $agyStop = $agySessionLedger.Stop[0]
    if ($null -ne $agyPre.PSObject.Properties['hooks'] -or $null -ne $agyPre.PSObject.Properties['commandWindows'] -or
        [string]$agyPre.type -cne 'command' -or [int]$agyPre.timeout -ne 5 -or
        [string]$agyPre.command -cne 'pwsh -NoProfile -ExecutionPolicy Bypass -File "./hooks/session-ledger/SessionLedger.Hook.ps1" -ManagedHookId "session-ledger-pre-invocation"') {
        throw 'Antigravity session-ledger PreInvocation handler does not match the reviewed flat Antigravity schema.'
    }
    if ($null -ne $agyStop.PSObject.Properties['hooks'] -or $null -ne $agyStop.PSObject.Properties['commandWindows'] -or
        [string]$agyStop.type -cne 'command' -or [int]$agyStop.timeout -ne 5 -or
        [string]$agyStop.command -cne 'pwsh -NoProfile -ExecutionPolicy Bypass -File "./hooks/session-ledger/SessionLedger.Hook.ps1" -ManagedHookId "session-ledger-stop"') {
        throw 'Antigravity session-ledger Stop handler does not match the reviewed flat Antigravity schema.'
    }

    $verifiedComposedSkillOverlays = 0
    foreach ($targetName in @('codex', 'claude', 'copilot', 'antigravity')) {
        $targetHome = $sandboxHomes[$targetName]
        $skillItems = @(Get-CustomizationDirectoryItems -TargetName $targetName | Where-Object Kind -eq 'Skill')
        foreach ($item in $skillItems) {
            $installedSkillRoot = Join-Path $targetHome $item.Destination
            $installedSkillMd = Join-Path $installedSkillRoot 'SKILL.md'
            if (-not (Test-Path -LiteralPath $installedSkillMd -PathType Leaf)) {
                throw "Installed skill '$($item.Name)' for $targetName is missing SKILL.md."
            }
            if (Test-Path -LiteralPath (Join-Path $installedSkillRoot 'tests')) {
                throw "Skill tests directory must never be deployed: $targetName/$($item.Name)/tests"
            }
            $installedAgentsDir = Join-Path $installedSkillRoot 'agents'
            if (Test-Path -LiteralPath $installedAgentsDir -PathType Container) {
                $rawAgentMarkdown = @(Get-ChildItem -LiteralPath $installedAgentsDir -File -Filter '*.md' -Force)
                if ($rawAgentMarkdown.Count -gt 0) {
                    throw "Raw agents/*.md overlay files must not be deployed: $targetName/$($item.Name)"
                }
                if ($targetName -ne 'codex' -and (Test-Path -LiteralPath (Join-Path $installedAgentsDir 'openai.yaml'))) {
                    throw "agents/openai.yaml must only be deployed to Codex: $targetName/$($item.Name)"
                }
                foreach ($refDir in Get-ChildItem -LiteralPath $installedAgentsDir -Directory -Force) {
                    if ($refDir.Name -cne "$targetName-references") {
                        throw "Foreign target reference directory deployed to ${targetName}/$($item.Name): $($refDir.Name)"
                    }
                }
            }
            $sourceOverlay = Join-Path $item.Source "agents\$targetName.md"
            if (Test-Path -LiteralPath $sourceOverlay -PathType Leaf) {
                $expectedSkillMap = Get-CustomizationSkillContentMap -SkillRoot $item.Source -TargetName $targetName
                $expectedSkillMd = [string]$expectedSkillMap['SKILL.md'].Content
                $actualSkillMd = [IO.File]::ReadAllText($installedSkillMd).Replace("`r`n", "`n")
                if ($actualSkillMd -cne $expectedSkillMd) {
                    throw "Skill '$($item.Name)' for $targetName did not compose its target overlay into SKILL.md."
                }
                $verifiedComposedSkillOverlays++
            }
        }
    }
    if ($verifiedComposedSkillOverlays -lt 4) {
        throw "Expected composed skill overlays to be verified across targets; verified $verifiedComposedSkillOverlays."
    }
    if (-not (Test-Path -LiteralPath (Join-Path $codexSandbox 'skills\managed-jobs\agents\openai.yaml') -PathType Leaf)) {
        throw 'Codex installation must deploy agents/openai.yaml when present.'
    }
    if (-not (Test-Path -LiteralPath (Join-Path $codexSandbox 'skills\teams-graph-connector\agents\codex-references\codex.md') -PathType Leaf)) {
        throw 'Codex installation must deploy teams-graph-connector codex-references.'
    }
    if (-not (Test-Path -LiteralPath (Join-Path $claudeSandbox 'skills\teams-graph-connector\agents\claude-references\claude.md') -PathType Leaf)) {
        throw 'Claude installation must deploy teams-graph-connector claude-references.'
    }
    if (-not (Test-Path -LiteralPath (Join-Path $claudeSandbox 'skills\orchestrate-work-campaigns\agents\claude-references\claude-code.md') -PathType Leaf)) {
        throw 'Claude installation must deploy orchestrate-work-campaigns claude-references.'
    }

    $codexHooksPath = Join-Path $codexSandbox 'hooks.json'
    $codexHooks = Get-Content -LiteralPath $codexHooksPath -Raw | ConvertFrom-Json
    if (-not $codexHooks.hooks.UserPromptSubmit -or
        [string]$codexHooks.hooks.UserPromptSubmit[0].hooks[0].command -ne 'unrelated-hook') {
        throw 'Codex hook installation must preserve unrelated hook entries.'
    }
    if (@($codexHooks.hooks.UserPromptSubmit[0].hooks).command -notcontains $lookalikeStopCommand) {
        throw 'Codex hook installation must not claim a different command that merely mentions a managed script path.'
    }
    foreach ($event in @('SessionStart', 'PreToolUse', 'Stop', 'SessionEnd')) {
        if (-not $codexHooks.hooks.PSObject.Properties[$event]) {
            throw "Codex hook installation did not register $event."
        }
    }
    $closeoutPrompt = @($codexHooks.hooks.UserPromptSubmit | ForEach-Object { $_.hooks } |
        Where-Object { $_.command -match 'ManagedHookId "git-closeout-prompt"' })
    $closeoutStop = @($codexHooks.hooks.Stop | ForEach-Object { $_.hooks } |
        Where-Object { $_.command -match 'ManagedHookId "git-closeout-stop"' })
    $closeoutEnd = @($codexHooks.hooks.SessionEnd | ForEach-Object { $_.hooks } |
        Where-Object { $_.command -match 'ManagedHookId "git-closeout-session-end"' })
    if ($closeoutPrompt.Count -ne 1 -or $closeoutStop.Count -ne 1 -or $closeoutEnd.Count -ne 1 -or
        -not (Test-Path -LiteralPath (Join-Path $codexSandbox 'hooks/git-closeout/GitCloseout.Hook.ps1') -PathType Leaf)) {
        throw 'Codex hook installation did not register all Git closeout events and install their script.'
    }
    $codexLedgerPrompt = @($codexHooks.hooks.UserPromptSubmit | ForEach-Object { $_.hooks } |
        Where-Object { $_.command -match 'ManagedHookId "session-ledger-prompt"' })
    $codexLedgerStop = @($codexHooks.hooks.Stop | ForEach-Object { $_.hooks } |
        Where-Object { $_.command -match 'ManagedHookId "session-ledger-stop"' })
    $codexLedgerEnd = @($codexHooks.hooks.SessionEnd | ForEach-Object { $_.hooks } |
        Where-Object { $_.command -match 'ManagedHookId "session-ledger-session-end"' })
    if ($codexLedgerPrompt.Count -ne 1 -or $codexLedgerStop.Count -ne 1 -or $codexLedgerEnd.Count -ne 1 -or
        -not (Test-Path -LiteralPath (Join-Path $codexSandbox 'hooks/session-ledger/SessionLedger.Hook.ps1') -PathType Leaf)) {
        throw 'Codex hook installation did not register all session-ledger events and install their script.'
    }
    $codexSessionStart = $codexHooks.hooks.SessionStart[0]
    if ([string]$codexSessionStart.matcher -ne '^(startup|resume)$' -or
        -not [bool]$codexSessionStart.hooks[0].async -or
        [int]$codexSessionStart.hooks[0].timeout -ne 600 -or
        [string]$codexSessionStart.hooks[0].command -notmatch 'ManagedHookId "managed-jobs-session-start"') {
        throw 'Codex SessionStart hook must schedule ten-minute asynchronous reconciliation for startup and resume.'
    }
    $preToolHandlers = @($codexHooks.hooks.PreToolUse | ForEach-Object { $_.hooks })
    if ($preToolHandlers.Count -ne 1 -or
        [string]$preToolHandlers[0].command -notmatch 'ManagedHookId "managed-jobs-pre-tool-use"') {
        throw 'Codex hook installation did not replace the exact legacy PreToolUse command with one marked managed definition.'
    }
    foreach ($script in @('ManagedJob.StopHook.ps1', 'ManagedJob.SessionEndHook.ps1')) {
        if (-not (Test-Path -LiteralPath (Join-Path $codexSandbox "hooks\managed-jobs\$script") -PathType Leaf)) {
            throw "Codex hook installation did not copy $script."
        }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $codexSandbox 'skills\managed-jobs\scripts\ManagedJob.SessionStartHook.ps1') -PathType Leaf)) {
        throw 'Codex hook installation did not install the shared SessionStart scheduler.'
    }
    if (Test-Path -LiteralPath (Join-Path $claudeSandbox 'hooks.json')) {
        throw 'Claude hook installation must register in settings.json, not a Codex-style hooks.json.'
    }

    $claudeSettings = Get-Content -LiteralPath $claudeSettingsPath -Raw | ConvertFrom-Json
    if ([string]$claudeSettings.model -ne 'opus' -or
        @($claudeSettings.permissions.allow) -notcontains 'Read') {
        throw 'Claude hook installation must preserve unrelated settings keys.'
    }
    if (-not $claudeSettings.hooks.UserPromptSubmit -or
        [string]$claudeSettings.hooks.UserPromptSubmit[0].hooks[0].command -ne 'claude-unrelated-hook') {
        throw 'Claude hook installation must preserve unrelated hook entries.'
    }
    foreach ($event in @('SessionStart', 'PreToolUse', 'UserPromptSubmit', 'Stop', 'StopFailure', 'SessionEnd')) {
        if (-not $claudeSettings.hooks.PSObject.Properties[$event]) {
            throw "Claude hook installation did not register $event."
        }
    }
    $claudeLedgerPrompt = @($claudeSettings.hooks.UserPromptSubmit | ForEach-Object { $_.hooks } |
        Where-Object { $_.command -match 'ManagedHookId "session-ledger-prompt"' })
    $claudeLedgerStop = @($claudeSettings.hooks.Stop | ForEach-Object { $_.hooks } |
        Where-Object { $_.command -match 'ManagedHookId "session-ledger-stop"' })
    $claudeLedgerEnd = @($claudeSettings.hooks.SessionEnd | ForEach-Object { $_.hooks } |
        Where-Object { $_.command -match 'ManagedHookId "session-ledger-session-end"' })
    if ($claudeLedgerPrompt.Count -ne 1 -or $claudeLedgerStop.Count -ne 1 -or $claudeLedgerEnd.Count -ne 1 -or
        -not (Test-Path -LiteralPath (Join-Path $claudeSandbox 'hooks/session-ledger/SessionLedger.Hook.ps1') -PathType Leaf)) {
        throw 'Claude hook installation did not register all session-ledger events and install their script.'
    }
    $claudeSessionStart = $claudeSettings.hooks.SessionStart[0]
    if ([string]$claudeSessionStart.matcher -ne '^(startup|resume)$' -or
        -not [bool]$claudeSessionStart.hooks[0].async -or
        [int]$claudeSessionStart.hooks[0].timeout -ne 600 -or
        [string]$claudeSessionStart.hooks[0].command -notmatch 'ManagedHookId "managed-jobs-session-start"') {
        throw 'Claude SessionStart hook must schedule ten-minute asynchronous reconciliation for startup and resume.'
    }
    $claudePreToolHandlers = @($claudeSettings.hooks.PreToolUse | ForEach-Object { $_.hooks })
    if ($claudePreToolHandlers.Count -ne 1 -or
        [string]$claudePreToolHandlers[0].command -notmatch 'ManagedHookId "managed-jobs-pre-tool-use"') {
        throw 'Claude hook installation did not replace the exact legacy PreToolUse command with one marked managed definition.'
    }
    foreach ($event in @('SessionStart', 'PreToolUse', 'UserPromptSubmit', 'Stop', 'StopFailure', 'SessionEnd')) {
        foreach ($handler in @($claudeSettings.hooks.$event | ForEach-Object { $_.hooks })) {
            $allowedFields = @('type', 'command', 'timeout')
            if ($event -eq 'SessionStart') { $allowedFields += 'async' }
            if (@($handler.PSObject.Properties.Name | Where-Object { $_ -notin $allowedFields }).Count -gt 0) {
                throw "Claude $event hook handlers must carry only reviewed fields that Claude Code settings accept."
            }
        }
    }
    foreach ($script in @('ManagedJob.StopHook.ps1', 'ManagedJob.SessionEndHook.ps1')) {
        $installedHookScript = Join-Path $claudeSandbox "hooks\managed-jobs\$script"
        if (-not (Test-Path -LiteralPath $installedHookScript -PathType Leaf)) {
            throw "Claude hook installation did not copy $script."
        }
        $claudeHookSource = Get-Content -LiteralPath (Join-Path $PSScriptRoot "..\hooks\claude\managed-jobs\$script") -Raw
        if ((Get-Content -LiteralPath $installedHookScript -Raw) -cne $claudeHookSource) {
            throw "Claude installed $script must come from hooks/claude, not the Codex variant."
        }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $claudeSandbox 'skills\managed-jobs\scripts\ManagedJob.SessionStartHook.ps1') -PathType Leaf)) {
        throw 'Claude hook installation did not install the shared SessionStart scheduler.'
    }

    $sessionEndDefinitionBeforeRepair = $codexHooks.hooks.SessionEnd | ConvertTo-Json -Depth 10 -Compress
    (Get-ManagedJobsStopGroup $codexHooks).hooks[0].timeout = 1
    $codexHooks.hooks.SessionStart[0].hooks[0].async = $false
    $codexHooks | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $codexHooksPath -Encoding utf8
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'status.ps1') `
        -Target Codex `
        -CodexHome $codexSandbox `
        -SummaryOnly
    if ($LASTEXITCODE -ne 1) { throw 'Codex status should detect managed hook drift.' }

    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'install.ps1') `
        -Target Codex `
        -CodexHome $codexSandbox `
        -AllowDirty `
        -AllowNonMain
    if ($LASTEXITCODE -ne 0) { throw 'Codex hook repair installation failed.' }
    $repairedHooks = Get-Content -LiteralPath $codexHooksPath -Raw | ConvertFrom-Json
    if ([int](Get-ManagedJobsStopGroup $repairedHooks).hooks[0].timeout -ne 15) {
        throw 'Codex hook repair did not restore the reviewed timeout.'
    }
    if (-not [bool]$repairedHooks.hooks.SessionStart[0].hooks[0].async) {
        throw 'Codex hook repair did not restore asynchronous SessionStart reconciliation.'
    }
    if (($repairedHooks.hooks.SessionEnd | ConvertTo-Json -Depth 10 -Compress) -cne $sessionEndDefinitionBeforeRepair) {
        throw 'Repairing one managed hook must not rewrite an in-sync managed hook definition.'
    }
    if ([string]$repairedHooks.hooks.UserPromptSubmit[0].hooks[0].command -ne 'unrelated-hook') {
        throw 'Codex hook repair must preserve unrelated hook entries.'
    }
    if (@($repairedHooks.hooks.UserPromptSubmit[0].hooks).command -notcontains $lookalikeStopCommand) {
        throw 'Codex hook repair must preserve lookalike commands that it does not own.'
    }

    $misplacedStopGroup = Get-ManagedJobsStopGroup $repairedHooks
    $legacyManagedStopCommand = 'pwsh -NoProfile -ExecutionPolicy Bypass -File "' +
        (Join-Path $codexSandbox 'hooks\legacy\ManagedJob.StopHook.ps1') +
        '" -ManagedHookId "managed-jobs-stop"'
    $misplacedStopGroup.hooks[0].command = $legacyManagedStopCommand
    $misplacedStopGroup.hooks[0].commandWindows = $legacyManagedStopCommand
    $repairedHooks.hooks.Stop = @($repairedHooks.hooks.Stop | Where-Object { $_ -ne $misplacedStopGroup })
    $repairedHooks.hooks.SessionEnd = @($repairedHooks.hooks.SessionEnd) + @($misplacedStopGroup)
    $repairedHooks | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $codexHooksPath -Encoding utf8
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'status.ps1') `
        -Target Codex `
        -CodexHome $codexSandbox `
        -SummaryOnly
    if ($LASTEXITCODE -ne 1) { throw 'Codex status should detect a managed handler registered under the wrong event.' }

    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'install.ps1') `
        -Target Codex `
        -CodexHome $codexSandbox `
        -AllowDirty `
        -AllowNonMain
    if ($LASTEXITCODE -ne 0) { throw 'Codex misplaced-hook repair installation failed.' }
    $relocatedHooks = Get-Content -LiteralPath $codexHooksPath -Raw | ConvertFrom-Json
    $stopScriptName = 'ManagedJob.StopHook.ps1'
    $wrongEventCommands = @($relocatedHooks.hooks.SessionEnd | ForEach-Object { $_.hooks } |
        ForEach-Object { @($_.command, $_.commandWindows) })
    $repairedStopCommand = [string](Get-ManagedJobsStopGroup $relocatedHooks).hooks[0].command
    if (-not $relocatedHooks.hooks.Stop -or
        $wrongEventCommands -match 'ManagedHookId "managed-jobs-stop"' -or
        $repairedStopCommand -notmatch 'ManagedHookId "managed-jobs-stop"' -or
        $repairedStopCommand -notmatch [regex]::Escape($stopScriptName)) {
        throw 'Codex hook repair did not replace the moved legacy managed command with the current Stop handler.'
    }

    $claudeSettings = Get-Content -LiteralPath $claudeSettingsPath -Raw | ConvertFrom-Json
    (Get-ManagedJobsStopGroup $claudeSettings).hooks[0].timeout = 1
    $claudeSettings.hooks.SessionStart[0].hooks[0].async = $false
    $claudeSettings.hooks.SessionEnd[0].hooks[0] |
        Add-Member -NotePropertyName async -NotePropertyValue $true
    $claudeSettings | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $claudeSettingsPath -Encoding utf8
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'status.ps1') `
        -Target Claude `
        -ClaudeHome $claudeSandbox `
        -SummaryOnly
    if ($LASTEXITCODE -ne 1) { throw 'Claude status should detect managed hook drift.' }

    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'install.ps1') `
        -Target Claude `
        -ClaudeHome $claudeSandbox `
        -AllowDirty `
        -AllowNonMain
    if ($LASTEXITCODE -ne 0) { throw 'Claude hook repair installation failed.' }
    $repairedClaudeSettings = Get-Content -LiteralPath $claudeSettingsPath -Raw | ConvertFrom-Json
    if ([int](Get-ManagedJobsStopGroup $repairedClaudeSettings).hooks[0].timeout -ne 15) {
        throw 'Claude hook repair did not restore the reviewed timeout.'
    }
    if (-not [bool]$repairedClaudeSettings.hooks.SessionStart[0].hooks[0].async) {
        throw 'Claude hook repair did not restore asynchronous SessionStart reconciliation.'
    }
    if (@($repairedClaudeSettings.hooks.SessionEnd | ForEach-Object { $_.hooks } | Where-Object { $null -ne $_.PSObject.Properties['async'] }).Count -gt 0) {
        throw 'Claude hook repair must strip execution-changing extra fields from a managed handler.'
    }
    if ([string]$repairedClaudeSettings.model -ne 'opus' -or
        [string]$repairedClaudeSettings.hooks.UserPromptSubmit[0].hooks[0].command -ne 'claude-unrelated-hook') {
        throw 'Claude hook repair must preserve unrelated settings and hook entries.'
    }

    $installedPlugin = Join-Path $claudeSandbox 'skills\session-cost'
    if (-not (Test-Path -LiteralPath (Join-Path $installedPlugin '.claude-plugin\plugin.json') -PathType Leaf)) {
        throw 'Claude installation did not deploy the session-cost plugin into its skills directory.'
    }
    if (Test-Path -LiteralPath (Join-Path $codexSandbox 'skills\session-cost')) {
        throw 'Codex installation must not deploy Claude plugins.'
    }
    if (Test-Path -LiteralPath (Join-Path $copilotSandbox 'skills\session-cost')) {
        throw 'Copilot installation must not deploy Claude plugins.'
    }
    if (Test-Path -LiteralPath (Join-Path $antigravitySandbox 'plugins\agent-customizations\skills\session-cost')) {
        throw 'Antigravity installation must not deploy Claude plugins.'
    }

    Set-Content -LiteralPath $antigravityPluginJsonPath -Value '{"name":"agent-customizations","managedBy":"agent-customizations","drifted":true}' -Encoding utf8
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'status.ps1') `
        -Target Antigravity `
        -AntigravityHome $antigravitySandbox `
        -SummaryOnly
    if ($LASTEXITCODE -ne 1) { throw 'Antigravity status should detect plugin.json drift.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'install.ps1') `
        -Target Antigravity `
        -AntigravityHome $antigravitySandbox `
        -AllowDirty `
        -AllowNonMain
    if ($LASTEXITCODE -ne 0) { throw 'Antigravity plugin.json repair installation failed.' }
    $repairedAntigravityPlugin = Get-Content -LiteralPath $antigravityPluginJsonPath -Raw | ConvertFrom-Json
    if ([string]$repairedAntigravityPlugin.name -cne 'agent-customizations' -or
        [string]$repairedAntigravityPlugin.managedBy -cne 'agent-customizations' -or
        $null -ne $repairedAntigravityPlugin.PSObject.Properties['drifted']) {
        throw 'Antigravity repair did not restore canonical plugin.json.'
    }

    # Antigravity hooks.json drift (modified managed timeout) must be detected and repaired cleanly
    # while preserving unrelated top-level hook groups and unrelated handlers in shared events.
    $driftedAgyHooks = Get-Content -LiteralPath $antigravityHooksPath -Raw | ConvertFrom-Json
    $driftedAgyHooks.'session-ledger'.Stop[0].timeout = 99
    $driftedAgyHooks | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $antigravityHooksPath -Encoding utf8
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'status.ps1') `
        -Target Antigravity `
        -AntigravityHome $antigravitySandbox `
        -SummaryOnly
    if ($LASTEXITCODE -ne 1) { throw 'Antigravity status should detect hooks.json managed handler drift.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'install.ps1') `
        -Target Antigravity `
        -AntigravityHome $antigravitySandbox `
        -AllowDirty `
        -AllowNonMain
    if ($LASTEXITCODE -ne 0) { throw 'Antigravity hooks.json repair installation failed.' }
    $agyHooksStatusOutput = @(& pwsh -NoProfile -File (Join-Path $PSScriptRoot 'status.ps1') `
        -Target Antigravity `
        -AntigravityHome $antigravitySandbox `
        -SummaryOnly)
    if ($LASTEXITCODE -ne 0 -or (($agyHooksStatusOutput -join "`n") | ConvertFrom-Json).drift -ne 0) {
        throw 'Antigravity status should report InSync (drift = 0) with preserved unrelated hook entries.'
    }
    $repairedAgyHooks = Get-Content -LiteralPath $antigravityHooksPath -Raw | ConvertFrom-Json
    if ([int]$repairedAgyHooks.'session-ledger'.Stop[0].timeout -ne 5 -or
        $null -eq $repairedAgyHooks.PSObject.Properties['custom-lint'] -or
        [string]$repairedAgyHooks.'custom-lint'.PostToolUse[0].hooks[0].command -cne 'antigravity-custom-lint' -or
        @($repairedAgyHooks.'session-ledger'.PreInvocation | Where-Object { [string]$_.command -ceq 'antigravity-unrelated-pre-invocation' }).Count -ne 1 -or
        @($repairedAgyHooks.'session-ledger'.PreInvocation | Where-Object { [string]$_.command -match 'ManagedHookId "session-ledger-pre-invocation"' }).Count -ne 1) {
        throw 'Antigravity repair must restore managed hook fields while preserving unrelated hook groups and shared-event handlers.'
    }

    # Antigravity hook script drift must be detected and repaired cleanly.
    Add-Content -LiteralPath $antigravityHookScriptPath -Value "`n# deliberate test drift" -Encoding utf8
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'status.ps1') `
        -Target Antigravity `
        -AntigravityHome $antigravitySandbox `
        -SummaryOnly
    if ($LASTEXITCODE -ne 1) { throw 'Antigravity status should detect hook script drift.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'install.ps1') `
        -Target Antigravity `
        -AntigravityHome $antigravitySandbox `
        -AllowDirty `
        -AllowNonMain
    if ($LASTEXITCODE -ne 0) { throw 'Antigravity hook script repair installation failed.' }
    if (-not (Test-FilesEqual -Source (Join-Path $PSScriptRoot '..\hooks\shared\session-ledger\SessionLedger.Hook.ps1') -Target $antigravityHookScriptPath)) {
        throw 'Antigravity repair did not restore hooks/session-ledger/SessionLedger.Hook.ps1.'
    }

    # An unmanaged file under Antigravity bundle hooks/ must be detected as Extra drift.
    $strayAgyHook = Join-Path $antigravitySandbox 'plugins\agent-customizations\hooks\extra.ps1'
    Set-Content -LiteralPath $strayAgyHook -Value '# stray hook' -Encoding utf8
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'status.ps1') `
        -Target Antigravity `
        -AntigravityHome $antigravitySandbox `
        -SummaryOnly
    if ($LASTEXITCODE -ne 1) { throw 'Antigravity status should detect an extra file under hooks/ as Extra drift.' }
    Remove-Item -LiteralPath $strayAgyHook -Force
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'status.ps1') `
        -Target Antigravity `
        -AntigravityHome $antigravitySandbox `
        -SummaryOnly
    if ($LASTEXITCODE -ne 0) { throw 'Antigravity status should return InSync once the extra hooks/ file is removed.' }

    $antigravityManagedJobsDir = Join-Path $antigravitySandbox 'plugins\agent-customizations\skills\managed-jobs'
    $strayOpenAiYaml = Join-Path $antigravityManagedJobsDir 'agents\openai.yaml'
    $strayTestFile = Join-Path $antigravityManagedJobsDir 'tests\stray.ps1'
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $strayOpenAiYaml), (Split-Path -Parent $strayTestFile) -Force
    Set-Content -LiteralPath $strayOpenAiYaml -Value 'stray: true' -Encoding utf8
    Set-Content -LiteralPath $strayTestFile -Value '# stray test' -Encoding utf8
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'status.ps1') `
        -Target Antigravity `
        -AntigravityHome $antigravitySandbox `
        -SummaryOnly
    if ($LASTEXITCODE -ne 1) { throw 'Antigravity status should detect stray tests/ and foreign agents/ files as Extra drift.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'install.ps1') `
        -Target Antigravity `
        -AntigravityHome $antigravitySandbox `
        -AllowDirty `
        -AllowNonMain
    if ($LASTEXITCODE -ne 0) { throw 'Antigravity stray-file repair installation failed.' }
    if ((Test-Path -LiteralPath $strayOpenAiYaml) -or (Test-Path -LiteralPath $strayTestFile)) {
        throw 'Antigravity repair did not remove stray tests/ or foreign agents/ files.'
    }
    $afterSkillRepairAgyHooks = Get-Content -LiteralPath $antigravityHooksPath -Raw | ConvertFrom-Json
    if ($null -eq $afterSkillRepairAgyHooks.PSObject.Properties['custom-lint'] -or
        [string]$afterSkillRepairAgyHooks.'custom-lint'.PostToolUse[0].hooks[0].command -cne 'antigravity-custom-lint' -or
        @($afterSkillRepairAgyHooks.'session-ledger'.PreInvocation | Where-Object { [string]$_.command -ceq 'antigravity-unrelated-pre-invocation' }).Count -ne 1) {
        throw 'Antigravity skill drift repair must preserve unrelated hook groups and shared-event handlers in hooks.json.'
    }
    $generatedTypes = Join-Path $installedPlugin '.claude-plugin\types\claude-code'
    $null = New-Item -ItemType Directory -Path $generatedTypes -Force
    Set-Content -LiteralPath (Join-Path $generatedTypes 'index.d.ts') -Value 'export {}'
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'status.ps1') `
        -Target Claude `
        -ClaudeHome $claudeSandbox `
        -SummaryOnly
    if ($LASTEXITCODE -ne 0) { throw 'Type declarations Claude Code generates in a plugin must not count as drift.' }

    $installedModule = Join-Path $installedPlugin 'hooks\register.tsx'
    Add-Content -LiteralPath $installedModule -Value '// deliberate test drift'
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'status.ps1') `
        -Target Claude `
        -ClaudeHome $claudeSandbox `
        -SummaryOnly
    if ($LASTEXITCODE -ne 1) { throw 'Claude status should detect plugin drift.' }
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'install.ps1') `
        -Target Claude `
        -ClaudeHome $claudeSandbox `
        -AllowDirty `
        -AllowNonMain
    if ($LASTEXITCODE -ne 0) { throw 'Claude plugin repair installation failed.' }
    if (-not (Test-FilesEqual -Source (Join-Path $PSScriptRoot '..\plugins\claude\session-cost\hooks\register.tsx') -Target $installedModule)) {
        throw 'Claude plugin repair did not restore the reviewed module.'
    }

    Add-Content -LiteralPath (Join-Path $claudeSandbox 'CLAUDE.md') -Value "`n# deliberate test drift"
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'status.ps1') `
        -Target Claude `
        -ClaudeHome $claudeSandbox `
        -SummaryOnly
    if ($LASTEXITCODE -ne 1) { throw 'Claude status should return exit code 1 after deliberate drift.' }

    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'status.ps1') `
        -Target Codex `
        -CodexHome $codexSandbox `
        -SummaryOnly
    if ($LASTEXITCODE -ne 0) { throw 'Claude drift should not affect Codex status.' }

    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'status.ps1') `
        -Target Copilot `
        -CopilotHome $copilotSandbox `
        -SummaryOnly
    if ($LASTEXITCODE -ne 0) { throw 'Claude drift should not affect Copilot status.' }

    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'status.ps1') `
        -Target Antigravity `
        -AntigravityHome $antigravitySandbox `
        -SummaryOnly
    if ($LASTEXITCODE -ne 0) { throw 'Claude drift should not affect Antigravity status.' }

    Write-Host 'Deployment smoke test: OK'
} finally {
    if (Test-Path -LiteralPath $resolvedSandbox) {
        $confirmed = [IO.Path]::GetFullPath($resolvedSandbox)
        if (-not $confirmed.StartsWith($temporaryRoot, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to remove a path outside the system temporary directory: $confirmed"
        }
        Remove-Item -LiteralPath $confirmed -Recurse -Force
    }
}

exit 0
