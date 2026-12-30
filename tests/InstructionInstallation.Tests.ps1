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
    $freshCodexHooks = Get-Content -LiteralPath (Join-Path $freshCodex 'hooks.json') -Raw | ConvertFrom-Json
    $retiredHandlers = @($freshCodexHooks.hooks.PSObject.Properties | ForEach-Object { $_.Value } |
        ForEach-Object { $_.hooks } | Where-Object { $_.command -match 'ManagedHookId "(session-ledger|git-closeout)-' })
    Assert-True ($retiredHandlers.Count -eq 0) 'Fresh Codex install must not register retired session-ledger or Git closeout hooks.'
    $freshAntigravity = Join-Path $root 'antigravity-fresh'
    & $installer -Target Antigravity -AntigravityHome $freshAntigravity -ExpectedInstructionHashes @{ antigravity = 'missing' } -AllowDirty -AllowNonMain | Out-Null
    Assert-True (Test-Path -LiteralPath (Join-Path $freshAntigravity 'plugins/agent-customizations/rules/AGENTS.md') -PathType Leaf) 'Fresh Antigravity install did not create nested rules/AGENTS.md.'
    Assert-True (Test-Path -LiteralPath (Join-Path $freshAntigravity 'plugins/agent-customizations/plugin.json') -PathType Leaf) 'Fresh Antigravity install did not create plugin.json.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $freshAntigravity 'plugins/agent-customizations/hooks.json')) -and
        -not (Test-Path -LiteralPath (Join-Path $freshAntigravity 'plugins/agent-customizations/hooks'))) 'Fresh Antigravity install must not create hooks.json or hooks/ when no active hooks are declared.'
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
    Assert-True (@($freshSettings.hooks.Stop | ForEach-Object { $_.hooks } | Where-Object { $_.command -match 'ManagedHookId "session-ledger-' }).Count -eq 0) 'First Claude install must not register retired session-ledger hooks.'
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
    Assert-True ($priorSnapshot.Contains('plugin.json') -and $priorSnapshot.Contains('rules/AGENTS.md')) 'Prior installed Antigravity bundle snapshot is missing plugin.json or rules/AGENTS.md.'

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

    # Sol-R2-3 & Opus-R2-1: Unowned files/directories inside bundle rules/ and skills/
    # must be reported as Extra by status.ps1 AND rejected by install.ps1 before any write.
    $subOwnershipCases = @(
        @{
            Name = 'unowned rule file rules/extra.md'
            RelInsideBundle = 'rules/extra.md'
            Content = '# Local extra rule'
            ExpectedPattern = 'unexpected unmanaged entry under ''rules'': rules/extra\.md'
        },
        @{
            Name = 'unowned skill directory skills/local-skill/SKILL.md'
            RelInsideBundle = 'skills/local-skill/SKILL.md'
            Content = "---`nname: local-skill`ndescription: Local skill.`n---`n`n# Local`n"
            ExpectedPattern = 'unexpected unmanaged entry under ''skills'': skills/local-skill'
        },
        @{
            Name = 'unowned hook file hooks/extra.ps1'
            RelInsideBundle = 'hooks/extra.ps1'
            Content = '# Local extra hook'
            ExpectedPattern = 'unexpected unmanaged entry under ''hooks'': hooks/extra\.ps1'
        },
        @{
            Name = 'unowned nested hook file hooks/session-ledger/extra.ps1'
            RelInsideBundle = 'hooks/session-ledger/extra.ps1'
            Content = '# Local extra nested hook'
            ExpectedPattern = 'unexpected unmanaged entry under ''hooks'': hooks/session-ledger/extra\.ps1'
        }
    )
    $subCaseIndex = 0
    foreach ($subCase in $subOwnershipCases) {
        $subCaseIndex++
        $subRoot = Join-Path $root "sub-ownership-case-$subCaseIndex"
        $subCodex = Join-Path $subRoot 'codex'
        $subClaude = Join-Path $subRoot 'claude'
        $subCopilot = Join-Path $subRoot 'copilot'
        $subAntigravity = Join-Path $subRoot 'antigravity'
        $null = New-Item -ItemType Directory -Path $subCodex, $subClaude, $subCopilot -Force
        [IO.File]::WriteAllText((Join-Path $subCodex 'AGENTS.md'), 'Unmodified codex instruction')
        $subCodexBeforeHash = Get-CustomizationInstructionHash (Join-Path $subCodex 'AGENTS.md')

        & $installer -Target Antigravity -AntigravityHome $subAntigravity -AllowDirty -AllowNonMain | Out-Null
        $subAntigravityBackupDir = Join-Path $subAntigravity 'customization-backups'
        if (Test-Path -LiteralPath $subAntigravityBackupDir) {
            Remove-Item -LiteralPath $subAntigravityBackupDir -Recurse -Force
        }

        $unownedPath = Join-Path (Join-Path $subAntigravity 'plugins/agent-customizations') $subCase.RelInsideBundle
        $null = New-Item -ItemType Directory -Path (Split-Path -Parent $unownedPath) -Force
        [IO.File]::WriteAllText($unownedPath, $subCase.Content)

        $subStatusOutput = @(& pwsh -NoProfile -File (Join-Path $PSScriptRoot '../scripts/status.ps1') -Target Antigravity -AntigravityHome $subAntigravity -SummaryOnly)
        Assert-True ($LASTEXITCODE -eq 1) "status.ps1 claimed InSync for $($subCase.Name)."
        $subReport = ($subStatusOutput -join "`n") | ConvertFrom-Json
        Assert-True ($subReport.drift -ge 1 -and $subReport.targets[0].extra -ge 1) "status.ps1 did not report Extra drift for $($subCase.Name)."

        $detailedStatus = @(Get-CustomizationStatus -TargetName 'antigravity' -HomePath $subAntigravity)
        $expectedRelPath = ('plugins/agent-customizations/' + $subCase.RelInsideBundle).Replace('\', '/')
        $matchingExtra = @($detailedStatus | Where-Object { $_.State -eq 'Extra' -and $_.RelativePath -eq $expectedRelPath })
        Assert-True ($matchingExtra.Count -eq 1) "Get-CustomizationStatus did not report '$expectedRelPath' as Extra."

        $subInstallRejected = $false
        try {
            & $installer -Target All -CodexHome $subCodex -ClaudeHome $subClaude -CopilotHome $subCopilot `
                -AntigravityHome $subAntigravity -AllowDirty -AllowNonMain | Out-Null
        } catch {
            $subInstallRejected = $_.Exception.Message -match $subCase.ExpectedPattern
        }
        Assert-True $subInstallRejected "install.ps1 did not reject $($subCase.Name)."
        Assert-True ((Get-CustomizationInstructionHash (Join-Path $subCodex 'AGENTS.md')) -eq $subCodexBeforeHash) "Rejected $($subCase.Name) modified an earlier target."
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $subCodex 'customization-backups')) -and
            -not (Test-Path -LiteralPath (Join-Path $subClaude 'customization-backups')) -and
            -not (Test-Path -LiteralPath (Join-Path $subCopilot 'customization-backups')) -and
            -not (Test-Path -LiteralPath $subAntigravityBackupDir)) "Rejected $($subCase.Name) created backup directories."
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $subClaude 'CLAUDE.md')) -and
            -not (Test-Path -LiteralPath (Join-Path $subCopilot 'copilot-instructions.md'))) "Rejected $($subCase.Name) wrote to other target homes."
        Assert-True ([IO.File]::ReadAllText($unownedPath) -ceq $subCase.Content) "Rejected $($subCase.Name) altered or removed the unowned file."
    }

    # Case B: failure during atomic swap after moving prior bundle to backup -> rollback must restore prior bundle.
    $swapFailBackup = Join-Path $rollbackHome 'customization-backups/swap-fail-test'
    $swapFailed = $false
    $script:moveCallCount = 0
    $script:observedStagingOutsidePlugins = $false
    try {
        & {
            function Move-CustomizationDirectoryExact {
                param([Parameter(Mandatory)][string]$SourcePath, [Parameter(Mandatory)][string]$DestinationPath)
                $script:moveCallCount++
                if ($script:moveCallCount -eq 2) {
                    $stagingParent = [IO.Path]::GetFullPath((Split-Path -Parent $SourcePath))
                    $expectedHomeParent = [IO.Path]::GetFullPath($rollbackHome)
                    if ($stagingParent.Equals($expectedHomeParent, [StringComparison]::OrdinalIgnoreCase)) {
                        $script:observedStagingOutsidePlugins = $true
                    }
                    throw 'Simulated swap failure'
                }
                [IO.Directory]::Move($SourcePath, $DestinationPath)
            }
            Install-CustomizationPluginBundle -Target $antigravityTarget -TargetName 'antigravity' -HomePath $rollbackHome -BackupRoot $swapFailBackup
        }
    } catch {
        $swapFailed = $_.Exception.Message -like '*Simulated swap failure*'
    }
    Assert-True $swapFailed 'Simulated swap failure did not abort Install-CustomizationPluginBundle.'
    Assert-True $script:observedStagingOutsidePlugins 'Bundle staging directory was not located directly under the target home outside plugins/.'
    Assert-BundleUnchanged -Scenario 'swap failure rollback'

    # Case C (Sol-R2-1): publication fails AND staging cleanup ALSO fails due to a locked file inside staging.
    # Rollback must still restore the previous live bundle and must not mask the original error.
    $lockedCleanupBackup = Join-Path $rollbackHome 'customization-backups/locked-cleanup-test'
    $lockedCleanupError = ''
    $script:moveCallCount = 0
    $script:lockedStagingStream = $null
    $script:lockedStagingDir = $null
    try {
        try {
            & {
                function Move-CustomizationDirectoryExact {
                    param([Parameter(Mandatory)][string]$SourcePath, [Parameter(Mandatory)][string]$DestinationPath)
                    $script:moveCallCount++
                    if ($script:moveCallCount -eq 2) {
                        $script:lockedStagingDir = $SourcePath
                        $lockedFile = Join-Path $SourcePath 'plugin.json'
                        $script:lockedStagingStream = [IO.File]::Open($lockedFile, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                        throw 'Simulated swap failure with locked staging'
                    }
                    [IO.Directory]::Move($SourcePath, $DestinationPath)
                }
                Install-CustomizationPluginBundle -Target $antigravityTarget -TargetName 'antigravity' -HomePath $rollbackHome -BackupRoot $lockedCleanupBackup
            }
        } catch {
            $lockedCleanupError = $_.Exception.Message
        }

        Assert-True ($lockedCleanupError -like '*Simulated swap failure with locked staging*') "Original swap error was masked when staging cleanup failed: $lockedCleanupError"
        Assert-True ($lockedCleanupError -like '*Recovery errors:*Failed to remove staged plugin bundle*') "Staging cleanup recovery error was not appended separately: $lockedCleanupError"

        $restoredFiles = @(Get-ChildItem -LiteralPath $rollbackBundleDir -Recurse -File -Force | Sort-Object FullName)
        Assert-True ($restoredFiles.Count -eq $priorSnapshot.Count) 'Previous live bundle file count was not restored when staging cleanup failed.'
        foreach ($file in $restoredFiles) {
            $rel = [IO.Path]::GetRelativePath($rollbackBundleDir, $file.FullName).Replace('\', '/')
            Assert-True ($priorSnapshot.Contains($rel) -and (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -eq $priorSnapshot[$rel]) "Previous live bundle file '$rel' was not restored when staging cleanup failed."
        }
        $pluginsChildren = @(Get-ChildItem -LiteralPath $rollbackPluginsDir -Force | Select-Object -ExpandProperty Name)
        Assert-True ($pluginsChildren.Count -eq 1 -and $pluginsChildren[0] -ceq 'agent-customizations') 'Unexpected entry under plugins/ after locked-staging rollback.'
    } finally {
        if ($null -ne $script:lockedStagingStream) {
            $script:lockedStagingStream.Dispose()
            $script:lockedStagingStream = $null
        }
        if (-not [string]::IsNullOrWhiteSpace($script:lockedStagingDir) -and (Test-Path -LiteralPath $script:lockedStagingDir)) {
            Remove-Item -LiteralPath $script:lockedStagingDir -Recurse -Force
        }
    }

    # Case D (Sol-R2-2): exact-path swap fails cleanly without nesting staging if destination already exists.
    $collisionHome = Join-Path $root 'antigravity-collision'
    & $installer -Target Antigravity -AntigravityHome $collisionHome -AllowDirty -AllowNonMain | Out-Null
    $collisionBundleDir = Join-Path $collisionHome 'plugins/agent-customizations'
    $collisionBackup = Join-Path $collisionHome 'customization-backups/collision-test'
    $collisionFailed = $false
    $collisionError = ''
    $script:moveCallCount = 0
    try {
        & {
            function Move-CustomizationDirectoryExact {
                param([Parameter(Mandatory)][string]$SourcePath, [Parameter(Mandatory)][string]$DestinationPath)
                $script:moveCallCount++
                if ($script:moveCallCount -eq 2) {
                    $null = New-Item -ItemType Directory -Path $DestinationPath -Force
                    [IO.File]::WriteAllText((Join-Path $DestinationPath 'competing.txt'), 'concurrent bundle')
                }
                [IO.Directory]::Move($SourcePath, $DestinationPath)
            }
            Install-CustomizationPluginBundle -Target $antigravityTarget -TargetName 'antigravity' -HomePath $collisionHome -BackupRoot $collisionBackup
        }
    } catch {
        $collisionFailed = $true
        $collisionError = $_.Exception.Message
    }
    Assert-True $collisionFailed 'Exact-path swap did not fail when destination already existed.'
    $collisionBackupBundleDir = Join-Path $collisionBackup 'plugins/agent-customizations'
    Assert-True ($collisionError -like "*Rollback conflict*" -and $collisionError -like "*$collisionBundleDir*" -and $collisionError -like "*$collisionBackupBundleDir*") "Collision error did not report both live and backup paths: $collisionError"
    Assert-True (Test-Path -LiteralPath (Join-Path $collisionBackupBundleDir 'plugin.json') -PathType Leaf) 'Prior plugin bundle manifest was not preserved at reported backup path.'
    Assert-True (Test-Path -LiteralPath (Join-Path $collisionBackupBundleDir 'rules/AGENTS.md') -PathType Leaf) 'Prior plugin bundle instructions were not preserved at reported backup path.'
    $nestedStaging = @(Get-ChildItem -LiteralPath $collisionBundleDir -Force | Where-Object { $_.Name -like '.plugin-bundle.install-*' })
    Assert-True ($nestedStaging.Count -eq 0) 'Exact-path swap nested staging inside an existing destination directory.'
    Assert-True ([IO.File]::ReadAllText((Join-Path $collisionBundleDir 'competing.txt')) -ceq 'concurrent bundle') 'Existing destination was modified when exact-path swap failed.'
    $strayCollisionStaging = @(Get-ChildItem -LiteralPath $collisionHome -Force | Where-Object { $_.Name -like '.plugin-bundle.install-*' })
    Assert-True ($strayCollisionStaging.Count -eq 0) 'Staging directory was not cleaned up after exact-path collision failure.'

    # Case E (Sol-R2-2): exclusive lock on .customization-install.lock blocks overlapping install cleanly,
    # and rapid sequential installs get unique backup directories without leaving a lock file behind.
    $lockHome = Join-Path $root 'antigravity-lock'
    & $installer -Target Antigravity -AntigravityHome $lockHome -AllowDirty -AllowNonMain | Out-Null
    $lockRuleFile = Join-Path $lockHome 'plugins/agent-customizations/rules/AGENTS.md'
    $lockPath = Join-Path $lockHome '.customization-install.lock'
    Assert-True (-not (Test-Path -LiteralPath $lockPath)) 'Install left behind .customization-install.lock after completion.'
    [IO.File]::WriteAllText($lockRuleFile, 'Drifted rule while locked')
    $backupsBeforeLock = @(Get-ChildItem -LiteralPath (Join-Path $lockHome 'customization-backups') -Directory -Force | Select-Object -ExpandProperty Name)
    $lockHeldError = ''
    $externalLock = [IO.File]::Open($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    try {
        try {
            & $installer -Target Antigravity -AntigravityHome $lockHome -AllowDirty -AllowNonMain | Out-Null
        } catch {
            $lockHeldError = $_.Exception.Message
        }
        Assert-True ($lockHeldError -like '*Another customization install is already in progress*') "Held install lock did not reject overlapping install cleanly: $lockHeldError"
        Assert-True ([IO.File]::ReadAllText($lockRuleFile) -ceq 'Drifted rule while locked') 'Blocked install modified target instructions while lock was held.'
        $backupsWhileLocked = @(Get-ChildItem -LiteralPath (Join-Path $lockHome 'customization-backups') -Directory -Force | Select-Object -ExpandProperty Name)
        Assert-True ($backupsWhileLocked.Count -eq $backupsBeforeLock.Count) 'Blocked install created a backup directory while lock was held.'
        $nestedWhileLocked = @(Get-ChildItem -LiteralPath (Join-Path $lockHome 'plugins/agent-customizations') -Force | Where-Object { $_.Name -like '.plugin-bundle.install-*' })
        Assert-True ($nestedWhileLocked.Count -eq 0) 'Blocked install nested staging inside bundle destination.'
        Assert-True (Test-Path -LiteralPath $lockPath -PathType Leaf) 'Blocked install removed another process''s lock file.'
    } finally {
        $externalLock.Dispose()
    }

    & $installer -Target Antigravity -AntigravityHome $lockHome -AllowDirty -AllowNonMain | Out-Null
    Assert-True (-not (Test-Path -LiteralPath $lockPath)) 'Install did not remove .customization-install.lock after releasing lock.'
    [IO.File]::WriteAllText($lockRuleFile, 'Second rapid drift')
    & $installer -Target Antigravity -AntigravityHome $lockHome -AllowDirty -AllowNonMain | Out-Null
    $allLockBackups = @(Get-ChildItem -LiteralPath (Join-Path $lockHome 'customization-backups') -Directory -Force | Select-Object -ExpandProperty Name)
    Assert-True ($allLockBackups.Count -eq 3) "Expected 3 unique backup directories across 3 installs, found $($allLockBackups.Count): $($allLockBackups -join ', ')"
    foreach ($backupName in $allLockBackups) {
        Assert-True ($backupName -cmatch '^\d{8}-\d{6}-[0-9a-f]{8}$') "Backup directory '$backupName' does not match unique timestamp-guid format."
    }

    # Case F: Antigravity hook merge and shape validation (unit tests on Update-CustomizationHookFile /
    # Get-CustomizationHookState / Test-AntigravityEventArrayShape) plus retired session-ledger upgrade cleanup
    # across Codex, Claude, Copilot, and Antigravity (preserving unrelated entries and refusing unowned user hooks).
    Assert-True (Test-AntigravityEventArrayShape -EventName 'PreInvocation' -EventValue @([ordered]@{ type = 'command'; command = 'echo ok'; timeout = 5 })) 'Valid flat PreInvocation array should pass shape validation.'
    Assert-True (-not (Test-AntigravityEventArrayShape -EventName 'PreInvocation' -EventValue @(
        [ordered]@{ type = 'command'; command = 'echo ok'; timeout = 5 },
        [ordered]@{ matcher = '^Bash$'; hooks = @([ordered]@{ type = 'command'; command = 'echo bad'; timeout = 5 }) }
    ))) 'Mixed flat + grouped PreInvocation array must fail shape validation.'
    Assert-True (Test-AntigravityEventArrayShape -EventName 'PreToolUse' -EventValue @(
        [ordered]@{ matcher = '^Bash$'; hooks = @([ordered]@{ type = 'command'; command = 'echo ok'; timeout = 5 }) }
    )) 'Valid grouped PreToolUse array should pass shape validation.'
    Assert-True (-not (Test-AntigravityEventArrayShape -EventName 'PreToolUse' -EventValue @(
        [ordered]@{ type = 'command'; command = 'echo flat-in-grouped'; timeout = 5 }
    ))) 'Flat handler inside grouped PreToolUse array must fail shape validation.'

    $syntheticAgyHome = Join-Path $root 'antigravity-synthetic-hooks'
    $syntheticAgyBundle = Join-Path $syntheticAgyHome 'plugins/agent-customizations'
    $syntheticAgyHooksFile = Join-Path $syntheticAgyBundle 'hooks.json'
    $null = New-Item -ItemType Directory -Path $syntheticAgyBundle -Force
    $syntheticEntries = @(
        [pscustomobject]@{
            id = 'synthetic-pre'
            hookName = 'synthetic-hook'
            event = 'PreInvocation'
            script = 'plugins/agent-customizations/hooks/synthetic/Hook.ps1'
            timeout = 5
        },
        [pscustomobject]@{
            id = 'synthetic-stop'
            hookName = 'synthetic-hook'
            event = 'Stop'
            script = 'plugins/agent-customizations/hooks/synthetic/Hook.ps1'
            timeout = 5
        }
    )
    [IO.File]::WriteAllText($syntheticAgyHooksFile, ([ordered]@{
        'custom-lint' = [ordered]@{
            PostToolUse = @(
                [ordered]@{
                    matcher = '^Bash$'
                    hooks = @([ordered]@{ type = 'command'; command = 'custom-lint-check'; timeout = 8 })
                }
            )
        }
        'synthetic-hook' = [ordered]@{
            PreInvocation = @([ordered]@{ type = 'command'; command = 'custom-pre-invocation-check'; timeout = 4 })
        }
    } | ConvertTo-Json -Depth 10), [Text.UTF8Encoding]::new($false))
    Update-CustomizationHookFile -HooksPath $syntheticAgyHooksFile -Entries $syntheticEntries -HomePath $syntheticAgyHome -Format 'antigravity' -BundleRootRelative 'plugins/agent-customizations'
    Assert-True ((Get-CustomizationHookState -HooksPath $syntheticAgyHooksFile -Entry $syntheticEntries[0] -HomePath $syntheticAgyHome -Format 'antigravity' -BundleRootRelative 'plugins/agent-customizations') -ceq 'InSync') 'Antigravity hook merge did not reach InSync for PreInvocation.'
    Assert-True ((Get-CustomizationHookState -HooksPath $syntheticAgyHooksFile -Entry $syntheticEntries[1] -HomePath $syntheticAgyHome -Format 'antigravity' -BundleRootRelative 'plugins/agent-customizations') -ceq 'InSync') 'Antigravity hook merge did not reach InSync for Stop.'
    $parsedSyn = Get-Content -LiteralPath $syntheticAgyHooksFile -Raw | ConvertFrom-Json
    Assert-True ($null -ne $parsedSyn.PSObject.Properties['custom-lint'] -and @($parsedSyn.'synthetic-hook'.PreInvocation).Count -eq 2) 'Antigravity hook merge dropped unrelated group or shared-event handler.'

    # Case-variant key ('Command' vs 'command') must be rejected consistently by Get-CustomizationHookState and Update-CustomizationHookFile.
    $caseVariantDoc = Get-Content -LiteralPath $syntheticAgyHooksFile -Raw | ConvertFrom-Json -AsHashtable
    $caseVariantDoc['synthetic-hook']['PreInvocation'] = @(
        $caseVariantDoc['synthetic-hook']['PreInvocation'][0],
        [ordered]@{ type = 'command'; Command = 'echo case-variant-key'; timeout = 5 }
    )
    [IO.File]::WriteAllText($syntheticAgyHooksFile, (($caseVariantDoc | ConvertTo-Json -Depth 10).Replace("`r`n", "`n").TrimEnd([char[]]"`r`n") + "`n"), [Text.UTF8Encoding]::new($false))
    Assert-True ((Get-CustomizationHookState -HooksPath $syntheticAgyHooksFile -Entry $syntheticEntries[0] -HomePath $syntheticAgyHome -Format 'antigravity' -BundleRootRelative 'plugins/agent-customizations') -ceq 'Different') 'Get-CustomizationHookState must report Different for case-variant Command key.'
    $caseVariantErr = ''
    try {
        Update-CustomizationHookFile -HooksPath $syntheticAgyHooksFile -Entries $syntheticEntries -HomePath $syntheticAgyHome -Format 'antigravity' -BundleRootRelative 'plugins/agent-customizations'
    } catch {
        $caseVariantErr = $_.Exception.Message
    }
    Assert-True ($caseVariantErr -match 'synthetic-hook\.PreInvocation' -and $caseVariantErr -match 'invalid entry') "Update-CustomizationHookFile must reject case-variant Command key: $caseVariantErr"

    # Retired skill and hook cleanup: existing Codex, Claude, Copilot, and Antigravity homes upgrade cleanly,
    # while an Antigravity hooks.json containing an unrelated user hook group is safely rejected.
    $retireCodex = Join-Path $root 'retire-codex'
    $retireClaude = Join-Path $root 'retire-claude'
    $retireCopilot = Join-Path $root 'retire-copilot'
    $retireAgy = Join-Path $root 'retire-antigravity'
    & $installer -Target All -CodexHome $retireCodex -ClaudeHome $retireClaude -CopilotHome $retireCopilot -AntigravityHome $retireAgy -AllowDirty -AllowNonMain | Out-Null

    $retireAgyBundle = Join-Path $retireAgy 'plugins/agent-customizations'
    $retiredSkills = @('session-ledger', 'claude-runner', 'codex-app-review')
    $skillHomes = @($retireCodex, $retireClaude, $retireCopilot, $retireAgyBundle)
    foreach ($homeDir in $skillHomes) {
        foreach ($name in $retiredSkills) {
            $retiredSkillDir = Join-Path $homeDir "skills/$name"
            $null = New-Item -ItemType Directory -Path $retiredSkillDir -Force
            [IO.File]::WriteAllText((Join-Path $retiredSkillDir 'SKILL.md'), '# retired skill')
        }
    }
    # Antigravity owns the entire plugin bundle. Personal skills live outside it.
    $personalSkills = foreach ($homeDir in @($retireCodex, $retireClaude, $retireCopilot, $retireAgy)) {
        $personal = Join-Path $homeDir 'skills/user-skill'
        $null = New-Item -ItemType Directory -Path $personal -Force
        $file = Join-Path $personal 'SKILL.md'
        [IO.File]::WriteAllText($file, '# personal skill')
        $file
    }
    foreach ($pair in @(
        @{ Home = $retireCodex; Dest = 'hooks.json'; Format = 'codex' },
        @{ Home = $retireClaude; Dest = 'settings.json'; Format = 'claude' }
    )) {
        $scriptDir = Join-Path $pair.Home 'hooks/session-ledger'
        $null = New-Item -ItemType Directory -Path $scriptDir -Force
        $scriptFile = Join-Path $scriptDir 'SessionLedger.Hook.ps1'
        [IO.File]::WriteAllText($scriptFile, '# retired hook', [Text.UTF8Encoding]::new($false))
        $hooksFile = Join-Path $pair.Home $pair.Dest
        $doc = Get-Content -LiteralPath $hooksFile -Raw | ConvertFrom-Json -AsHashtable
        if (-not $doc['hooks'].Contains('UserPromptSubmit')) { $doc['hooks']['UserPromptSubmit'] = @() }
        $doc['hooks']['UserPromptSubmit'] = @($doc['hooks']['UserPromptSubmit']) + @(
            [ordered]@{ hooks = @([ordered]@{ type = 'command'; command = 'keep-unrelated-prompt'; timeout = 5 }) },
            [ordered]@{ hooks = @([ordered]@{ type = 'command'; command = ('pwsh -NoProfile -ExecutionPolicy Bypass -File "' + $scriptFile + '" -ManagedHookId "session-ledger-prompt"'); timeout = 5 }) }
        )
        $doc['hooks']['Stop'] = @($doc['hooks']['Stop']) + @(
            [ordered]@{ hooks = @([ordered]@{ type = 'command'; command = ('pwsh -NoProfile -ExecutionPolicy Bypass -File "' + $scriptFile + '" -ManagedHookId "session-ledger-stop"'); timeout = 5 }) }
        )
        [IO.File]::WriteAllText($hooksFile, ($doc | ConvertTo-Json -Depth 20), [Text.UTF8Encoding]::new($false))
    }
    $null = New-Item -ItemType Directory -Path (Join-Path $retireAgyBundle 'hooks/session-ledger') -Force
    [IO.File]::WriteAllText((Join-Path $retireAgyBundle 'hooks/session-ledger/SessionLedger.Hook.ps1'), '# retired agy hook', [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $retireAgyBundle 'hooks.json'), ([ordered]@{
        'session-ledger' = [ordered]@{
            PreInvocation = @([ordered]@{ type = 'command'; command = 'pwsh -NoProfile -ExecutionPolicy Bypass -File "./hooks/session-ledger/SessionLedger.Hook.ps1" -ManagedHookId "session-ledger-pre-invocation"'; timeout = 5 })
            Stop = @([ordered]@{ type = 'command'; command = 'pwsh -NoProfile -ExecutionPolicy Bypass -File "./hooks/session-ledger/SessionLedger.Hook.ps1" -ManagedHookId "session-ledger-stop"'; timeout = 5 })
        }
    } | ConvertTo-Json -Depth 10), [Text.UTF8Encoding]::new($false))

    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '../scripts/status.ps1') -Target All -CodexHome $retireCodex -ClaudeHome $retireClaude -CopilotHome $retireCopilot -AntigravityHome $retireAgy -SummaryOnly | Out-Null
    Assert-True ($LASTEXITCODE -eq 1) 'status.ps1 must detect retired artifacts as Extra drift across all targets.'

    $retireWarnings = @()
    & $installer -Target All -CodexHome $retireCodex -ClaudeHome $retireClaude -CopilotHome $retireCopilot -AntigravityHome $retireAgy -AllowDirty -AllowNonMain -WarningVariable retireWarnings | Out-Null
    $retireWarnText = @($retireWarnings | ForEach-Object { [string]$_ })
    Assert-True ($retireWarnText -match 'trust each definition' -and $retireWarnText -match 'captured hook snapshot') 'Removing retired hook registrations must emit Codex and Claude hook-change warnings.'
    Assert-True ($retireWarnText -match 'restart any already-running Codex sessions' -and
        $retireWarnText -match 'restart any already-running Claude Code sessions' -and
        $retireWarnText -match 'restart any already-running Antigravity sessions') 'Removing retired hooks must warn to restart already-running sessions for each affected target.'
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '../scripts/status.ps1') -Target All -CodexHome $retireCodex -ClaudeHome $retireClaude -CopilotHome $retireCopilot -AntigravityHome $retireAgy -SummaryOnly | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) 'status.ps1 must report InSync after retired skill and hook cleanup.'
    foreach ($homeDir in $skillHomes) {
        foreach ($name in $retiredSkills) {
            Assert-True (-not (Test-Path -LiteralPath (Join-Path $homeDir "skills/$name"))) "Retired skill $name remains in $homeDir."
        }
        $delegate = Join-Path $homeDir 'skills/agent-delegation/scripts/delegate.mjs'
        $plan = & node $delegate plan --model opus --cwd $homeDir --allow-missing-binary | ConvertFrom-Json
        Assert-True ($LASTEXITCODE -eq 0 -and $plan.transport -eq 'claude' -and $plan.access -eq 'auto') "Missing delegation runtime in $homeDir."
    }
    foreach ($file in $personalSkills) {
        Assert-True ([IO.File]::ReadAllText($file) -ceq '# personal skill') "Retired skill cleanup changed $file."
    }
    foreach ($homeDir in @($retireCodex, $retireClaude)) {
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $homeDir 'hooks/session-ledger'))) "install.ps1 did not remove retired hook directory in $homeDir."
    }
    $cleanClaudeSettings = Get-Content -LiteralPath (Join-Path $retireClaude 'settings.json') -Raw | ConvertFrom-Json
    Assert-True (@($cleanClaudeSettings.hooks.UserPromptSubmit | ForEach-Object { $_.hooks } | Where-Object { $_.command -ceq 'keep-unrelated-prompt' }).Count -eq 1) 'Retired hook cleanup dropped an unrelated UserPromptSubmit hook in Claude settings.json.'
    Assert-True (@($cleanClaudeSettings.hooks.Stop | ForEach-Object { $_.hooks } | Where-Object { $_.command -match 'ManagedHookId "session-ledger-' }).Count -eq 0) 'Retired hook cleanup left a session-ledger hook in Claude settings.json.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $retireAgyBundle 'hooks.json')) -and
        -not (Test-Path -LiteralPath (Join-Path $retireAgyBundle 'hooks')) -and
        -not (Test-Path -LiteralPath (Join-Path $retireAgyBundle 'skills/session-ledger'))) 'Antigravity upgrade did not remove retired session-ledger bundle artifacts.'

    # Antigravity bundle with retired handlers AND an unrelated user hook group preserves the user hook
    # while stripping only retired handlers, and reports drift = 0 afterward; malformed hooks.json is rejected.
    $retireAgyCustom = Join-Path $root 'retire-antigravity-custom-hooks'
    & $installer -Target Antigravity -AntigravityHome $retireAgyCustom -AllowDirty -AllowNonMain | Out-Null
    $retireAgyCustomBundle = Join-Path $retireAgyCustom 'plugins/agent-customizations'
    $retireAgyCustomHooksPath = Join-Path $retireAgyCustomBundle 'hooks.json'
    [IO.File]::WriteAllText($retireAgyCustomHooksPath, ([ordered]@{
        'custom-lint' = [ordered]@{
            Stop = @([ordered]@{ type = 'command'; command = 'keep-user-hook'; timeout = 5 })
        }
        'session-ledger' = [ordered]@{
            PreInvocation = @(
                [ordered]@{ type = 'command'; command = 'keep-shared-event-hook'; timeout = 4 },
                [ordered]@{ type = 'command'; command = 'pwsh -NoProfile -ExecutionPolicy Bypass -File "./hooks/session-ledger/SessionLedger.Hook.ps1" -ManagedHookId "session-ledger-pre-invocation"'; timeout = 5 }
            )
            Stop = @([ordered]@{ type = 'command'; command = 'pwsh -NoProfile -ExecutionPolicy Bypass -File "./hooks/session-ledger/SessionLedger.Hook.ps1" -ManagedHookId "session-ledger-stop"'; timeout = 5 })
        }
    } | ConvertTo-Json -Depth 10), [Text.UTF8Encoding]::new($false))
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '../scripts/status.ps1') -Target Antigravity -AntigravityHome $retireAgyCustom -SummaryOnly | Out-Null
    Assert-True ($LASTEXITCODE -eq 1) 'status.ps1 must report Extra drift when Antigravity hooks.json still contains retired handlers alongside user hooks.'
    & $installer -Target Antigravity -AntigravityHome $retireAgyCustom -AllowDirty -AllowNonMain | Out-Null
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot '../scripts/status.ps1') -Target Antigravity -AntigravityHome $retireAgyCustom -SummaryOnly | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) 'status.ps1 must report InSync (drift = 0) after stripping retired Antigravity handlers while preserving user hooks.'
    $preservedAgyHooks = Get-Content -LiteralPath $retireAgyCustomHooksPath -Raw | ConvertFrom-Json
    Assert-True ($null -ne $preservedAgyHooks.PSObject.Properties['custom-lint'] -and
        [string]$preservedAgyHooks.'custom-lint'.Stop[0].command -ceq 'keep-user-hook' -and
        @($preservedAgyHooks.'session-ledger'.PreInvocation).Count -eq 1 -and
        [string]$preservedAgyHooks.'session-ledger'.PreInvocation[0].command -ceq 'keep-shared-event-hook' -and
        $null -eq $preservedAgyHooks.'session-ledger'.PSObject.Properties['Stop']) 'Antigravity retired-hook cleanup did not preserve unrelated user hooks while removing retired handlers.'

    # Malformed Antigravity hooks.json (mixed flat + grouped array) must be rejected before writing.
    [IO.File]::WriteAllText($retireAgyCustomHooksPath, ([ordered]@{
        'custom-lint' = [ordered]@{
            PreInvocation = @([ordered]@{ matcher = '^Bash$'; hooks = @([ordered]@{ type = 'command'; command = 'bad-grouped'; timeout = 5 }) })
        }
    } | ConvertTo-Json -Depth 10), [Text.UTF8Encoding]::new($false))
    $malformedHookBlocked = $false
    try {
        & $installer -Target Antigravity -AntigravityHome $retireAgyCustom -AllowDirty -AllowNonMain | Out-Null
    } catch {
        $malformedHookBlocked = $_.Exception.Message -match 'malformed or invalid hook file: hooks\.json'
    }
    Assert-True $malformedHookBlocked 'install.ps1 must reject a malformed Antigravity hooks.json before writing.'

    # Case G: Windows directory-rename lock on an existing Antigravity plugin bundle falls back
    # to backup-by-copy + in-place mirroring (including stale file/dir pruning and rollback on failure).
    $lockFallbackHome = Join-Path $root 'antigravity-rename-lock-fallback'
    & $installer -Target Antigravity -AntigravityHome $lockFallbackHome -AllowDirty -AllowNonMain | Out-Null
    $lockFallbackBundle = Join-Path $lockFallbackHome 'plugins/agent-customizations'
    $lockFallbackSkillFile = Join-Path $lockFallbackBundle 'skills/cross-agent-review/SKILL.md'
    $lockFallbackRuleFile = Join-Path $lockFallbackBundle 'rules/AGENTS.md'
    $lockFallbackStaleDir = Join-Path $lockFallbackBundle 'skills/cross-agent-review/stale-dir'
    $lockFallbackStaleFile = Join-Path $lockFallbackStaleDir 'obsolete.txt'
    $expectedRuleHash = (Get-FileHash -LiteralPath $lockFallbackRuleFile -Algorithm SHA256).Hash
    $expectedSkillHash = (Get-FileHash -LiteralPath $lockFallbackSkillFile -Algorithm SHA256).Hash

    [IO.File]::WriteAllText($lockFallbackSkillFile, 'drifted skill content', [Text.UTF8Encoding]::new($false))
    $null = New-Item -ItemType Directory -Path $lockFallbackStaleDir -Force
    [IO.File]::WriteAllText($lockFallbackStaleFile, 'stale file', [Text.UTF8Encoding]::new($false))

    # G1: UnauthorizedAccessException on root directory rename triggers backup-by-copy + in-place sync.
    $g1Backup = Join-Path $lockFallbackHome 'customization-backups/g1-access-denied'
    $script:g1MoveCalls = 0
    & {
        function Move-CustomizationDirectoryExact {
            param([Parameter(Mandatory)][string]$SourcePath, [Parameter(Mandatory)][string]$DestinationPath)
            $script:g1MoveCalls++
            throw [UnauthorizedAccessException]::new("Access to the path '$SourcePath' is denied.")
        }
        Install-CustomizationPluginBundle -Target $antigravityTarget -TargetName 'antigravity' -HomePath $lockFallbackHome -BackupRoot $g1Backup
    }
    Assert-True ($script:g1MoveCalls -eq 1) "Expected 1 directory move attempt before in-place fallback, saw $($script:g1MoveCalls)."
    Assert-True ((Get-FileHash -LiteralPath $lockFallbackSkillFile -Algorithm SHA256).Hash -eq $expectedSkillHash) 'In-place fallback did not repair drifted skill file.'
    Assert-True ((Get-FileHash -LiteralPath $lockFallbackRuleFile -Algorithm SHA256).Hash -eq $expectedRuleHash) 'In-place fallback altered untouched rule file.'
    Assert-True (-not (Test-Path -LiteralPath $lockFallbackStaleFile) -and -not (Test-Path -LiteralPath $lockFallbackStaleDir)) 'In-place fallback did not prune stale skill file and empty directory.'
    Assert-True ([IO.File]::ReadAllText((Join-Path $g1Backup 'plugins/agent-customizations/skills/cross-agent-review/SKILL.md')) -ceq 'drifted skill content') 'Backup-by-copy did not preserve drifted prior skill file.'
    Assert-True ([IO.File]::ReadAllText((Join-Path $g1Backup 'plugins/agent-customizations/skills/cross-agent-review/stale-dir/obsolete.txt')) -ceq 'stale file') 'Backup-by-copy did not preserve stale prior file.'
    $g1StrayStaging = @(Get-ChildItem -LiteralPath $lockFallbackHome -Force | Where-Object { $_.Name -like '.plugin-bundle.install-*' })
    Assert-True ($g1StrayStaging.Count -eq 0) 'In-place fallback left behind a staging directory.'
    $g1Drift = @(Get-CustomizationStatus -TargetName 'antigravity' -HomePath $lockFallbackHome | Where-Object State -ne 'InSync')
    Assert-True ($g1Drift.Count -eq 0) "Antigravity status still reported drift after G1 in-place fallback: $($g1Drift.Count)"

    # G2: Win32 ERROR_SHARING_VIOLATION (0x80070020) IOException also triggers the in-place fallback.
    [IO.File]::WriteAllText($lockFallbackSkillFile, 'drifted for sharing violation', [Text.UTF8Encoding]::new($false))
    $g2Backup = Join-Path $lockFallbackHome 'customization-backups/g2-sharing-violation'
    & {
        function Move-CustomizationDirectoryExact {
            param([Parameter(Mandatory)][string]$SourcePath, [Parameter(Mandatory)][string]$DestinationPath)
            throw [IO.IOException]::new("The process cannot access the file '$SourcePath' because it is being used by another process.", [int]0x80070020)
        }
        Install-CustomizationPluginBundle -Target $antigravityTarget -TargetName 'antigravity' -HomePath $lockFallbackHome -BackupRoot $g2Backup
    }
    Assert-True ((Get-FileHash -LiteralPath $lockFallbackSkillFile -Algorithm SHA256).Hash -eq $expectedSkillHash) 'Sharing-violation fallback did not repair drifted skill file.'
    Assert-True ([IO.File]::ReadAllText((Join-Path $g2Backup 'plugins/agent-customizations/skills/cross-agent-review/SKILL.md')) -ceq 'drifted for sharing violation') 'Sharing-violation backup did not preserve prior skill file.'
    $g2StrayStaging = @(Get-ChildItem -LiteralPath $lockFallbackHome -Force | Where-Object { $_.Name -like '.plugin-bundle.install-*' })
    Assert-True ($g2StrayStaging.Count -eq 0) 'Sharing-violation fallback left behind a staging directory.'

    # G3: Failure mid-way through in-place sync restores live bundle from backup and cleans up staging.
    [IO.File]::WriteAllText($lockFallbackSkillFile, 'prior skill before failed sync', [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText($lockFallbackRuleFile, 'prior rule before failed sync', [Text.UTF8Encoding]::new($false))
    $g3Backup = Join-Path $lockFallbackHome 'customization-backups/g3-sync-failure'
    $g3Error = ''
    $script:g3SyncCalls = 0
    try {
        & {
            function Move-CustomizationDirectoryExact {
                param([Parameter(Mandatory)][string]$SourcePath, [Parameter(Mandatory)][string]$DestinationPath)
                throw [UnauthorizedAccessException]::new("Access to the path '$SourcePath' is denied.")
            }
            $realSync = (Get-Command Sync-CustomizationDirectoryFromStaging -CommandType Function).ScriptBlock
            function Sync-CustomizationDirectoryFromStaging {
                param([Parameter(Mandatory)][string]$SourcePath, [Parameter(Mandatory)][string]$DestinationPath)
                $script:g3SyncCalls++
                if ($script:g3SyncCalls -eq 1) {
                    [IO.File]::WriteAllText((Join-Path $DestinationPath 'rules/AGENTS.md'), 'partially overwritten rule', [Text.UTF8Encoding]::new($false))
                    throw 'Simulated mid-sync failure'
                }
                & $realSync -SourcePath $SourcePath -DestinationPath $DestinationPath
            }
            Install-CustomizationPluginBundle -Target $antigravityTarget -TargetName 'antigravity' -HomePath $lockFallbackHome -BackupRoot $g3Backup
        }
    } catch {
        $g3Error = $_.Exception.Message
    }
    Assert-True ($g3Error -like '*Simulated mid-sync failure*') "In-place mid-sync failure did not preserve original error: $g3Error"
    Assert-True ($script:g3SyncCalls -eq 2) "Expected rollback to invoke Sync-CustomizationDirectoryFromStaging a second time, saw $($script:g3SyncCalls)."
    Assert-True ([IO.File]::ReadAllText($lockFallbackRuleFile) -ceq 'prior rule before failed sync') 'In-place rollback did not restore partially overwritten rule file.'
    Assert-True ([IO.File]::ReadAllText($lockFallbackSkillFile) -ceq 'prior skill before failed sync') 'In-place rollback did not preserve prior skill file.'
    $g3StrayStaging = @(Get-ChildItem -LiteralPath $lockFallbackHome -Force | Where-Object { $_.Name -like '.plugin-bundle.install-*' })
    Assert-True ($g3StrayStaging.Count -eq 0) 'In-place mid-sync rollback left behind a staging directory.'

    # G4: Non-lock IOException (e.g. cross-volume ERROR_NOT_SAME_DEVICE 0x80070011) must NOT trigger fallback.
    $g4Backup = Join-Path $lockFallbackHome 'customization-backups/g4-cross-volume'
    $g4Error = ''
    try {
        & {
            function Move-CustomizationDirectoryExact {
                param([Parameter(Mandatory)][string]$SourcePath, [Parameter(Mandatory)][string]$DestinationPath)
                throw [IO.IOException]::new('The system cannot move the file to a different disk drive.', [int]0x80070011)
            }
            Install-CustomizationPluginBundle -Target $antigravityTarget -TargetName 'antigravity' -HomePath $lockFallbackHome -BackupRoot $g4Backup
        }
    } catch {
        $g4Error = $_.Exception.Message
    }
    Assert-True ($g4Error -like '*different disk drive*') "Cross-volume move error did not abort Install-CustomizationPluginBundle: $g4Error"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $g4Backup 'plugins/agent-customizations'))) 'Cross-volume move error must not fall back to backup-by-copy.'
    Assert-True ([IO.File]::ReadAllText($lockFallbackSkillFile) -ceq 'prior skill before failed sync') 'Cross-volume move error must leave live bundle untouched.'

    # G5: In-place fallback repairs filename-only casing differences (skill.md -> SKILL.md) and ReadOnly live files.
    $g5WrongCaseSkill = Join-Path $lockFallbackBundle 'skills/cross-agent-review/skill.md'
    $g5TempCaseSkill = Join-Path $lockFallbackBundle 'skills/cross-agent-review/skill.md.tmpcase'
    [IO.File]::Move($lockFallbackSkillFile, $g5TempCaseSkill)
    [IO.File]::Move($g5TempCaseSkill, $g5WrongCaseSkill)
    [IO.File]::SetAttributes($g5WrongCaseSkill, ([IO.File]::GetAttributes($g5WrongCaseSkill) -bor [IO.FileAttributes]::ReadOnly))
    [IO.File]::SetAttributes($lockFallbackRuleFile, ([IO.File]::GetAttributes($lockFallbackRuleFile) -bor [IO.FileAttributes]::ReadOnly))
    $g5Backup = Join-Path $lockFallbackHome 'customization-backups/g5-case-and-readonly'
    & {
        function Move-CustomizationDirectoryExact {
            param([Parameter(Mandatory)][string]$SourcePath, [Parameter(Mandatory)][string]$DestinationPath)
            throw [UnauthorizedAccessException]::new("Access to the path '$SourcePath' is denied.")
        }
        Install-CustomizationPluginBundle -Target $antigravityTarget -TargetName 'antigravity' -HomePath $lockFallbackHome -BackupRoot $g5Backup
    }
    $g5SkillEntry = Get-ChildItem -LiteralPath (Join-Path $lockFallbackBundle 'skills/cross-agent-review') -File -Force | Where-Object { $_.Name -ieq 'SKILL.md' } | Select-Object -First 1
    Assert-True ($null -ne $g5SkillEntry -and $g5SkillEntry.Name -ceq 'SKILL.md') "In-place fallback did not restore exact filename casing 'SKILL.md' (found '$($g5SkillEntry.Name)')."
    Assert-True ((Get-FileHash -LiteralPath $lockFallbackSkillFile -Algorithm SHA256).Hash -eq $expectedSkillHash) 'In-place fallback did not overwrite ReadOnly drifted skill file.'
    Assert-True ((Get-FileHash -LiteralPath $lockFallbackRuleFile -Algorithm SHA256).Hash -eq $expectedRuleHash) 'In-place fallback did not overwrite ReadOnly drifted rule file.'

    # G6: Pre-existing backup directory must NOT be deleted by rollback when Move fails before backup copy starts.
    $g6Backup = Join-Path $lockFallbackHome 'customization-backups/g6-preexisting-backup'
    $g6ExistingBackupBundle = Join-Path $g6Backup 'plugins/agent-customizations'
    $null = New-Item -ItemType Directory -Path $g6ExistingBackupBundle -Force
    $g6SentinelFile = Join-Path $g6ExistingBackupBundle 'keep-me.txt'
    [IO.File]::WriteAllText($g6SentinelFile, 'prior backup must survive', [Text.UTF8Encoding]::new($false))
    $g6Failed = $false
    try {
        Install-CustomizationPluginBundle -Target $antigravityTarget -TargetName 'antigravity' -HomePath $lockFallbackHome -BackupRoot $g6Backup
    } catch {
        $g6Failed = $true
    }
    Assert-True $g6Failed 'Install-CustomizationPluginBundle must fail when BackupRoot already contains a bundle backup.'
    Assert-True (Test-Path -LiteralPath $g6SentinelFile -PathType Leaf) 'Rollback deleted a pre-existing backup directory that this call did not create.'
    Assert-True ([IO.File]::ReadAllText($g6SentinelFile) -ceq 'prior backup must survive') 'Pre-existing backup content was modified.'

    # G7: If backup-by-copy fallback fails (e.g. ACL denial on backup parent), preserve both rename and copy errors and clean up partial backup.
    $g7Backup = Join-Path $lockFallbackHome 'customization-backups/g7-copy-failure'
    $g7Error = ''
    try {
        & {
            function Move-CustomizationDirectoryExact {
                param([Parameter(Mandatory)][string]$SourcePath, [Parameter(Mandatory)][string]$DestinationPath)
                throw [UnauthorizedAccessException]::new("Access to the path '$SourcePath' is denied.")
            }
            function Copy-CustomizationDirectoryExact {
                param([Parameter(Mandatory)][string]$SourcePath, [Parameter(Mandatory)][string]$DestinationPath)
                $null = New-Item -ItemType Directory -Path $DestinationPath -Force
                [IO.File]::WriteAllText((Join-Path $DestinationPath 'partial.txt'), 'partial')
                throw [UnauthorizedAccessException]::new('Simulated backup ACL denial')
            }
            Install-CustomizationPluginBundle -Target $antigravityTarget -TargetName 'antigravity' -HomePath $lockFallbackHome -BackupRoot $g7Backup
        }
    } catch {
        $g7Error = $_.Exception.Message
    }
    Assert-True ($g7Error -like '*is denied*' -and $g7Error -like '*Simulated backup ACL denial*') "Fallback copy failure must report both the original rename error and the copy error: $g7Error"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $g7Backup 'plugins/agent-customizations'))) 'Partial backup created by failed fallback copy was not cleaned up.'

    # G8: A subfolder whose only difference is letter casing (e.g. skills/cross-agent-review/References) must not fail the in-place fallback.
    $g8RefsLower = Join-Path $lockFallbackBundle 'skills/cross-agent-review/references'
    $g8RefsTemp = Join-Path $lockFallbackBundle 'skills/cross-agent-review/references.tmpcase'
    $g8RefsUpper = Join-Path $lockFallbackBundle 'skills/cross-agent-review/References'
    [IO.Directory]::Move($g8RefsLower, $g8RefsTemp)
    [IO.Directory]::Move($g8RefsTemp, $g8RefsUpper)
    [IO.File]::WriteAllText($lockFallbackSkillFile, 'drifted skill with upper-case subfolder', [Text.UTF8Encoding]::new($false))
    $g8Backup = Join-Path $lockFallbackHome 'customization-backups/g8-folder-casing'
    & {
        function Move-CustomizationDirectoryExact {
            param([Parameter(Mandatory)][string]$SourcePath, [Parameter(Mandatory)][string]$DestinationPath)
            throw [UnauthorizedAccessException]::new("Access to the path '$SourcePath' is denied.")
        }
        Install-CustomizationPluginBundle -Target $antigravityTarget -TargetName 'antigravity' -HomePath $lockFallbackHome -BackupRoot $g8Backup
    }
    Assert-True ((Get-FileHash -LiteralPath $lockFallbackSkillFile -Algorithm SHA256).Hash -eq $expectedSkillHash) 'In-place fallback failed to repair skill when a subfolder differed only in letter casing.'
    $g8Drift = @(Get-CustomizationStatus -TargetName 'antigravity' -HomePath $lockFallbackHome | Where-Object State -ne 'InSync')
    Assert-True ($g8Drift.Count -eq 0) "Antigravity status reported drift after G8 folder-casing fallback: $($g8Drift.Count)"

    Write-Host "Instruction installation precondition tests: OK ($assertions assertions)"
} finally {
    $full = [IO.Path]::GetFullPath($root)
    $prefix = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    if (-not $full.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'Unsafe installation test cleanup path.' }
    if (Test-Path -LiteralPath $full) { Remove-Item -LiteralPath $full -Recurse -Force }
}
