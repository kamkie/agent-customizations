[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../scripts/AgentCustomization.Common.ps1')
$root = Join-Path ([IO.Path]::GetTempPath()) ('instruction-install-test-' + [guid]::NewGuid().ToString('N'))
$codexRoot = Join-Path $root 'codex'
$claudeRoot = Join-Path $root 'claude'
$copilotRoot = Join-Path $root 'copilot'
$antigravityRoot = Join-Path $root 'antigravity'
$codexFile = Join-Path $codexRoot 'AGENTS.md'
$claudeFile = Join-Path $claudeRoot 'CLAUDE.md'
$copilotFile = Join-Path $copilotRoot 'copilot-instructions.md'
$antigravityFile = Join-Path $antigravityRoot 'plugins/agent-customizations/rules/AGENTS.md'
$antigravityBundleFile = Join-Path $antigravityRoot 'plugins/agent-customizations/plugin.json'
$installer = Join-Path $PSScriptRoot '../scripts/install.ps1'
$assertions = 0
function Assert-True($condition, $message) {
    if (-not $condition) { throw $message }
    $script:assertions++
}
function Install-Expected($hashes, [string]$target = 'All', [switch]$Preview) {
    & $installer -Target $target -CodexHome $codexRoot -ClaudeHome $claudeRoot -CopilotHome $copilotRoot `
        -AntigravityHome $antigravityRoot -ExpectedInstructionHashes $hashes -AllowDirty -AllowNonMain -WhatIf:$Preview | Out-Null
}
try {
    Assert-True ((Get-CustomizationInstructionHash $codexFile) -eq 'missing') 'Missing file hash differs.'
    Install-Expected @{ codex = 'missing'; claude = 'missing'; copilot = 'missing'; antigravity = 'missing' } -Preview
    Assert-True (-not (Test-Path $root)) 'Preview wrote target state.'
    $nonFileHome = Join-Path $root 'nonfile'
    $null = New-Item -ItemType Directory -Path (Join-Path $nonFileHome 'AGENTS.md') -Force
    $statusOutput = @(& pwsh -NoProfile -File (Join-Path $PSScriptRoot '../scripts/status.ps1') -Target Codex -CodexHome $nonFileHome -SummaryOnly)
    Assert-True ($LASTEXITCODE -eq 1) 'A non-file instruction target should still report drift.'
    $report = ($statusOutput -join "`n") | ConvertFrom-Json
    Assert-True ($report.instructionHashErrors -eq 1) 'Unavailable hash was not counted independently of ordinary drift.'
    Assert-True ($null -eq $report.targets[0].instructionHash -and $report.targets[0].instructionHashError -like '*not a file*') 'Unavailable hash erased or misrepresented the status report.'
    $null = New-Item -ItemType Directory -Path $codexRoot, $claudeRoot, $copilotRoot, (Split-Path -Parent $antigravityFile) -Force
    # An upgrade must preserve an old prompt and the machine-local pointer until
    # the owner migrates config.toml. A fresh install must not introduce either.
    $legacyPrompt = Join-Path $codexRoot 'model-instructions-astra.md'
    $configPath = Join-Path $codexRoot 'config.toml'
    $legacyConfig = 'model_instructions_file = "model-instructions-astra.md"'
    [IO.File]::WriteAllText($legacyPrompt, 'Locally edited prompt')
    [IO.File]::WriteAllText($configPath, $legacyConfig)
    [IO.File]::WriteAllText($codexFile, 'Reviewed local codex rule')
    [IO.File]::WriteAllText($claudeFile, 'Reviewed local claude rule')
    [IO.File]::WriteAllText($copilotFile, 'Reviewed local copilot rule')
    [IO.File]::WriteAllText($antigravityFile, 'Reviewed local antigravity rule')
    [IO.File]::WriteAllText($antigravityBundleFile, '{"name":"agent-customizations","managedBy":"agent-customizations","drifted":true}')
    $staleBundleHash = Get-CustomizationInstructionHash $antigravityBundleFile
    $hashes = @{
        codex = Get-CustomizationInstructionHash $codexFile
        claude = Get-CustomizationInstructionHash $claudeFile
        copilot = Get-CustomizationInstructionHash $copilotFile
        antigravity = Get-CustomizationInstructionHash $antigravityFile
    }
    [IO.File]::AppendAllText($claudeFile, '. A concurrent new rule.')
    $changedClaude = [IO.File]::ReadAllText($claudeFile)
    $rejected = $false
    try { Install-Expected $hashes } catch { $rejected = $_.Exception.Message -like 'Live instructions changed since review*' }
    Assert-True $rejected 'Stale second target was accepted.'
    Assert-True ((Get-CustomizationInstructionHash $codexFile) -eq $hashes.codex) 'First target was changed before second target precondition.'
    Assert-True ([IO.File]::ReadAllText($claudeFile) -ceq $changedClaude) 'Concurrent instruction was overwritten.'
    Assert-True (-not (Test-Path (Join-Path $codexRoot 'customization-backups'))) 'Rejected precondition created installation artifacts.'
    $rejected = $false
    try { Install-Expected @{ codex = 'missing'; claude = Get-CustomizationInstructionHash $claudeFile; copilot = $hashes.copilot; antigravity = $hashes.antigravity } } catch { $rejected = $_.Exception.Message -like 'Live instructions changed since review*' }
    Assert-True $rejected 'Previously missing file appearing was not detected.'
    foreach ($bad in @(
        @{ codex = $hashes.codex },
        @{ codex = $hashes.codex; claude = 'invalid'; copilot = $hashes.copilot; antigravity = $hashes.antigravity },
        @{ codex = $hashes.codex; claude = $hashes.claude; copilot = $hashes.copilot; antigravity = $hashes.antigravity; typo = 'missing' }
    )) {
        $rejected = $false
        try { Install-Expected $bad } catch { $rejected = $_.Exception.Message -match 'ExpectedInstructionHashes|Invalid expected instruction hash' }
        Assert-True $rejected 'Incomplete or invalid precondition was accepted.'
    }
    # This fixture deliberately approves replacing all local rules; real use
    # must reconcile their meaning before taking this fresh snapshot.
    $hashes.claude = Get-CustomizationInstructionHash $claudeFile
    Install-Expected $hashes
    foreach ($entry in @(
        @{ name = 'codex'; home = $codexRoot; file = $codexFile },
        @{ name = 'claude'; home = $claudeRoot; file = $claudeFile },
        @{ name = 'copilot'; home = $copilotRoot; file = $copilotFile },
        @{ name = 'antigravity'; home = $antigravityRoot; file = $antigravityFile }
    )) {
        $expected = Get-CustomizationInstructionContent -Target (Get-CustomizationTarget -Name $entry.name)
        Assert-True ([IO.File]::ReadAllText($entry.file) -ceq $expected) "Matching snapshot did not install composed content for $($entry.name)."
        $backups = @(Get-ChildItem (Join-Path $entry.home 'customization-backups') -Recurse -File | Where-Object Name -eq (Split-Path $entry.file -Leaf))
        Assert-True ($backups.Count -eq 1) "Instruction backup missing for $($entry.name)."
        Assert-True ((Get-CustomizationInstructionHash $backups[0].FullName) -eq $hashes[$entry.name]) "Backup differs from accepted snapshot for $($entry.name)."
    }
    $installedBundle = Get-Content -LiteralPath $antigravityBundleFile -Raw | ConvertFrom-Json
    Assert-True ($installedBundle.name -ceq 'agent-customizations' -and
        $installedBundle.managedBy -ceq 'agent-customizations' -and
        $null -eq $installedBundle.PSObject.Properties['drifted']) 'Antigravity installation did not write canonical plugin.json with managedBy ownership.'
    $bundleBackups = @(Get-ChildItem (Join-Path $antigravityRoot 'customization-backups') -Recurse -File | Where-Object Name -eq 'plugin.json')
    Assert-True ($bundleBackups.Count -eq 1 -and (Get-CustomizationInstructionHash $bundleBackups[0].FullName) -eq $staleBundleHash) 'Antigravity plugin.json backup missing or mismatched.'

    $statusOutput = @(& pwsh -NoProfile -File (Join-Path $PSScriptRoot '../scripts/status.ps1') -Target All -CodexHome $codexRoot -ClaudeHome $claudeRoot -CopilotHome $copilotRoot -AntigravityHome $antigravityRoot -SummaryOnly)
    Assert-True ($LASTEXITCODE -eq 0) 'Matching installed instructions should pass status.'
    $report = ($statusOutput -join "`n") | ConvertFrom-Json
    Assert-True ($report.drift -eq 0) 'A leftover model prompt should not count as deployment drift.'
    Assert-True ([IO.File]::ReadAllText($legacyPrompt) -ceq 'Locally edited prompt') 'Installation changed the retired prompt.'
    Assert-True ([IO.File]::ReadAllText($configPath) -ceq $legacyConfig) 'Installation rewrote the local model selection.'
    $freshCodex = Join-Path $root 'codex-fresh'
    & $installer -Target Codex -CodexHome $freshCodex -ExpectedInstructionHashes @{ codex = 'missing' } -AllowDirty -AllowNonMain | Out-Null
    Assert-True (-not (Test-Path (Join-Path $freshCodex 'model-instructions-astra.md')) -and -not (Test-Path (Join-Path $freshCodex 'config.toml'))) 'Fresh installation introduced a model override.'
    $freshAntigravity = Join-Path $root 'antigravity-fresh'
    & $installer -Target Antigravity -AntigravityHome $freshAntigravity -ExpectedInstructionHashes @{ antigravity = 'missing' } -AllowDirty -AllowNonMain | Out-Null
    Assert-True (Test-Path -LiteralPath (Join-Path $freshAntigravity 'plugins/agent-customizations/rules/AGENTS.md') -PathType Leaf) 'Fresh Antigravity install did not create nested rules/AGENTS.md.'
    Assert-True (Test-Path -LiteralPath (Join-Path $freshAntigravity 'plugins/agent-customizations/plugin.json') -PathType Leaf) 'Fresh Antigravity install did not create plugin.json.'
    # A single target requires only its own key; another target stays untouched.
    $claudeBefore = Get-CustomizationInstructionHash $claudeFile
    $copilotBefore = Get-CustomizationInstructionHash $copilotFile
    $antigravityBefore = Get-CustomizationInstructionHash $antigravityFile
    Install-Expected @{ codex = Get-CustomizationInstructionHash $codexFile } -target Codex
    Assert-True ((Get-CustomizationInstructionHash $claudeFile) -eq $claudeBefore -and
        (Get-CustomizationInstructionHash $copilotFile) -eq $copilotBefore -and
        (Get-CustomizationInstructionHash $antigravityFile) -eq $antigravityBefore) 'Single-target install changed another target.'
    # A script-only hook update must not ask for re-trust; a changed definition must.
    function Install-CapturingWarnings($hashes) {
        $warnings = @()
        & $installer -Target All -CodexHome $codexRoot -ClaudeHome $claudeRoot -CopilotHome $copilotRoot -AntigravityHome $antigravityRoot `
            -ExpectedInstructionHashes $hashes `
            -AllowDirty -AllowNonMain -WarningVariable warnings | Out-Null
        return @($warnings | ForEach-Object { [string]$_ })
    }
    $currentHashes = @{
        codex = Get-CustomizationInstructionHash $codexFile
        claude = Get-CustomizationInstructionHash $claudeFile
        copilot = Get-CustomizationInstructionHash $copilotFile
        antigravity = Get-CustomizationInstructionHash $antigravityFile
    }
    $codexHookEntry = @((Get-CustomizationTarget -Name 'codex').hooks.entries)[0]
    $installedHookScript = Join-Path $codexRoot ([string]$codexHookEntry.script)
    Add-Content -LiteralPath $installedHookScript -Value '# script-only drift' -Encoding utf8
    $scriptOnlyWarnings = Install-CapturingWarnings $currentHashes
    Assert-True (-not ($scriptOnlyWarnings -match 'trust each definition')) 'A script-only hook update wrongly asked for Codex hook re-trust.'
    Assert-True (-not ($scriptOnlyWarnings -match 'captured hook snapshot')) 'A script-only hook update wrongly warned about the Claude hook snapshot.'
    $codexHooksPath = Join-Path $codexRoot ([string](Get-CustomizationTarget -Name 'codex').hooks.destination)
    $codexHooks = Get-Content -LiteralPath $codexHooksPath -Raw | ConvertFrom-Json
    $codexHooks.hooks.($codexHookEntry.event)[0].hooks[0].timeout = 99
    $codexHooks | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $codexHooksPath -Encoding utf8
    $definitionWarnings = Install-CapturingWarnings $currentHashes
    Assert-True ($definitionWarnings -match 'trust each definition') 'A changed Codex hook definition did not ask for re-trust.'
    # A first install into an existing Claude settings.json with unrelated settings
    # and no hooks property must report Missing, install, and keep those settings.
    $freshClaudeRoot = Join-Path $root 'claude-fresh'
    $null = New-Item -ItemType Directory -Path $freshClaudeRoot -Force
    $freshSettingsPath = Join-Path $freshClaudeRoot ([string](Get-CustomizationTarget -Name 'claude').hooks.destination)
    [ordered]@{ model = 'opus'; permissions = [ordered]@{ allow = @('Read') } } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $freshSettingsPath -Encoding utf8
    $freshStatus = @(Get-CustomizationStatus -TargetName 'claude' -HomePath $freshClaudeRoot | Where-Object Kind -eq 'Hook')
    Assert-True ($freshStatus.Count -gt 0 -and @($freshStatus | Where-Object RegistrationState -ne 'Missing').Count -eq 0) 'Settings without a hooks property should report every hook registration as Missing.'
    $freshWarnings = @()
    & $installer -Target Claude -ClaudeHome $freshClaudeRoot -ExpectedInstructionHashes @{ claude = 'missing' } `
        -AllowDirty -AllowNonMain -WarningVariable freshWarnings | Out-Null
    $freshSettings = Get-Content -LiteralPath $freshSettingsPath -Raw | ConvertFrom-Json
    Assert-True ($freshSettings.model -eq 'opus' -and @($freshSettings.permissions.allow) -contains 'Read') 'First install dropped unrelated settings.'
    Assert-True ($freshSettings.PSObject.Properties.Name -contains 'hooks') 'First install did not create the hooks property.'
    Assert-True (@($freshWarnings | ForEach-Object { [string]$_ }) -match 'captured hook snapshot') 'A first-time hook registration should warn that a new session is needed.'
    # An empty settings object has no properties at all; it must behave the same way.
    $emptyClaudeRoot = Join-Path $root 'claude-empty'
    $null = New-Item -ItemType Directory -Path $emptyClaudeRoot -Force
    $emptySettingsPath = Join-Path $emptyClaudeRoot ([string](Get-CustomizationTarget -Name 'claude').hooks.destination)
    Set-Content -LiteralPath $emptySettingsPath -Value '{}' -Encoding utf8
    $emptyStatus = @(Get-CustomizationStatus -TargetName 'claude' -HomePath $emptyClaudeRoot | Where-Object Kind -eq 'Hook')
    Assert-True ($emptyStatus.Count -gt 0 -and @($emptyStatus | Where-Object RegistrationState -ne 'Missing').Count -eq 0) 'An empty settings object should report every hook registration as Missing.'
    $emptyWarnings = @()
    & $installer -Target Claude -ClaudeHome $emptyClaudeRoot -ExpectedInstructionHashes @{ claude = 'missing' } `
        -AllowDirty -AllowNonMain -WarningVariable emptyWarnings | Out-Null
    $emptySettings = Get-Content -LiteralPath $emptySettingsPath -Raw | ConvertFrom-Json
    Assert-True ($null -ne $emptySettings.PSObject.Properties['hooks']) 'First install into an empty settings object did not create the hooks property.'
    Assert-True (@($emptyWarnings | ForEach-Object { [string]$_ }) -match 'captured hook snapshot') 'A first-time registration into an empty settings object should warn that a new session is needed.'

    # Sol-1: Unrecognized or shadowed Antigravity plugin bundles must fail preflight
    # before modifying any target or creating backups, and status.ps1 must report shadowing drift.
    $antigravityTarget = Get-CustomizationTarget -Name 'antigravity'
    $ownershipCases = @(
        @{
            Name = 'plugin.json without managedBy marker'
            Setup = {
                param($bundleDir)
                [IO.File]::WriteAllText((Join-Path $bundleDir 'plugin.json'), '{"name":"agent-customizations"}')
            }
            ExpectedPattern = 'not owned by agent-customizations'
        },
        @{
            Name = 'unexpected unmanaged mcp_config.json'
            Setup = {
                param($bundleDir)
                [IO.File]::WriteAllText((Join-Path $bundleDir 'plugin.json'), (Get-CustomizationPluginBundleContent -Target $antigravityTarget))
                [IO.File]::WriteAllText((Join-Path $bundleDir 'mcp_config.json'), '{"mcpServers":{}}')
            }
            ExpectedPattern = 'unexpected unmanaged top-level entry: mcp_config.json'
        },
        @{
            Name = 'shadowing .antigravity-plugin/plugin.json'
            Setup = {
                param($bundleDir)
                [IO.File]::WriteAllText((Join-Path $bundleDir 'plugin.json'), (Get-CustomizationPluginBundleContent -Target $antigravityTarget))
                $shadowDir = Join-Path $bundleDir '.antigravity-plugin'
                $null = New-Item -ItemType Directory -Path $shadowDir -Force
                [IO.File]::WriteAllText((Join-Path $shadowDir 'plugin.json'), '{"name":"shadow"}')
            }
            ExpectedPattern = 'shadowing manifest: \.antigravity-plugin/plugin\.json'
        }
    )
    $caseIndex = 0
    foreach ($case in $ownershipCases) {
        $caseIndex++
        $caseRoot = Join-Path $root "ownership-case-$caseIndex"
        $caseCodex = Join-Path $caseRoot 'codex'
        $caseClaude = Join-Path $caseRoot 'claude'
        $caseCopilot = Join-Path $caseRoot 'copilot'
        $caseAntigravity = Join-Path $caseRoot 'antigravity'
        $caseBundleDir = Join-Path $caseAntigravity 'plugins/agent-customizations'
        $null = New-Item -ItemType Directory -Path $caseCodex, $caseClaude, $caseCopilot, $caseBundleDir -Force
        [IO.File]::WriteAllText((Join-Path $caseCodex 'AGENTS.md'), 'Unmodified codex instruction')
        $codexBeforeHash = Get-CustomizationInstructionHash (Join-Path $caseCodex 'AGENTS.md')
        & $case.Setup $caseBundleDir

        Assert-True (-not (Test-CustomizationPluginBundleOwnership -Target $antigravityTarget -HomePath $caseAntigravity)) "Ownership check unexpectedly accepted $($case.Name)."

        $previewRejected = $false
        try {
            & $installer -Target All -CodexHome $caseCodex -ClaudeHome $caseClaude -CopilotHome $caseCopilot `
                -AntigravityHome $caseAntigravity -AllowDirty -AllowNonMain -WhatIf | Out-Null
        } catch {
            $previewRejected = $_.Exception.Message -match $case.ExpectedPattern
        }
        Assert-True $previewRejected "WhatIf preview did not reject $($case.Name)."

        $installRejected = $false
        try {
            & $installer -Target All -CodexHome $caseCodex -ClaudeHome $caseClaude -CopilotHome $caseCopilot `
                -AntigravityHome $caseAntigravity -AllowDirty -AllowNonMain | Out-Null
        } catch {
            $installRejected = $_.Exception.Message -match $case.ExpectedPattern
        }
        Assert-True $installRejected "Multi-target install did not reject $($case.Name)."
        Assert-True ((Get-CustomizationInstructionHash (Join-Path $caseCodex 'AGENTS.md')) -eq $codexBeforeHash) "Rejected $($case.Name) modified an earlier target."
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $caseCodex 'customization-backups')) -and
            -not (Test-Path -LiteralPath (Join-Path $caseClaude 'customization-backups')) -and
            -not (Test-Path -LiteralPath (Join-Path $caseCopilot 'customization-backups')) -and
            -not (Test-Path -LiteralPath (Join-Path $caseAntigravity 'customization-backups'))) "Rejected $($case.Name) created backup directories."
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $caseClaude 'CLAUDE.md')) -and
            -not (Test-Path -LiteralPath (Join-Path $caseCopilot 'copilot-instructions.md'))) "Rejected $($case.Name) wrote to other target homes."
    }

    # status.ps1 must report a shadowing .antigravity-plugin/plugin.json as drift on an otherwise in-sync bundle.
    $shadowHome = Join-Path $root 'antigravity-shadow-status'
    & $installer -Target Antigravity -AntigravityHome $shadowHome -AllowDirty -AllowNonMain | Out-Null
    $shadowManifestDir = Join-Path $shadowHome 'plugins/agent-customizations/.antigravity-plugin'
    $null = New-Item -ItemType Directory -Path $shadowManifestDir -Force
    [IO.File]::WriteAllText((Join-Path $shadowManifestDir 'plugin.json'), '{"name":"shadow"}')
    $shadowStatusOutput = @(& pwsh -NoProfile -File (Join-Path $PSScriptRoot '../scripts/status.ps1') -Target Antigravity -AntigravityHome $shadowHome -SummaryOnly)
    Assert-True ($LASTEXITCODE -eq 1) 'status.ps1 claimed InSync when a shadowing .antigravity-plugin/plugin.json existed.'
    $shadowReport = ($shadowStatusOutput -join "`n") | ConvertFrom-Json
    Assert-True ($shadowReport.drift -ge 1 -and $shadowReport.targets[0].extra -ge 1) 'status.ps1 did not count shadowing manifest as Extra drift.'

    # Sol-2: Antigravity bundle staging happens outside plugins/ and rolls back cleanly on failure.
    $rollbackHome = Join-Path $root 'antigravity-rollback'
    & $installer -Target Antigravity -AntigravityHome $rollbackHome -AllowDirty -AllowNonMain | Out-Null
    $rollbackBundleDir = Join-Path $rollbackHome 'plugins/agent-customizations'
    $rollbackPluginsDir = Join-Path $rollbackHome 'plugins'
    $priorSnapshot = [ordered]@{}
    foreach ($file in Get-ChildItem -LiteralPath $rollbackBundleDir -Recurse -File -Force | Sort-Object FullName) {
        $rel = [IO.Path]::GetRelativePath($rollbackBundleDir, $file.FullName).Replace('\', '/')
        $priorSnapshot[$rel] = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
    }
    Assert-True ($priorSnapshot.Count -gt 5) 'Prior installed Antigravity bundle snapshot was unexpectedly small.'

    function Assert-BundleUnchanged {
        param([string]$Scenario)
        $currentFiles = @(Get-ChildItem -LiteralPath $rollbackBundleDir -Recurse -File -Force | Sort-Object FullName)
        Assert-True ($currentFiles.Count -eq $priorSnapshot.Count) "Prior bundle file count changed after $Scenario."
        foreach ($file in $currentFiles) {
            $rel = [IO.Path]::GetRelativePath($rollbackBundleDir, $file.FullName).Replace('\', '/')
            Assert-True ($priorSnapshot.Contains($rel) -and (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -eq $priorSnapshot[$rel]) "Prior bundle file '$rel' changed after $Scenario."
        }
        $pluginsChildren = @(Get-ChildItem -LiteralPath $rollbackPluginsDir -Force | Select-Object -ExpandProperty Name)
        Assert-True ($pluginsChildren.Count -eq 1 -and $pluginsChildren[0] -ceq 'agent-customizations') "Partial or stray bundle entry left under plugins/ after ${Scenario}: $($pluginsChildren -join ', ')"
        $strayStaging = @(Get-ChildItem -LiteralPath $rollbackHome -Force | Where-Object { $_.Name -like '.plugin-bundle.install-*' })
        Assert-True ($strayStaging.Count -eq 0) "Staged bundle temp directory was not cleaned up after $Scenario."
    }

    # Case A: failure mid-staging (after plugin.json, rules/AGENTS.md, and first skill are staged).
    $midStageBackup = Join-Path $rollbackHome 'customization-backups/mid-stage-test'
    $midStageFailed = $false
    $script:skillCallCount = 0
    $script:originalGetSkillMap = (Get-Command Get-CustomizationSkillContentMap -CommandType Function).ScriptBlock
    try {
        & {
            function Get-CustomizationSkillContentMap {
                param([Parameter(Mandatory)][string]$SkillRoot, [Parameter(Mandatory)][string]$TargetName)
                $script:skillCallCount++
                if ($script:skillCallCount -eq 2) {
                    throw 'Simulated mid-staging skill failure'
                }
                & $script:originalGetSkillMap -SkillRoot $SkillRoot -TargetName $TargetName
            }
            Install-CustomizationPluginBundle -Target $antigravityTarget -TargetName 'antigravity' -HomePath $rollbackHome -BackupRoot $midStageBackup
        }
    } catch {
        $midStageFailed = $_.Exception.Message -like '*Simulated mid-staging skill failure*'
    }
    Assert-True $midStageFailed 'Simulated mid-staging failure did not abort Install-CustomizationPluginBundle.'
    Assert-BundleUnchanged -Scenario 'mid-staging failure'

    # Case B: failure during atomic swap after moving prior bundle to backup -> rollback must restore prior bundle.
    $swapFailBackup = Join-Path $rollbackHome 'customization-backups/swap-fail-test'
    $swapFailed = $false
    $script:moveCallCount = 0
    $script:observedStagingOutsidePlugins = $false
    try {
        & {
            function Move-Item {
                param([Parameter(Mandatory)][string]$LiteralPath, [Parameter(Mandatory)][string]$Destination, [switch]$Force)
                $script:moveCallCount++
                if ($script:moveCallCount -eq 2) {
                    $stagingParent = [IO.Path]::GetFullPath((Split-Path -Parent $LiteralPath))
                    $expectedHomeParent = [IO.Path]::GetFullPath($rollbackHome)
                    if ($stagingParent.Equals($expectedHomeParent, [StringComparison]::OrdinalIgnoreCase)) {
                        $script:observedStagingOutsidePlugins = $true
                    }
                    throw 'Simulated swap failure'
                }
                Microsoft.PowerShell.Management\Move-Item -LiteralPath $LiteralPath -Destination $Destination -Force:$Force
            }
            Install-CustomizationPluginBundle -Target $antigravityTarget -TargetName 'antigravity' -HomePath $rollbackHome -BackupRoot $swapFailBackup
        }
    } catch {
        $swapFailed = $_.Exception.Message -like '*Simulated swap failure*'
    }
    Assert-True $swapFailed 'Simulated swap failure did not abort Install-CustomizationPluginBundle.'
    Assert-True $script:observedStagingOutsidePlugins 'Bundle staging directory was not located directly under the target home outside plugins/.'
    Assert-BundleUnchanged -Scenario 'swap failure rollback'

    Write-Host "Instruction installation precondition tests: OK ($assertions assertions)"
} finally {
    $full = [IO.Path]::GetFullPath($root)
    $prefix = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    if (-not $full.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'Unsafe installation test cleanup path.' }
    if (Test-Path -LiteralPath $full) { Remove-Item -LiteralPath $full -Recurse -Force }
}
