[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [ValidateSet('All', 'Codex', 'Claude', 'Copilot', 'Antigravity')][string]$Target = 'All',
    [string]$CodexHome,
    [string]$ClaudeHome,
    [string]$CopilotHome,
    [string]$AntigravityHome,
    [hashtable]$ExpectedInstructionHashes,
    [switch]$AllowDirty,
    [switch]$AllowNonMain
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'AgentCustomization.Common.ps1')

$repositoryRoot = Get-CustomizationRepositoryRoot

& (Join-Path $PSScriptRoot 'verify.ps1')
if (-not $?) { throw 'Repository verification failed.' }

if (Test-Path -LiteralPath (Join-Path $repositoryRoot '.git')) {
    $dirty = @(& git -C $repositoryRoot status --porcelain)
    if ($LASTEXITCODE -ne 0) { throw 'Unable to inspect Git worktree state.' }
    if ($dirty.Count -gt 0 -and -not $AllowDirty) {
        throw 'Refusing to install from a dirty checkout. Commit or stash changes, or pass -AllowDirty explicitly.'
    }

    $branchOutput = @(& git -C $repositoryRoot branch --show-current)
    if ($LASTEXITCODE -ne 0) { throw 'Unable to inspect the current Git branch.' }
    $branch = ($branchOutput -join "`n").Trim()
    if ([string]::IsNullOrWhiteSpace($branch) -and -not $AllowNonMain) {
        throw 'Refusing to install from detached HEAD. Use a clean main checkout or pass -AllowNonMain explicitly.'
    }
    if (-not [string]::IsNullOrWhiteSpace($branch) -and $branch -ne 'main' -and -not $AllowNonMain) {
        throw "Refusing to install from branch '$branch'. Use a clean main checkout or pass -AllowNonMain explicitly."
    }
}

$selectedTargets = @(Get-CustomizationTargetNames -Target $Target)
if ($PSBoundParameters.ContainsKey('ExpectedInstructionHashes')) {
    if ($null -eq $ExpectedInstructionHashes -or
        @($ExpectedInstructionHashes.Keys | Where-Object { $_ -notin $selectedTargets }).Count -gt 0 -or
        @($selectedTargets | Where-Object { -not $ExpectedInstructionHashes.ContainsKey($_) }).Count -gt 0) {
        throw 'ExpectedInstructionHashes must contain exactly the selected target names.'
    }
    # Check every selected target before writing any target. A stale second
    # target must not cause an avoidable partial installation of the first.
    foreach ($targetName in $selectedTargets) {
        $expected = [string]$ExpectedInstructionHashes[$targetName]
        if ($expected -cnotmatch '^(missing|[a-fA-F0-9]{64})$') { throw "Invalid expected instruction hash for $targetName." }
        $targetConfig = Get-CustomizationTarget -Name $targetName
        $explicitHome = switch ($targetName) {
            'codex' { $CodexHome }
            'claude' { $ClaudeHome }
            'copilot' { $CopilotHome }
            'antigravity' { $AntigravityHome }
        }
        $resolvedHome = Resolve-CustomizationHome -TargetName $targetName -HomePath $explicitHome
        Assert-CustomizationInstructionHash -Path (Join-Path $resolvedHome $targetConfig.instructions.destination) -Expected $expected
    }
}

# Verify plugin-bundle ownership for every selected target before any preview or
# write so an unrecognized bundle fails fast without modifying earlier targets.
foreach ($targetName in $selectedTargets) {
    $targetConfig = Get-CustomizationTarget -Name $targetName
    if ($null -ne $targetConfig.PSObject.Properties['pluginBundle'] -and $null -ne $targetConfig.pluginBundle) {
        $explicitHome = switch ($targetName) {
            'codex' { $CodexHome }
            'claude' { $ClaudeHome }
            'copilot' { $CopilotHome }
            'antigravity' { $AntigravityHome }
        }
        $resolvedHome = Resolve-CustomizationHome -TargetName $targetName -HomePath $explicitHome
        Assert-CustomizationPluginBundleOwnership -Target $targetConfig -HomePath $resolvedHome
    }
}

foreach ($targetName in $selectedTargets) {
    $targetConfig = Get-CustomizationTarget -Name $targetName
    $explicitHome = switch ($targetName) {
        'codex' { $CodexHome }
        'claude' { $ClaudeHome }
        'copilot' { $CopilotHome }
        'antigravity' { $AntigravityHome }
    }
    $resolvedHome = Resolve-CustomizationHome -TargetName $targetName -HomePath $explicitHome
    $status = @(Get-CustomizationStatus -TargetName $targetName -HomePath $resolvedHome)
    $drift = @($status | Where-Object State -ne 'InSync')
    if ($drift.Count -eq 0) {
        Write-Host "$($targetConfig.displayName) customizations are already in sync at $resolvedHome"
        continue
    }

    $timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $backupAttemptId = [guid]::NewGuid().ToString('N').Substring(0, 8)
    $backupRoot = Join-Path $resolvedHome "customization-backups\$timestamp-$backupAttemptId"
    $installed = $false
    $alreadyInSyncAfterLock = $false
    $hookDrift = @()
    $retiredHookDrift = @()
    $removedRetiredHooks = $false

    if ($PSCmdlet.ShouldProcess($resolvedHome, "Install $($drift.Count) $($targetConfig.displayName) customization change(s)")) {
        New-Item -ItemType Directory -Path $resolvedHome -Force | Out-Null
        $lockPath = Join-Path $resolvedHome '.customization-install.lock'
        $lockStream = $null
        try {
            try {
                $lockStream = [IO.File]::Open($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
            } catch [IO.IOException] {
                throw "Another customization install is already in progress for $resolvedHome (could not acquire lock '$lockPath'): $($_.Exception.Message)"
            }

            if ($ExpectedInstructionHashes) {
                Assert-CustomizationInstructionHash -Path (Join-Path $resolvedHome $targetConfig.instructions.destination) -Expected $ExpectedInstructionHashes[$targetName]
            }
            $hasPluginBundle = $null -ne $targetConfig.PSObject.Properties['pluginBundle'] -and $null -ne $targetConfig.pluginBundle
            $directoryItems = @(Get-CustomizationDirectoryItems -TargetName $targetName)
            $bundleItemKeys = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $instructionsInBundle = $false
            $hooksInBundle = $false
            if ($hasPluginBundle) {
                Assert-CustomizationPluginBundleOwnership -Target $targetConfig -HomePath $resolvedHome
                $bundleSubSpec = Get-CustomizationPluginBundleSubdirectorySpec -Target $targetConfig
                $bundleRootRelative = $bundleSubSpec.BundleRootRelative
                $bundleRootPrefix = $bundleRootRelative + '/'
                $instructionsInBundle = -not [string]::IsNullOrWhiteSpace($bundleSubSpec.InstructionRelInsideBundle)
                $hooksInBundle = [bool]$bundleSubSpec.HooksInBundle
                foreach ($item in $directoryItems) {
                    if (([string]$item.Destination).Replace('\', '/').StartsWith($bundleRootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                        [void]$bundleItemKeys.Add("$($item.Kind):$($item.Name)")
                    }
                }
            }

            $status = @(Get-CustomizationStatus -TargetName $targetName -HomePath $resolvedHome)
            $drift = @($status | Where-Object State -ne 'InSync')
            if ($drift.Count -eq 0) {
                $alreadyInSyncAfterLock = $true
            } else {
                New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null

                if ($hasPluginBundle) {
                    $bundleDrift = @($status | Where-Object {
                        $_.State -ne 'InSync' -and (
                            $_.Kind -eq 'PluginBundle' -or
                            ($instructionsInBundle -and $_.Kind -eq 'Instructions') -or
                            ($hooksInBundle -and $_.Kind -eq 'Hook') -or
                            $bundleItemKeys.Contains("$($_.Kind):$($_.Name)")
                        )
                    })
                    if ($bundleDrift.Count -gt 0) {
                        $bundleRetiredHooksSpec = Get-CustomizationRetiredHooksSpec -Target $targetConfig
                        if ($null -ne $bundleRetiredHooksSpec) {
                            $bundleRetiredPaths = @($bundleRetiredHooksSpec.Destination.Replace('\', '/')) +
                                @($bundleRetiredHooksSpec.Entries | ForEach-Object { ([string]$_.script).Replace('\', '/') })
                            if (@($bundleDrift | Where-Object {
                                    $rel = ([string]$_.RelativePath).Replace('\', '/')
                                    $bundleRetiredPaths -contains $rel
                                }).Count -gt 0) {
                                $removedRetiredHooks = $true
                            }
                        }
                        Install-CustomizationPluginBundle `
                            -Target $targetConfig `
                            -TargetName $targetName `
                            -HomePath $resolvedHome `
                            -BackupRoot $backupRoot
                    }
                }

                if (-not $instructionsInBundle) {
                    $instructionContent = Get-CustomizationInstructionContent -Target $targetConfig
                    $instructionTarget = Join-Path $resolvedHome ([string]$targetConfig.instructions.destination)
                    $instructionState = $status | Where-Object Kind -eq 'Instructions' | Select-Object -First 1
                    if ($instructionState.State -ne 'InSync') {
                        $instructionDirectory = Split-Path -Parent $instructionTarget
                        New-Item -ItemType Directory -Path $instructionDirectory -Force | Out-Null
                        if (Test-Path -LiteralPath $instructionTarget -PathType Leaf) {
                            $instructionBackup = Join-Path $backupRoot ([string]$targetConfig.instructions.destination)
                            New-Item -ItemType Directory -Path (Split-Path -Parent $instructionBackup) -Force | Out-Null
                            Copy-Item -LiteralPath $instructionTarget -Destination $instructionBackup -Force
                        }
                        $temporaryInstruction = Join-Path $instructionDirectory ('.instructions.install-' + [guid]::NewGuid().ToString('N'))
                        [IO.File]::WriteAllText($temporaryInstruction, $instructionContent, [Text.UTF8Encoding]::new($false))
                        Move-Item -LiteralPath $temporaryInstruction -Destination $instructionTarget -Force
                    }
                }

                foreach ($item in $directoryItems) {
                    if ($bundleItemKeys.Contains("$($item.Kind):$($item.Name)")) { continue }
                    $itemDrift = @($status | Where-Object { $_.Kind -eq $item.Kind -and $_.Name -eq $item.Name -and $_.State -ne 'InSync' })
                    if ($itemDrift.Count -eq 0) { continue }

                    $destination = Join-Path $resolvedHome $item.Destination
                    $destinationRoot = Split-Path -Parent $destination
                    $staging = Join-Path $destinationRoot ('.' + $item.Name + '.install-' + [guid]::NewGuid().ToString('N'))
                    $backup = Join-Path $backupRoot $item.Destination

                    New-Item -ItemType Directory -Path $destinationRoot -Force | Out-Null
                    $movedExistingToBackup = $false
                    try {
                        if ($item.Kind -eq 'Skill') {
                            New-Item -ItemType Directory -Path $staging -Force | Out-Null
                            $skillContentMap = Get-CustomizationSkillContentMap -SkillRoot $item.Source -TargetName $targetName
                            foreach ($entry in $skillContentMap.GetEnumerator()) {
                                $stagedFile = Join-Path $staging $entry.Key
                                New-Item -ItemType Directory -Path (Split-Path -Parent $stagedFile) -Force | Out-Null
                                if ($entry.Value.Kind -eq 'Text') {
                                    [IO.File]::WriteAllText($stagedFile, [string]$entry.Value.Content, [Text.UTF8Encoding]::new($false))
                                } else {
                                    Copy-Item -LiteralPath $entry.Value.SourcePath -Destination $stagedFile -Force
                                }
                            }
                        } else {
                            Copy-Item -LiteralPath $item.Source -Destination $staging -Recurse -Force
                        }
                        if (Test-Path -LiteralPath $destination -PathType Container) {
                            New-Item -ItemType Directory -Path (Split-Path -Parent $backup) -Force | Out-Null
                            Move-CustomizationDirectoryExact -SourcePath $destination -DestinationPath $backup
                            $movedExistingToBackup = $true
                        }
                        Move-CustomizationDirectoryExact -SourcePath $staging -DestinationPath $destination
                    } catch {
                        $originalError = $_
                        $recoveryErrors = [Collections.Generic.List[string]]::new()
                        if ($movedExistingToBackup -and (Test-Path -LiteralPath $backup)) {
                            if (-not (Test-Path -LiteralPath $destination)) {
                                try {
                                    [IO.Directory]::Move($backup, $destination)
                                } catch {
                                    $recoveryErrors.Add("Failed to restore '$destination' from '$backup': $($_.Exception.Message)")
                                }
                            } else {
                                $recoveryErrors.Add("Rollback conflict: preserved existing path at '$destination'; previous $($item.Kind) remains intact at '$backup'")
                            }
                        }
                        if (Test-Path -LiteralPath $staging) {
                            try {
                                Remove-Item -LiteralPath $staging -Recurse -Force
                            } catch {
                                $recoveryErrors.Add("Failed to remove staging directory '$staging': $($_.Exception.Message)")
                            }
                        }
                        $errorMessage = "Failed to install $($item.Kind) '$($item.Name)' at '$destination': $($originalError.Exception.Message)"
                        if ($recoveryErrors.Count -gt 0) {
                            $errorMessage += ' Recovery errors: ' + ($recoveryErrors -join '; ')
                        }
                        throw $errorMessage
                    }
                }

                if (-not $hooksInBundle) {
                    $hookDrift = @($status | Where-Object { $_.Kind -eq 'Hook' -and $_.State -ne 'InSync' })
                    if ($hookDrift.Count -gt 0) {
                        $hookEntriesToRepair = @($targetConfig.hooks.entries | Where-Object {
                            $hookDrift.Name -contains [string]$_.id
                        })
                        foreach ($entry in $hookEntriesToRepair) {
                            $hookScriptSource = Join-Path $repositoryRoot ([string]$entry.source)
                            $hookScriptTarget = Join-Path $resolvedHome ([string]$entry.script)
                            # A skill swap or another event can already have installed this script.
                            # Recopying it would overwrite the original in this attempt's backup.
                            if (Test-FilesEqual -Source $hookScriptSource -Target $hookScriptTarget) { continue }
                            $hookScriptBackup = Join-Path $backupRoot ([string]$entry.script)
                            $hookScriptDirectory = Split-Path -Parent $hookScriptTarget
                            $null = New-Item -ItemType Directory -Path $hookScriptDirectory -Force
                            if (Test-Path -LiteralPath $hookScriptTarget -PathType Leaf) {
                                $null = New-Item -ItemType Directory -Path (Split-Path -Parent $hookScriptBackup) -Force
                                Copy-Item -LiteralPath $hookScriptTarget -Destination $hookScriptBackup -Force
                            }
                            $temporaryHookScript = Join-Path $hookScriptDirectory ('.hook.install-' + [guid]::NewGuid().ToString('N'))
                            Copy-Item -LiteralPath $hookScriptSource -Destination $temporaryHookScript -Force
                            Move-Item -LiteralPath $temporaryHookScript -Destination $hookScriptTarget -Force
                        }

                        $hooksTarget = Join-Path $resolvedHome ([string]$targetConfig.hooks.destination)
                        $hooksBackup = Join-Path $backupRoot ([string]$targetConfig.hooks.destination)
                        if ((Test-Path -LiteralPath $hooksTarget -PathType Leaf) -and -not (Test-Path -LiteralPath $hooksBackup)) {
                            $null = New-Item -ItemType Directory -Path (Split-Path -Parent $hooksBackup) -Force
                            Copy-Item -LiteralPath $hooksTarget -Destination $hooksBackup -Force
                        }
                        Update-CustomizationHookFile `
                            -HooksPath $hooksTarget `
                            -Entries $hookEntriesToRepair `
                            -HomePath $resolvedHome `
                            -Format (Get-CustomizationHookHandlerFormat -Target $targetConfig)
                    }
                }

                $retiredSkillDrift = @($status | Where-Object { $_.Kind -eq 'RetiredSkill' -and $_.State -ne 'InSync' })
                foreach ($retiredItem in $retiredSkillDrift) {
                    $retiredPath = Join-Path $resolvedHome $retiredItem.RelativePath
                    if (-not (Test-Path -LiteralPath $retiredPath)) { continue }
                    $retiredBackup = Join-Path $backupRoot $retiredItem.RelativePath
                    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $retiredBackup) -Force
                    if (Test-Path -LiteralPath $retiredPath -PathType Container) {
                        Move-CustomizationDirectoryExact -SourcePath $retiredPath -DestinationPath $retiredBackup
                    } else {
                        Move-Item -LiteralPath $retiredPath -Destination $retiredBackup -Force
                    }
                }

                $retiredHookDrift = @($status | Where-Object { $_.Kind -eq 'RetiredHook' -and $_.State -ne 'InSync' })
                if ($retiredHookDrift.Count -gt 0) {
                    $removedRetiredHooks = $true
                    $retiredHooksSpec = Get-CustomizationRetiredHooksSpec -Target $targetConfig
                    if ($null -ne $retiredHooksSpec) {
                        $retiredEntriesToRemove = @($retiredHooksSpec.Entries | Where-Object {
                            $retiredHookDrift.Name -contains [string]$_.id
                        })
                        if (@($retiredHookDrift | Where-Object { $_.RegistrationState -ne 'InSync' }).Count -gt 0) {
                            $retiredHooksTarget = Join-Path $resolvedHome $retiredHooksSpec.Destination
                            $retiredHooksBackup = Join-Path $backupRoot $retiredHooksSpec.Destination
                            if ((Test-Path -LiteralPath $retiredHooksTarget -PathType Leaf) -and -not (Test-Path -LiteralPath $retiredHooksBackup)) {
                                $null = New-Item -ItemType Directory -Path (Split-Path -Parent $retiredHooksBackup) -Force
                                Copy-Item -LiteralPath $retiredHooksTarget -Destination $retiredHooksBackup -Force
                            }
                            Remove-CustomizationRetiredHooksFromFile `
                                -HooksPath $retiredHooksTarget `
                                -Entries $retiredEntriesToRemove `
                                -HomePath $resolvedHome `
                                -Format $retiredHooksSpec.Format
                        }
                        $removedScripts = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                        $hooksBaseFull = [IO.Path]::GetFullPath((Join-Path $resolvedHome 'hooks'))
                        foreach ($entry in $retiredEntriesToRemove) {
                            $scriptRel = [string]$entry.script
                            if (-not $removedScripts.Add($scriptRel)) { continue }
                            $scriptTarget = Join-Path $resolvedHome $scriptRel
                            if (-not (Test-Path -LiteralPath $scriptTarget -PathType Leaf)) { continue }
                            $scriptBackup = Join-Path $backupRoot $scriptRel
                            $null = New-Item -ItemType Directory -Path (Split-Path -Parent $scriptBackup) -Force
                            Move-Item -LiteralPath $scriptTarget -Destination $scriptBackup -Force
                            $parentDir = Split-Path -Parent $scriptTarget
                            $parentFull = [IO.Path]::GetFullPath($parentDir)
                            if ($parentFull.StartsWith($hooksBaseFull + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) -and
                                (Test-Path -LiteralPath $parentFull -PathType Container) -and
                                @(Get-ChildItem -LiteralPath $parentFull -Force).Count -eq 0) {
                                Remove-Item -LiteralPath $parentFull
                            }
                        }
                    }
                }

                $remaining = @(Get-CustomizationStatus -TargetName $targetName -HomePath $resolvedHome | Where-Object State -ne 'InSync')
                if ($remaining.Count -gt 0) {
                    throw "Installation completed with $($remaining.Count) remaining $($targetConfig.displayName) drift item(s)."
                }
                $installed = $true
            }
        } finally {
            if ($null -ne $lockStream) {
                try {
                    $lockStream.Dispose()
                } finally {
                    if (Test-Path -LiteralPath $lockPath -PathType Leaf) {
                        try {
                            Remove-Item -LiteralPath $lockPath -Force
                        } catch {
                            Write-Warning "Unable to remove install lock file '$lockPath': $($_.Exception.Message)"
                        }
                    }
                }
            }
        }
    }

    if ($WhatIfPreference) { continue }
    if ($alreadyInSyncAfterLock) {
        Write-Host "$($targetConfig.displayName) customizations are already in sync at $resolvedHome"
        continue
    }
    if (-not $installed) { continue }

    Write-Host "Installed $($targetConfig.displayName) customizations to $resolvedHome"
    Write-Host "Previous files, when present, were backed up under $backupRoot"
    # Only a changed definition needs re-trust or a new session; the agents run
    # the script file by path, so a script-only update takes effect immediately.
    $hookRegistrationDrift = @((@($hookDrift) + @($retiredHookDrift)) | Where-Object { $_.RegistrationState -ne 'InSync' })
    if ($targetName -eq 'codex' -and $hookRegistrationDrift.Count -gt 0) {
        Write-Warning 'Codex skips any new or changed personal hook definition until you start Codex, open /hooks, and trust each definition marked for review.'
    }
    if ($targetName -eq 'claude' -and $hookRegistrationDrift.Count -gt 0) {
        Write-Warning 'Claude Code applies changed hook definitions when a new session starts; sessions already running keep their captured hook snapshot.'
    }
    if ($removedRetiredHooks) {
        Write-Warning "Retired $($targetConfig.displayName) hook script(s) or registration(s) were removed; restart any already-running $($targetConfig.displayName) sessions so their cached hook snapshot stops invoking removed scripts."
    }
}
