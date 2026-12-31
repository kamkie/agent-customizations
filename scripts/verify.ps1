[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'AgentCustomization.Common.ps1')

$repositoryRoot = Get-CustomizationRepositoryRoot
$manifest = Get-CustomizationManifest
$errors = [Collections.Generic.List[string]]::new()
$markdownFiles = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

$requiredRepositoryFiles = @(
    'AGENTS.md',
    'CLAUDE.md',
    'README.md',
    'LICENSE',
    'SECURITY.md',
    'packages/sdlc/workflow.json',
    'config\manifest.json',
    '.github\CODEOWNERS'
)
foreach ($relativePath in $requiredRepositoryFiles) {
    if (-not (Test-Path -LiteralPath (Join-Path $repositoryRoot $relativePath) -PathType Leaf)) {
        $errors.Add("Missing required repository file: $relativePath")
    }
}

foreach ($docFile in @('AGENTS.md', 'CLAUDE.md', 'README.md')) {
    $docPath = Join-Path $repositoryRoot $docFile
    if (Test-Path -LiteralPath $docPath -PathType Leaf) {
        [void]$markdownFiles.Add($docPath)
    }
}
foreach ($docRoot in @('docs', 'global')) {
    $docRootPath = Join-Path $repositoryRoot $docRoot
    if (Test-Path -LiteralPath $docRootPath -PathType Container) {
        foreach ($file in Get-ChildItem -LiteralPath $docRootPath -Recurse -File -Filter '*.md') {
            [void]$markdownFiles.Add($file.FullName)
        }
    }
}

$packageRoot = Join-Path $repositoryRoot 'packages'
if (Test-Path -LiteralPath $packageRoot -PathType Container) {
    foreach ($file in Get-ChildItem -LiteralPath $packageRoot -Recurse -File -Filter '*.md') {
        [void]$markdownFiles.Add($file.FullName)
    }
}

$claudeRepositoryInstructions = Join-Path $repositoryRoot 'CLAUDE.md'
if (Test-Path -LiteralPath $claudeRepositoryInstructions -PathType Leaf) {
    $claudeImport = (Get-Content -LiteralPath $claudeRepositoryInstructions -Raw).Trim()
    if ($claudeImport -ne '@AGENTS.md') {
        $errors.Add('Root CLAUDE.md must contain only @AGENTS.md so AGENTS.md remains canonical')
    }
}

$codeownersPath = Join-Path $repositoryRoot '.github\CODEOWNERS'
if (Test-Path -LiteralPath $codeownersPath -PathType Leaf) {
    $codeowners = Get-Content -LiteralPath $codeownersPath -Raw
    if ($codeowners -notmatch '(?m)^\*\s+@kamkie\s*$') {
        $errors.Add('CODEOWNERS must request @kamkie for all repository changes')
    }
}

$targetNames = @($manifest.targets.PSObject.Properties.Name)
if ($targetNames.Count -eq 0) { $errors.Add('Manifest declares no targets') }
$actualSkills = @(Get-ChildItem -LiteralPath (Join-Path $repositoryRoot 'skills') -Directory -Force |
    Select-Object -ExpandProperty Name)
$knownSkills = $actualSkills + @(foreach ($name in $targetNames) {
    Get-CustomizationRetiredSkillNames -Target $manifest.targets.$name
})

function Test-DeployedSkillReferences {
    param([string]$Text, [string]$Source, [string]$TargetName)

    # Match explicit skill names and paths, leaving ordinary words and external skills alone.
    $pattern = '(?i)`\$?(?<skill>[a-z0-9-]+)`|(?<![\w-])skills[\\/](?<skill>[a-z0-9-]+)(?=[\\/`])'
    foreach ($reference in [regex]::Matches($Text, $pattern)) {
        $skill = $reference.Groups['skill'].Value
        if ($skill -in $knownSkills -and $skill -notin $manifest.targets.$TargetName.skills) {
            $errors.Add("Target '$TargetName' references unavailable skill '$skill' in $Source")
        }
    }
}

$declaredSkills = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$declaredPlugins = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$supportedHookEvents = @(
    'SessionStart', 'SessionEnd', 'SubagentStart', 'SubagentStop',
    'PreToolUse', 'PostToolUse', 'PermissionRequest',
    'UserPromptSubmit', 'PreCompact', 'PostCompact', 'Stop', 'StopFailure',
    'PreInvocation', 'PostInvocation'
)
$codexDiscoveryLimit = 32768
$codexInstructionBytes = $null
$combinedCodexInstructionBytes = $null
$antigravityInstructionBytes = $null

foreach ($targetName in $targetNames) {
    $target = $manifest.targets.PSObject.Properties[$targetName].Value
    foreach ($field in @('displayName', 'homeEnvironmentVariable', 'defaultHomeDirectory')) {
        if ([string]::IsNullOrWhiteSpace([string]$target.$field)) {
            $errors.Add("Target '$targetName' has no $field")
        }
    }

    $pluginBundleProperty = $target.PSObject.Properties['pluginBundle']
    if ($pluginBundleProperty) {
        $bundle = $pluginBundleProperty.Value
        if (-not $bundle -or [string]::IsNullOrWhiteSpace([string]$bundle.name)) {
            $errors.Add("Target '$targetName' pluginBundle has no name")
        }
        if (-not $bundle -or [string]::IsNullOrWhiteSpace([string]$bundle.root)) {
            $errors.Add("Target '$targetName' pluginBundle has no root")
        } elseif ([IO.Path]::IsPathRooted([string]$bundle.root) -or ([string]$bundle.root) -match '(^|[\\/])\.\.([\\/]|$)') {
            $errors.Add("Target '$targetName' pluginBundle root must be a safe relative path: $($bundle.root)")
        }
    }

    $skillsDestination = 'skills'
    $skillsDestinationProperty = $target.PSObject.Properties['skillsDestination']
    if ($skillsDestinationProperty) {
        if ([string]::IsNullOrWhiteSpace([string]$skillsDestinationProperty.Value)) {
            $errors.Add("Target '$targetName' skillsDestination must not be empty")
        } elseif ([IO.Path]::IsPathRooted([string]$skillsDestinationProperty.Value) -or ([string]$skillsDestinationProperty.Value) -match '(^|[\\/])\.\.([\\/]|$)') {
            $errors.Add("Target '$targetName' skillsDestination must be a safe relative path: $($skillsDestinationProperty.Value)")
        } else {
            $skillsDestination = [string]$skillsDestinationProperty.Value
        }
    }

    $instructionsProperty = $target.PSObject.Properties['instructions']
    if (-not $instructionsProperty) {
        $errors.Add("Target '$targetName' has no instructions")
    } else {
        $instructions = $instructionsProperty.Value
        if ([string]::IsNullOrWhiteSpace([string]$instructions.destination)) {
            $errors.Add("Target '$targetName' instructions have no destination")
        }
        $maxBytes = $null
        $maxBytesProperty = $instructions.PSObject.Properties['maxBytes']
        if ($maxBytesProperty) {
            $rawMaxBytes = $maxBytesProperty.Value
            if (($rawMaxBytes -isnot [int] -and $rawMaxBytes -isnot [long]) -or [long]$rawMaxBytes -le 0) {
                $errors.Add("Target '$targetName' instructions maxBytes must be a positive integer")
            } else {
                $maxBytes = [int]$rawMaxBytes
            }
        }
        $sourcesProperty = $instructions.PSObject.Properties['sources']
        $instructionSources = @(if ($sourcesProperty) { $sourcesProperty.Value })
        $expectedSharedSource = 'global/shared.md'
        $expectedOverlaySource = "global/agents/$targetName.md"
        if ($instructionSources.Count -eq 0) {
            $errors.Add("Target '$targetName' instructions have no sources")
        } elseif ($instructionSources.Count -lt 2) {
            $errors.Add("Target '$targetName' instructions must compose at least '$expectedSharedSource' and '$expectedOverlaySource'")
        } else {
            $normalizedSources = @($instructionSources | ForEach-Object { ([string]$_).Replace('\', '/') })
            if ($normalizedSources[0] -cne $expectedSharedSource) {
                $errors.Add("Target '$targetName' instructions must start with '$expectedSharedSource'")
            }
            if ($normalizedSources[$normalizedSources.Count - 1] -cne $expectedOverlaySource) {
                $errors.Add("Target '$targetName' instructions must end with target overlay '$expectedOverlaySource'")
            }
        }
        $allSourcesExist = $instructionSources.Count -gt 0
        foreach ($source in $instructionSources) {
            if ([string]::IsNullOrWhiteSpace([string]$source)) {
                $errors.Add("Target '$targetName' instructions contain an empty source")
                $allSourcesExist = $false
                continue
            }
            $instructionSource = Join-Path $repositoryRoot ([string]$source)
            if (-not (Test-Path -LiteralPath $instructionSource -PathType Leaf)) {
                $errors.Add("Target '$targetName' instruction source does not exist: $source")
                $allSourcesExist = $false
            } elseif ([IO.Path]::GetExtension($instructionSource) -eq '.md') {
                [void]$markdownFiles.Add($instructionSource)
            }
        }

        if ($allSourcesExist) {
            try {
                $compiled = Get-CustomizationInstructionContent -Target $target
                Test-DeployedSkillReferences -Text $compiled -Source 'global instructions' -TargetName $targetName
                $expectedParts = [Collections.Generic.List[string]]::new()
                foreach ($source in $instructionSources) {
                    $sourceText = [IO.File]::ReadAllText((Join-Path $repositoryRoot ([string]$source))).Replace("`r`n", "`n").TrimEnd([char[]]"`r`n")
                    $expectedParts.Add($sourceText)
                }

                $normalizedCompiled = $compiled.Replace("`r`n", "`n")
                $expectedCompiled = ($expectedParts -join "`n`n") + "`n"
                if (-not [String]::Equals($normalizedCompiled, $expectedCompiled, [StringComparison]::Ordinal)) {
                    $errors.Add("Compiled $targetName instructions do not match exact ordered composition of declared sources")
                }

                $finalOverlaySource = ([string]$instructionSources[$instructionSources.Count - 1]).Replace('\', '/')
                $finalOverlay = $expectedParts[$expectedParts.Count - 1]
                if (-not $normalizedCompiled.TrimEnd([char[]]"`r`n").EndsWith($finalOverlay, [StringComparison]::Ordinal)) {
                    $errors.Add("Compiled $targetName instructions do not end with final overlay '$finalOverlaySource'")
                }

                if ($instructionSources.Count -ge 2 -and $finalOverlaySource -ceq $expectedOverlaySource) {
                    $overlayLines = @($finalOverlay -split "`n")
                    $lastH2Index = -1
                    for ($i = 0; $i -lt $overlayLines.Count; $i++) {
                        if ($overlayLines[$i] -cmatch '^## ') {
                            $lastH2Index = $i
                        }
                    }
                    if ($lastH2Index -lt 0) {
                        $errors.Add("Target '$targetName' instruction overlay '$finalOverlaySource' must contain at least one '## ' section")
                    } else {
                        $trailingBody = @(
                            for ($j = $lastH2Index + 1; $j -lt $overlayLines.Count; $j++) {
                                if (-not [string]::IsNullOrWhiteSpace($overlayLines[$j])) {
                                    $overlayLines[$j]
                                }
                            }
                        )
                        if ($trailingBody.Count -eq 0) {
                            $errors.Add("Target '$targetName' instruction overlay '$finalOverlaySource' appears truncated: final '## ' section has no body text")
                        }
                    }
                }

                $compiledBytes = [Text.Encoding]::UTF8.GetByteCount($compiled)
                if ($targetName -eq 'codex') { $codexInstructionBytes = $compiledBytes }
                if ($targetName -eq 'antigravity') { $antigravityInstructionBytes = $compiledBytes }
                if ($null -ne $maxBytes -and $compiledBytes -gt $maxBytes) {
                    $errors.Add("Compiled $targetName instructions exceed $maxBytes UTF-8 bytes: $compiledBytes")
                }
            } catch {
                $errors.Add("Cannot compile $targetName instructions: $($_.Exception.Message)")
            }
        }
    }

    if ($target.PSObject.Properties['modelInstructions']) {
        $errors.Add("Target '$targetName' declares a retired modelInstructions override; move personal rules to its overlay.")
    }

    foreach ($skillName in @($target.skills)) {
        [void]$declaredSkills.Add([string]$skillName)
    }

    $pluginsProperty = $target.PSObject.Properties['plugins']
    if ($pluginsProperty) {
        $plugins = $pluginsProperty.Value
        if ([string]::IsNullOrWhiteSpace([string]$plugins.destination)) {
            $errors.Add("Target '$targetName' plugins have no destination")
        }
        foreach ($pluginName in @($plugins.entries)) {
            [void]$declaredPlugins.Add("$targetName/$pluginName")
            if ([string]$plugins.destination -eq $skillsDestination -and $pluginName -in @($target.skills)) {
                $errors.Add("Target '$targetName' plugin '$pluginName' collides with a skill of the same name")
            }
            $pluginManifest = Join-Path $repositoryRoot "plugins\$targetName\$pluginName\.claude-plugin\plugin.json"
            if (-not (Test-Path -LiteralPath $pluginManifest -PathType Leaf)) {
                $errors.Add("Plugin '$targetName/$pluginName' has no .claude-plugin/plugin.json")
                continue
            }
            try {
                $nameProperty = (Get-Content -LiteralPath $pluginManifest -Raw | ConvertFrom-Json).PSObject.Properties['name']
                $manifestName = if ($nameProperty) { [string]$nameProperty.Value } else { '' }
            } catch {
                $manifestName = ''
            }
            if ($manifestName -cne $pluginName) {
                $errors.Add("Plugin directory '$targetName/$pluginName' does not match plugin.json name '$manifestName'")
            }
            $hooksFile = Join-Path $repositoryRoot "plugins\$targetName\$pluginName\hooks\hooks.json"
            try {
                $modulesProperty = (Get-Content -LiteralPath $hooksFile -Raw -ErrorAction Stop | ConvertFrom-Json).PSObject.Properties['modules']
                $modules = @(if ($modulesProperty) { $modulesProperty.Value })
            } catch {
                $modules = @()
            }
            if ($modules.Count -eq 0) {
                $errors.Add("Plugin '$targetName/$pluginName' has no hooks/hooks.json modules entry")
            }
            foreach ($module in $modules) {
                if (-not (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $hooksFile) ([string]$module)) -PathType Leaf)) {
                    $errors.Add("Plugin '$targetName/$pluginName' hooks module does not exist: $module")
                }
            }
        }
    }

        $activeHookIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        if ($target.PSObject.Properties.Name -contains 'hooks') {
            $hooksDestination = [string]$target.hooks.destination
            if ([string]::IsNullOrWhiteSpace($hooksDestination)) {
                $errors.Add("Target '$targetName' hooks have no destination")
            } elseif ([IO.Path]::IsPathRooted($hooksDestination) -or $hooksDestination -match '(^|[\\/])\.\.([\\/]|$)') {
                $errors.Add("Target '$targetName' hooks destination must be a safe relative path: $hooksDestination")
            }
            $handlerFormat = if ($target.hooks.PSObject.Properties.Name -contains 'handlerFormat') {
                [string]$target.hooks.handlerFormat
            } else {
                'codex'
            }
            if ($handlerFormat -notin @('codex', 'claude', 'antigravity')) {
                $errors.Add("Target '$targetName' hooks have unsupported handlerFormat '$handlerFormat'")
            }
            $bundlePrefixForHooks = if ($pluginBundleProperty -and $pluginBundleProperty.Value -and -not [string]::IsNullOrWhiteSpace([string]$pluginBundleProperty.Value.root)) {
                ([string]$pluginBundleProperty.Value.root).TrimEnd('/', '\').Replace('\', '/') + '/'
            } else {
                $null
            }
            $hooksDestInBundle = (-not [string]::IsNullOrWhiteSpace($bundlePrefixForHooks)) -and
                $hooksDestination.Replace('\', '/').StartsWith($bundlePrefixForHooks, [StringComparison]::OrdinalIgnoreCase)
            foreach ($entry in @($target.hooks.entries)) {
                foreach ($field in @('id', 'event', 'source', 'script', 'timeout')) {
                    if ([string]::IsNullOrWhiteSpace([string]$entry.$field)) {
                        $errors.Add("Target '$targetName' hook entry has no $field")
                    }
                }
                if ($handlerFormat -eq 'antigravity') {
                    $hookNameProp = $entry.PSObject.Properties['hookName']
                    $hookNameValue = if ($hookNameProp) { [string]$hookNameProp.Value } else { '' }
                    if ([string]::IsNullOrWhiteSpace($hookNameValue)) {
                        $errors.Add("Target '$targetName' antigravity hook '$($entry.id)' has no hookName")
                    }
                }
                if (-not [string]::IsNullOrWhiteSpace([string]$entry.id) -and -not $activeHookIds.Add([string]$entry.id)) {
                    $errors.Add("Target '$targetName' has duplicate hook id '$($entry.id)'")
                }
                if ([int]$entry.timeout -le 0) {
                    $errors.Add("Target '$targetName' hook '$($entry.id)' must have a positive timeout")
                }
                if ($entry.PSObject.Properties.Name -contains 'async' -and $entry.async -isnot [bool]) {
                    $errors.Add("Target '$targetName' hook '$($entry.id)' async value must be boolean")
                }
                if ([string]$entry.event -notin $supportedHookEvents) {
                    $errors.Add("Target '$targetName' hook '$($entry.id)' has unsupported event '$($entry.event)'")
                }
                if ([string]$entry.event -eq 'SessionEnd' -and [int]$entry.timeout -gt 3) {
                    $errors.Add("Target '$targetName' SessionEnd hook '$($entry.id)' exceeds Codex's three-second limit")
                }
                $scriptPathValue = [string]$entry.script
                if (-not [string]::IsNullOrWhiteSpace($scriptPathValue) -and
                    ([IO.Path]::IsPathRooted($scriptPathValue) -or $scriptPathValue -match '(^|[\\/])\.\.([\\/]|$)')) {
                    $errors.Add("Target '$targetName' hook '$($entry.id)' script must be a safe relative path: $scriptPathValue")
                } elseif ($hooksDestInBundle -and -not $scriptPathValue.Replace('\', '/').StartsWith($bundlePrefixForHooks, [StringComparison]::OrdinalIgnoreCase)) {
                    $errors.Add("Target '$targetName' bundle hook '$($entry.id)' script must reside inside pluginBundle root '$bundlePrefixForHooks': $scriptPathValue")
                }
                $hookScript = Join-Path $repositoryRoot ([string]$entry.source)
                if (-not (Test-Path -LiteralPath $hookScript -PathType Leaf)) {
                    $errors.Add("Target '$targetName' hook script does not exist: $($entry.source)")
                }
            }
        }

        $retiredSkillsProp = $target.PSObject.Properties['retiredSkills']
        if ($retiredSkillsProp) {
            $retiredSkillSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($retiredSkill in @($retiredSkillsProp.Value)) {
                $retiredName = [string]$retiredSkill
                if ([string]::IsNullOrWhiteSpace($retiredName) -or $retiredName -match '[\\/]' -or $retiredName -eq '.' -or $retiredName -eq '..') {
                    $errors.Add("Target '$targetName' retiredSkills entry must be a safe single-segment skill name: '$retiredName'")
                } elseif (-not $retiredSkillSet.Add($retiredName)) {
                    $errors.Add("Target '$targetName' has duplicate retiredSkills entry '$retiredName'")
                } elseif ($retiredName -in @($target.skills)) {
                    $errors.Add("Target '$targetName' retiredSkills entry '$retiredName' is also declared in active skills")
                }
            }
        }

        $retiredHooksProp = $target.PSObject.Properties['retiredHooks']
        if ($retiredHooksProp -and $null -ne $retiredHooksProp.Value) {
            $retiredHooks = $retiredHooksProp.Value
            $retiredDest = [string]$retiredHooks.destination
            if ([string]::IsNullOrWhiteSpace($retiredDest)) {
                $errors.Add("Target '$targetName' retiredHooks has no destination")
            } elseif ([IO.Path]::IsPathRooted($retiredDest) -or $retiredDest -match '(^|[\\/])\.\.([\\/]|$)') {
                $errors.Add("Target '$targetName' retiredHooks destination must be a safe relative path: $retiredDest")
            }
            $retiredFormat = if ($retiredHooks.PSObject.Properties.Name -contains 'handlerFormat') {
                [string]$retiredHooks.handlerFormat
            } else {
                'codex'
            }
            if ($retiredFormat -notin @('codex', 'claude', 'antigravity')) {
                $errors.Add("Target '$targetName' retiredHooks has unsupported handlerFormat '$retiredFormat'")
            }
            $bundlePrefixForRetired = if ($pluginBundleProperty -and $pluginBundleProperty.Value -and -not [string]::IsNullOrWhiteSpace([string]$pluginBundleProperty.Value.root)) {
                ([string]$pluginBundleProperty.Value.root).TrimEnd('/', '\').Replace('\', '/') + '/'
            } else {
                $null
            }
            $retiredDestInBundle = (-not [string]::IsNullOrWhiteSpace($bundlePrefixForRetired)) -and
                $retiredDest.Replace('\', '/').StartsWith($bundlePrefixForRetired, [StringComparison]::OrdinalIgnoreCase)
            $retiredHookIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($entry in @($retiredHooks.entries)) {
                foreach ($field in @('id', 'script')) {
                    if ([string]::IsNullOrWhiteSpace([string]$entry.$field)) {
                        $errors.Add("Target '$targetName' retiredHooks entry has no $field")
                    }
                }
                if ($retiredFormat -eq 'antigravity') {
                    $hookNameProp = $entry.PSObject.Properties['hookName']
                    $hookNameValue = if ($hookNameProp) { [string]$hookNameProp.Value } else { '' }
                    if ([string]::IsNullOrWhiteSpace($hookNameValue)) {
                        $errors.Add("Target '$targetName' antigravity retired hook '$($entry.id)' has no hookName")
                    }
                }
                if (-not [string]::IsNullOrWhiteSpace([string]$entry.id)) {
                    if (-not $retiredHookIds.Add([string]$entry.id)) {
                        $errors.Add("Target '$targetName' has duplicate retired hook id '$($entry.id)'")
                    }
                    if ($activeHookIds.Contains([string]$entry.id)) {
                        $errors.Add("Target '$targetName' retired hook id '$($entry.id)' is also declared in active hooks")
                    }
                }
                $retiredScript = [string]$entry.script
                if (-not [string]::IsNullOrWhiteSpace($retiredScript) -and
                    ([IO.Path]::IsPathRooted($retiredScript) -or $retiredScript -match '(^|[\\/])\.\.([\\/]|$)')) {
                    $errors.Add("Target '$targetName' retired hook '$($entry.id)' script must be a safe relative path: $retiredScript")
                } elseif ($retiredDestInBundle -and -not $retiredScript.Replace('\', '/').StartsWith($bundlePrefixForRetired, [StringComparison]::OrdinalIgnoreCase)) {
                    $errors.Add("Target '$targetName' bundle retired hook '$($entry.id)' script must reside inside pluginBundle root '$bundlePrefixForRetired': $retiredScript")
                }
            }
        }
}

# Codex 0.172.0 loads global ~/.codex/AGENTS.md and repository AGENTS.md
# separately under the 32,768-byte project_doc_max_bytes limit. Enforce the
# limit per individual source and on the compiled global file; keep the sum
# informational in JSON output.
if ($manifest.targets.PSObject.Properties['codex']) {
    foreach ($source in @('AGENTS.md') + @($manifest.targets.codex.instructions.sources)) {
        $path = Join-Path $repositoryRoot $source
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            if ([IO.File]::ReadAllBytes($path).Length -gt $codexDiscoveryLimit) {
                $errors.Add("Codex AGENTS source exceeds $codexDiscoveryLimit UTF-8 bytes: $source")
            }
        }
    }
    if ($null -ne $codexInstructionBytes) {
        if ($codexInstructionBytes -gt $codexDiscoveryLimit) {
            $errors.Add("Compiled Codex AGENTS.md exceeds $codexDiscoveryLimit UTF-8 bytes: $codexInstructionBytes")
        }
        $repoAgentsPath = Join-Path $repositoryRoot 'AGENTS.md'
        if (Test-Path -LiteralPath $repoAgentsPath -PathType Leaf) {
            $combinedCodexInstructionBytes = [IO.File]::ReadAllBytes($repoAgentsPath).Length + $codexInstructionBytes
        }
    }
}

foreach ($skillName in $declaredSkills) {
    $skillRoot = Join-Path $repositoryRoot "skills\$skillName"
    $skillFile = Join-Path $skillRoot 'SKILL.md'
    if (-not (Test-Path -LiteralPath $skillFile -PathType Leaf)) {
        $errors.Add("Skill '$skillName' has no SKILL.md")
        continue
    }

    foreach ($file in Get-ChildItem -LiteralPath $skillRoot -Recurse -File -Filter '*.md') {
        [void]$markdownFiles.Add($file.FullName)
    }

    # Frontmatter limits follow Anthropic's skill authoring rules. The reserved
    # words apply only where Claude Code loads the skill; Codex, Copilot, and
    # Antigravity skills may name the Claude tool they wrap.
    try {
        $frontmatter = Get-SkillFrontmatter -Path $skillFile
    } catch {
        $errors.Add("Skill '$skillName' frontmatter is unsupported: $($_.Exception.Message)")
        $frontmatter = $null
    }
    $name = if ($frontmatter -and $frontmatter.PSObject.Properties['name']) { [string]$frontmatter.name } else { '' }
    $description = if ($frontmatter -and $frontmatter.PSObject.Properties['description']) { [string]$frontmatter.description } else { '' }
    if ([string]::IsNullOrWhiteSpace($name)) {
        $errors.Add("Skill '$skillName' has no parseable frontmatter name")
    } elseif ($name -cne $skillName) {
        $errors.Add("Skill directory '$skillName' does not match frontmatter name '$name'")
    } elseif ($name.Length -gt 64 -or $name -cnotmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') {
        $errors.Add("Skill '$skillName' name must be at most 64 lowercase letters, digits, and single hyphens")
    } elseif ($manifest.targets.PSObject.Properties['claude'] -and
        $skillName -in @($manifest.targets.claude.skills) -and $name -match 'anthropic|claude') {
        $errors.Add("Claude-deployed skill '$skillName' name contains a reserved word")
    }
    if ([string]::IsNullOrWhiteSpace($description)) {
        $errors.Add("Skill '$skillName' has no frontmatter description")
    } elseif ($description.Length -gt 1024) {
        $errors.Add("Skill '$skillName' description exceeds 1024 characters")
    }
    if ("$name $description" -match '<[A-Za-z/][^>]*>') {
        $errors.Add("Skill '$skillName' frontmatter contains an XML tag")
    }

    $agentsRoot = Join-Path $skillRoot 'agents'
    if (Test-Path -LiteralPath $agentsRoot -PathType Container) {
        foreach ($agentFile in Get-ChildItem -LiteralPath $agentsRoot -File -Filter '*.md' -Force) {
            $agentTargetName = [IO.Path]::GetFileNameWithoutExtension($agentFile.Name)
            if ($agentTargetName -cnotin $targetNames) {
                $errors.Add("Skill '$skillName' has overlay for unknown target '$agentTargetName': skills/$skillName/agents/$($agentFile.Name)")
            }
        }
        foreach ($agentDirectory in Get-ChildItem -LiteralPath $agentsRoot -Directory -Force) {
            if ($agentDirectory.Name -cnotmatch '^([a-z0-9-]+)-references$' -or $Matches[1] -cnotin $targetNames) {
                $errors.Add("Skill '$skillName' has invalid agents subdirectory: skills/$skillName/agents/$($agentDirectory.Name)")
            }
        }
    }

    # Partial reads must still reveal a long reference's scope.
    $referenceRoots = [Collections.Generic.List[string]]::new()
    $sharedReferenceRoot = Join-Path $skillRoot 'references'
    if (Test-Path -LiteralPath $sharedReferenceRoot -PathType Container) {
        $referenceRoots.Add($sharedReferenceRoot)
    }
    if (Test-Path -LiteralPath $agentsRoot -PathType Container) {
        foreach ($agentDirectory in Get-ChildItem -LiteralPath $agentsRoot -Directory -Force) {
            if ($agentDirectory.Name -cmatch '^[a-z0-9-]+-references$') {
                $referenceRoots.Add($agentDirectory.FullName)
            }
        }
    }
    foreach ($referenceRoot in $referenceRoots) {
        foreach ($reference in Get-ChildItem -LiteralPath $referenceRoot -Recurse -File -Filter '*.md') {
            $lines = @(Get-Content -LiteralPath $reference.FullName)
            $firstSection = $lines | Where-Object { $_ -match '^## ' } | Select-Object -First 1
            if ($lines.Count -gt 100 -and $firstSection -notmatch '^## Contents\s*$') {
                $relativeReference = [IO.Path]::GetRelativePath($repositoryRoot, $reference.FullName).Replace('\', '/')
                $errors.Add("Reference over 100 lines needs '## Contents' as its first section: $relativeReference")
            }
        }
    }
}

foreach ($targetName in $targetNames) {
    $target = $manifest.targets.PSObject.Properties[$targetName].Value
    foreach ($skillName in @($target.skills)) {
        $skillRoot = Join-Path $repositoryRoot "skills\$skillName"
        $skillFile = Join-Path $skillRoot 'SKILL.md'
        if (-not (Test-Path -LiteralPath $skillFile -PathType Leaf)) { continue }
        try {
            $skillMap = Get-CustomizationSkillContentMap -SkillRoot $skillRoot -TargetName $targetName
            if (-not $skillMap.ContainsKey('SKILL.md')) {
                $errors.Add("Composed skill '$skillName' for target '$targetName' is missing SKILL.md")
                continue
            }
            $skillEntry = $skillMap['SKILL.md']
            $composedText = if ($skillEntry.Kind -eq 'Text') {
                [string]$skillEntry.Content
            } else {
                [IO.File]::ReadAllText($skillEntry.SourcePath)
            }
            Test-DeployedSkillReferences -Text $composedText -Source "skills/$skillName/SKILL.md" -TargetName $targetName
            $composedFrontmatter = Get-SkillFrontmatterFromText -Text $composedText -SourceLabel "skills/$skillName/SKILL.md ($targetName)"
            $composedName = if ($composedFrontmatter -and $composedFrontmatter.PSObject.Properties['name']) { [string]$composedFrontmatter.name } else { '' }
            $composedDescription = if ($composedFrontmatter -and $composedFrontmatter.PSObject.Properties['description']) { [string]$composedFrontmatter.description } else { '' }
            if ($composedName -cne $skillName -or [string]::IsNullOrWhiteSpace($composedDescription)) {
                $errors.Add("Composed SKILL.md for target '$targetName' skill '$skillName' has invalid frontmatter")
            }
        } catch {
            $errors.Add("Composed SKILL.md for target '$targetName' skill '$skillName' failed frontmatter check: $($_.Exception.Message)")
        }
    }
}

foreach ($skillName in $actualSkills) {
    if (-not $declaredSkills.Contains($skillName)) {
        $errors.Add("Undeclared skill directory: $skillName")
    }
}
$pluginsRoot = Join-Path $repositoryRoot 'plugins'
if (Test-Path -LiteralPath $pluginsRoot -PathType Container) {
    foreach ($targetDirectory in Get-ChildItem -LiteralPath $pluginsRoot -Directory -Force) {
        foreach ($pluginDirectory in Get-ChildItem -LiteralPath $targetDirectory.FullName -Directory -Force) {
            $pluginKey = $targetDirectory.Name + '/' + $pluginDirectory.Name
            if (-not $declaredPlugins.Contains($pluginKey)) {
                $errors.Add("Undeclared plugin directory: plugins/$pluginKey")
            }
        }
    }
}

$slugCache = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($file in $markdownFiles | Sort-Object) {
    $relativeFile = [IO.Path]::GetRelativePath($repositoryRoot, $file).Replace('\', '/')
    $linkParams = @{ Path = $file }
    $anchorParams = @{ Path = $file; SlugCache = $slugCache }
    # Skill target overlays under skills/<name>/agents/<target>.md are composed
    # into skills/<name>/SKILL.md, so their relative links resolve from the skill root.
    if ($relativeFile -match '^skills/([^/]+)/agents/[^/]+\.md$') {
        $skillRootForLinks = Join-Path $repositoryRoot ("skills\" + $Matches[1])
        $linkParams['BaseDirectory'] = $skillRootForLinks
        $anchorParams['BaseDirectory'] = $skillRootForLinks
        $anchorParams['ComposedIntoPath'] = Join-Path $skillRootForLinks 'SKILL.md'
    }
    foreach ($missing in Get-MissingMarkdownFileLink @linkParams) {
        $relativeSource = [IO.Path]::GetRelativePath($repositoryRoot, $missing.Source).Replace('\', '/')
        $errors.Add("Missing local Markdown link: $relativeSource -> $($missing.Target)")
    }
    foreach ($missingAnchor in Get-MissingMarkdownAnchorLink @anchorParams) {
        $relativeSource = [IO.Path]::GetRelativePath($repositoryRoot, $missingAnchor.Source).Replace('\', '/')
        $errors.Add("Missing local Markdown anchor: $relativeSource -> $($missingAnchor.Target)")
    }

    if ($relativeFile -like 'packages/sdlc/*') {
        $selection = (Join-Path $packageRoot 'sdlc') + [IO.Path]::DirectorySeparatorChar
        $html = (ConvertFrom-Markdown -LiteralPath $file).Html
        foreach ($link in Get-HtmlAnchorHrefValues -Html $html) {
            if ($link -match '^(https?://|#)') { continue }
            $path = [Uri]::UnescapeDataString(($link -split '[?#]', 2)[0])
            $folder = Split-Path -Parent $file
            if ($path -match '^[a-z][a-z0-9+.-]*:' -or [IO.Path]::IsPathRooted($path) -or
                -not [IO.Path]::GetFullPath($path, $folder).StartsWith($selection, [StringComparison]::Ordinal)) {
                $errors.Add("Link leaves SDLC package: $relativeFile -> $link")
            }
        }
    }

    if ($relativeFile -match '^skills/([^/]+)/(.+)$') {
        $sourceSkillName = $Matches[1]
        $sourceSkillSubPath = $Matches[2]
        $linkBaseDirectory = if ($linkParams.ContainsKey('BaseDirectory')) {
            $linkParams['BaseDirectory']
        } else {
            Split-Path -Parent $file
        }
        $renderedHtml = (ConvertFrom-Markdown -LiteralPath $file).Html
        foreach ($link in Get-HtmlAnchorHrefValues -Html $renderedHtml) {
            if ($link -match '^(?:[a-z][a-z0-9+.-]*:|[/\\]|#)') { continue }
            $linkTarget = [Uri]::UnescapeDataString(($link -split '[?#]', 2)[0])
            if ([string]::IsNullOrWhiteSpace($linkTarget) -or [IO.Path]::IsPathRooted($linkTarget)) { continue }
            $resolvedTarget = [IO.Path]::GetFullPath((Join-Path $linkBaseDirectory $linkTarget))
            $relativeResolvedTarget = [IO.Path]::GetRelativePath($repositoryRoot, $resolvedTarget).Replace('\', '/')
            if ($relativeResolvedTarget -match '^skills/([^/]+)/agents/([a-z0-9-]+)-references(?:/.*)?$') {
                $targetSkillName = $Matches[1]
                $refTargetName = $Matches[2]
                $isAllowedSource = ($targetSkillName -ceq $sourceSkillName) -and (
                    $sourceSkillSubPath -ceq "agents/$refTargetName.md" -or
                    $sourceSkillSubPath.StartsWith("agents/$refTargetName-references/", [StringComparison]::Ordinal)
                )
                if (-not $isAllowedSource) {
                    $errors.Add("Disallowed link to target-specific skill reference: $relativeFile -> $linkTarget (target '$refTargetName' references may only be linked from skills/$targetSkillName/agents/$refTargetName.md or skills/$targetSkillName/agents/$refTargetName-references/)")
                }
            }
        }
    }
}

$managedScanTargets = @(
    'AGENTS.md',
    'CLAUDE.md',
    'README.md',
    'SECURITY.md',
    'config\manifest.json',
    '.github',
    'scripts',
    'docs',
    'global',
    'skills',
    'plugins',
    'hooks',
    'packages',
    'tests'
)
$forbiddenExtensions = @('.jsonl', '.log', '.key', '.pem')
$hazardPattern = '(?i)(gh[opsu]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9]{20,}|-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----|C:[\\/]Users[\\/](?!<|example\b|user\b|name\b)[^\\/\s"''`>]+|[A-Z]:[\\/]Projects[\\/])'
$managedFiles = @(foreach ($scanTarget in $managedScanTargets) {
    $fullPath = Join-Path $repositoryRoot $scanTarget
    if (Test-Path -LiteralPath $fullPath -PathType Leaf) {
        Get-Item -LiteralPath $fullPath -Force
    } elseif (Test-Path -LiteralPath $fullPath -PathType Container) {
        Get-ChildItem -LiteralPath $fullPath -Recurse -File -Force
    }
})
# Recognize shell commands and argument lists such as spawn('codex', ['app-server']).
# The prefix distinguishes a quoted launch from a diagnostic label returned as text.
$launch = '(?:^|[;&|=({\[,]|(?:exec|call|env|Start-Process)\s+)\s*[''"`]?(?:[^\s''"`]*[\\/])?'
$argument = '(?:\.(?:exe|cmd|bat))?[''"`]?\s*(?:,\s*\[?\s*|\s+)[''"`]?'
$transport = "(?im)$launch(?:codex$($argument)app-server|claude$($argument)(?:-p|--print))\b|\b(?:Invoke-ClaudeRunner|codex-app-review\.mjs)\b"
foreach ($file in $managedFiles) {
    if ($file.Extension -in $forbiddenExtensions) {
        $errors.Add("Forbidden managed-source file type: $($file.FullName)")
        continue
    }

    $content = Get-Content -LiteralPath $file.FullName -Raw
    $relative = [IO.Path]::GetRelativePath($repositoryRoot, $file.FullName).Replace('\', '/')
    if ($relative -match '^skills/(?!agent-delegation/)' -and $relative -notmatch '/(?:tests?|__tests__)/' -and
        $file.Name -notmatch '(?:^test_|[.-](?:tests?|spec)\.)' -and
        ($file.Extension -match '^\.(?:[cm]?[jt]sx?|ps1|psm1|py|sh|bash|zsh|cmd|bat|rb|pl|go|rs)$' -or $content -match '^#!') -and
        ($content -replace '(?m)^\s*(?:#|//).*$', '') -match $transport) {
        $errors.Add("Duplicate CLI transport in $relative. Use agent-delegation.")
    }
    if ($content -match $hazardPattern) {
        $errors.Add("Possible credential or personal absolute path in: $($file.FullName)")
    }
}

$campaignPolicyTest = Join-Path $repositoryRoot 'tests\CampaignCustomization.Tests.ps1'
if (-not (Test-Path -LiteralPath $campaignPolicyTest -PathType Leaf)) {
    $errors.Add('Missing campaign customization policy test.')
} else {
    $campaignTestFailed = $false
    try {
        $campaignTestOutput = @(& pwsh -NoProfile -File $campaignPolicyTest 2>&1)
        $campaignTestFailed = $LASTEXITCODE -ne 0
    } catch {
        $campaignTestOutput = @($_.Exception.Message)
        $campaignTestFailed = $true
    }
    if ($campaignTestFailed) {
        $errors.Add('Campaign customization policy test failed: ' + ($campaignTestOutput -join ' '))
    }
}

if ($errors.Count -gt 0) {
    $errors | ForEach-Object { Write-Error $_ -ErrorAction Continue }
    exit 1
}

[pscustomobject]@{
    repository = $repositoryRoot
    schemaVersion = $manifest.schemaVersion
    targets = $targetNames.Count
    skills = $declaredSkills.Count
    plugins = $declaredPlugins.Count
    managedSourceFiles = $managedFiles.Count
    codexInstructionBytes = $codexInstructionBytes
    combinedCodexInstructionBytes = $combinedCodexInstructionBytes
    antigravityInstructionBytes = $antigravityInstructionBytes
    result = 'Valid'
} | ConvertTo-Json -Depth 4
