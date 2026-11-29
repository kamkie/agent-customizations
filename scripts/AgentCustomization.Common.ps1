Set-StrictMode -Version Latest

function Get-CustomizationRepositoryRoot {
    return (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
}

function Get-CustomizationManifest {
    $path = Join-Path (Get-CustomizationRepositoryRoot) 'config\manifest.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Customization manifest not found: $path"
    }

    $manifest = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
    if ($manifest.schemaVersion -ne 5) {
        throw "Unsupported customization manifest schema: $($manifest.schemaVersion)"
    }
    return $manifest
}

function Get-CustomizationTargetNames {
    param([ValidateSet('All', 'Codex', 'Claude', 'Copilot', 'Antigravity')][string]$Target = 'All')

    if ($Target -eq 'All') { return @('codex', 'claude', 'copilot', 'antigravity') }
    return @($Target.ToLowerInvariant())
}

function Get-MissingMarkdownFileLink {
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$BaseDirectory
    )

    # Rendering keeps fenced and inline code examples out of the anchor list.
    $html = (ConvertFrom-Markdown -LiteralPath $Path).Html
    $baseDir = if ([string]::IsNullOrWhiteSpace($BaseDirectory)) { Split-Path -Parent $Path } else { $BaseDirectory }
    foreach ($anchor in [regex]::Matches($html, '<a\b[^>]*\bhref="([^"]*)"')) {
        $link = [Net.WebUtility]::HtmlDecode($anchor.Groups[1].Value)
        if ($link -match '^(?:[a-z][a-z0-9+.-]*:|[/\\]|#)') { continue }

        # Split before decoding so an encoded # remains part of the filename.
        $target = [Uri]::UnescapeDataString(($link -split '[?#]', 2)[0])
        if ([string]::IsNullOrWhiteSpace($target) -or [IO.Path]::IsPathRooted($target)) { continue }
        $destination = Join-Path $baseDir $target
        if (-not (Test-Path -LiteralPath $destination)) {
            [pscustomobject]@{ Source = $Path; Target = $target }
        }
    }
}

function Get-MarkdownHeadingSlugs {
    param([Parameter(Mandatory)][string]$Path)

    $slugs = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return ,$slugs }

    $html = (ConvertFrom-Markdown -LiteralPath $Path).Html
    $githubCounts = [Collections.Generic.Dictionary[string, int]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($heading in [regex]::Matches($html, '<h([1-6])([^>]*)>(.*?)</h\1>', [Text.RegularExpressions.RegexOptions]::Singleline)) {
        $attrs = $heading.Groups[2].Value
        $idMatch = [regex]::Match($attrs, '\bid="([^"]+)"')
        if ($idMatch.Success) {
            [void]$slugs.Add([Net.WebUtility]::HtmlDecode($idMatch.Groups[1].Value))
        }

        # GitHub-flavored heading slugs preserve leading digits and per-space hyphens.
        $innerText = [Net.WebUtility]::HtmlDecode(([regex]::Replace($heading.Groups[3].Value, '<[^>]+>', ''))).Trim().ToLowerInvariant()
        $githubBase = [regex]::Replace($innerText, '[^\p{L}\p{N}\s_-]', '')
        $githubBase = [regex]::Replace($githubBase, '\s', '-')
        if (-not [string]::IsNullOrWhiteSpace($githubBase)) {
            if ($githubCounts.ContainsKey($githubBase)) {
                $count = $githubCounts[$githubBase]
                $githubCounts[$githubBase] = $count + 1
                [void]$slugs.Add("$githubBase-$count")
            } else {
                $githubCounts[$githubBase] = 1
                [void]$slugs.Add($githubBase)
            }
        }
    }

    foreach ($named in [regex]::Matches($html, '<[a-z][a-z0-9]*\b[^>]*\b(?:id|name)="([^"]+)"', [Text.RegularExpressions.RegexOptions]::IgnoreCase)) {
        [void]$slugs.Add([Net.WebUtility]::HtmlDecode($named.Groups[1].Value))
    }

    return ,$slugs
}

function Get-MissingMarkdownAnchorLink {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Collections.IDictionary]$SlugCache,
        [string]$BaseDirectory,
        [string]$ComposedIntoPath
    )

    $html = (ConvertFrom-Markdown -LiteralPath $Path).Html
    $baseDir = if ([string]::IsNullOrWhiteSpace($BaseDirectory)) { Split-Path -Parent $Path } else { $BaseDirectory }
    $cache = if ($SlugCache) { $SlugCache } else { [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase) }
    foreach ($anchor in [regex]::Matches($html, '<a\b[^>]*\bhref="([^"]*)"')) {
        $link = [Net.WebUtility]::HtmlDecode($anchor.Groups[1].Value)
        if ($link -match '^(?:[a-z][a-z0-9+.-]*:|[/\\])') { continue }

        $hashIndex = $link.IndexOf('#')
        if ($hashIndex -lt 0) { continue }

        $rawFilePart = $link.Substring(0, $hashIndex)
        $rawFragment = $link.Substring($hashIndex + 1)
        if ([string]::IsNullOrWhiteSpace($rawFragment)) { continue }

        $fragment = [Uri]::UnescapeDataString($rawFragment)
        $isSelfAnchor = [string]::IsNullOrWhiteSpace($rawFilePart)
        $targetPath = if ($isSelfAnchor) {
            [IO.Path]::GetFullPath($Path)
        } else {
            $filePart = [Uri]::UnescapeDataString(($rawFilePart -split '\?', 2)[0])
            if ([string]::IsNullOrWhiteSpace($filePart) -or [IO.Path]::IsPathRooted($filePart)) { continue }
            [IO.Path]::GetFullPath((Join-Path $baseDir $filePart))
        }

        if (-not (Test-Path -LiteralPath $targetPath -PathType Leaf)) { continue }
        if ([IO.Path]::GetExtension($targetPath) -notin @('.md', '.markdown')) { continue }

        if (-not ([Collections.IDictionary]$cache).Contains($targetPath)) {
            $cache[$targetPath] = Get-MarkdownHeadingSlugs -Path $targetPath
        }
        $slugs = $cache[$targetPath]
        $found = $slugs.Contains($fragment)
        if (-not $found -and $isSelfAnchor -and -not [string]::IsNullOrWhiteSpace($ComposedIntoPath) -and (Test-Path -LiteralPath $ComposedIntoPath -PathType Leaf)) {
            $composedFull = [IO.Path]::GetFullPath($ComposedIntoPath)
            if (-not ([Collections.IDictionary]$cache).Contains($composedFull)) {
                $cache[$composedFull] = Get-MarkdownHeadingSlugs -Path $composedFull
            }
            $found = $cache[$composedFull].Contains($fragment)
        }
        if (-not $found) {
            [pscustomobject]@{
                Source = $Path
                Target = $link
                TargetPath = $targetPath
                Anchor = $fragment
            }
        }
    }
}

function Get-SkillFrontmatterFromText {
    param(
        [Parameter(Mandatory)][string]$Text,
        [string]$SourceLabel = '<memory>'
    )

    # Skills use single-line scalar frontmatter. Reject any other YAML so that
    # checks and routing catalogs never see a value different from the deployed one.
    $normalized = $Text.Replace("`r`n", "`n")
    $match = [regex]::Match($normalized, '\A---\n(.*?)\n---(?:\n|\z)', [Text.RegularExpressions.RegexOptions]::Singleline)
    if (-not $match.Success) { throw "No frontmatter block opens $SourceLabel" }
    $fields = [ordered]@{}
    foreach ($line in $match.Groups[1].Value -split "`n") {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $field = [regex]::Match($line, '^([A-Za-z][\w-]*):[ \t]*(.*?)[ \t]*$')
        if (-not $field.Success) { throw "Unsupported frontmatter line in ${SourceLabel}: $line" }
        $key = $field.Groups[1].Value
        $value = $field.Groups[2].Value
        if ($value -match '^[>|]') {
            throw "Block scalar for '$key' is unsupported in $SourceLabel"
        } elseif ($value.StartsWith('"')) {
            # Only \" and \\ are supported; other YAML escapes would need YAML decoding.
            $quoted = [regex]::Match($value, '^"((?:[^"\\]|\\["\\])*)"$')
            if (-not $quoted.Success) { throw "Malformed or unsupported double-quoted '$key' in $SourceLabel" }
            $value = [regex]::Replace($quoted.Groups[1].Value, '\\(["\\])', '$1')
        } elseif ($value.StartsWith("'")) {
            $quoted = [regex]::Match($value, "^'((?:[^']|'')*)'$")
            if (-not $quoted.Success) { throw "Malformed single-quoted '$key' in $SourceLabel" }
            $value = $quoted.Groups[1].Value.Replace("''", "'")
        }
        $fields[$key] = $value
    }
    return [pscustomobject]$fields
}

function Get-SkillFrontmatter {
    param([Parameter(Mandatory)][string]$Path)

    return Get-SkillFrontmatterFromText -Text ([IO.File]::ReadAllText($Path)) -SourceLabel $Path
}

function Get-CustomizationTarget {
    param([Parameter(Mandatory)][string]$Name)

    $manifest = Get-CustomizationManifest
    $property = $manifest.targets.PSObject.Properties[$Name]
    if (-not $property) { throw "Unknown customization target: $Name" }
    return $property.Value
}

function Resolve-CustomizationHome {
    param(
        [Parameter(Mandatory)][string]$TargetName,
        [string]$HomePath
    )

    $target = Get-CustomizationTarget -Name $TargetName
    if ([string]::IsNullOrWhiteSpace($HomePath)) {
        $environmentValue = [Environment]::GetEnvironmentVariable([string]$target.homeEnvironmentVariable)
        $HomePath = if ($environmentValue) {
            $environmentValue
        } else {
            Join-Path $HOME ([string]$target.defaultHomeDirectory)
        }
    }

    return [IO.Path]::GetFullPath($HomePath)
}

function Get-RelativeFileMap {
    param(
        [Parameter(Mandatory)][string]$Root,
        [string]$ExcludePrefix
    )

    $map = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
        return $map
    }

    foreach ($file in Get-ChildItem -LiteralPath $Root -Recurse -File -Force) {
        $relative = [IO.Path]::GetRelativePath($Root, $file.FullName).Replace('\', '/')
        if ($ExcludePrefix -and $relative.StartsWith($ExcludePrefix, [StringComparison]::OrdinalIgnoreCase)) { continue }
        $map[$relative] = $file.FullName
    }
    return $map
}

# Claude Code writes plugin type declarations into a loaded plugin's folder;
# they are generated per engine build, not reviewed source.
$CustomizationPluginGeneratedPrefix = '.claude-plugin/types/'

# Skills and plugins are deployed under the target home; skills are target-filtered and composed.
function Get-CustomizationDirectoryItems {
    param([Parameter(Mandatory)][string]$TargetName)

    $repositoryRoot = Get-CustomizationRepositoryRoot
    $target = Get-CustomizationTarget -Name $TargetName
    $skillsDestination = if ($null -ne $target.PSObject.Properties['skillsDestination'] -and
        -not [string]::IsNullOrWhiteSpace([string]$target.skillsDestination)) {
        [string]$target.skillsDestination
    } else {
        'skills'
    }
    foreach ($skillName in @($target.skills)) {
        [pscustomobject]@{
            Kind = 'Skill'
            Name = [string]$skillName
            Source = Join-Path $repositoryRoot "skills\$skillName"
            Destination = Join-Path $skillsDestination $skillName
            ExcludePrefix = $null
        }
    }
    if ($null -ne $target.PSObject.Properties['plugins']) {
        foreach ($pluginName in @($target.plugins.entries)) {
            [pscustomobject]@{
                Kind = 'Plugin'
                Name = [string]$pluginName
                Source = Join-Path $repositoryRoot "plugins\$TargetName\$pluginName"
                Destination = Join-Path ([string]$target.plugins.destination) $pluginName
                ExcludePrefix = $CustomizationPluginGeneratedPrefix
            }
        }
    }
}

function Get-CustomizationSkillContentMap {
    param(
        [Parameter(Mandatory)][string]$SkillRoot,
        [Parameter(Mandatory)][string]$TargetName
    )

    $map = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    if (-not (Test-Path -LiteralPath $SkillRoot -PathType Container)) {
        return $map
    }

    $targetKey = $TargetName.ToLowerInvariant()
    $overlayPath = Join-Path $SkillRoot "agents\$targetKey.md"
    $hasOverlay = Test-Path -LiteralPath $overlayPath -PathType Leaf
    $allowedReferencesPrefix = "$targetKey-references/"

    foreach ($file in Get-ChildItem -LiteralPath $SkillRoot -Recurse -File -Force) {
        $relative = [IO.Path]::GetRelativePath($SkillRoot, $file.FullName).Replace('\', '/')

        if ($relative.StartsWith('tests/', [StringComparison]::OrdinalIgnoreCase)) {
            continue
        }

        if ($relative.Equals('SKILL.md', [StringComparison]::OrdinalIgnoreCase)) {
            if ($hasOverlay) {
                $baseContent = [IO.File]::ReadAllText($file.FullName).Replace("`r`n", "`n").TrimEnd([char[]]"`r`n")
                $overlayContent = [IO.File]::ReadAllText($overlayPath).Replace("`r`n", "`n").TrimEnd([char[]]"`r`n")
                $composed = if ([string]::IsNullOrWhiteSpace($overlayContent)) {
                    $baseContent + "`n"
                } else {
                    $baseContent + "`n`n" + $overlayContent + "`n"
                }
                $map[$relative] = [pscustomobject]@{
                    Kind = 'Text'
                    Content = $composed
                    SourcePath = $file.FullName
                }
            } else {
                $map[$relative] = [pscustomobject]@{
                    Kind = 'File'
                    Content = $null
                    SourcePath = $file.FullName
                }
            }
            continue
        }

        if ($relative.StartsWith('agents/', [StringComparison]::OrdinalIgnoreCase)) {
            $subPath = $relative.Substring('agents/'.Length)
            if ($subPath -notlike '*/*') {
                if ($subPath.EndsWith('.md', [StringComparison]::OrdinalIgnoreCase)) {
                    continue
                }
                if ($subPath.Equals('openai.yaml', [StringComparison]::OrdinalIgnoreCase)) {
                    if ($targetKey -ne 'codex') { continue }
                    $map[$relative] = [pscustomobject]@{
                        Kind = 'File'
                        Content = $null
                        SourcePath = $file.FullName
                    }
                    continue
                }
                continue
            }

            if ($subPath.StartsWith($allowedReferencesPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                $map[$relative] = [pscustomobject]@{
                    Kind = 'File'
                    Content = $null
                    SourcePath = $file.FullName
                }
            }
            continue
        }

        $map[$relative] = [pscustomobject]@{
            Kind = 'File'
            Content = $null
            SourcePath = $file.FullName
        }
    }

    return $map
}

function Get-CustomizationPluginBundleContent {
    param([Parameter(Mandatory)]$Target)

    $bundleProperty = $Target.PSObject.Properties['pluginBundle']
    if (-not $bundleProperty -or -not $bundleProperty.Value) {
        throw 'Plugin bundle configuration is missing.'
    }
    $bundleName = [string]$bundleProperty.Value.name
    if ([string]::IsNullOrWhiteSpace($bundleName)) {
        throw 'Plugin bundle name is missing.'
    }
    return ([ordered]@{ name = $bundleName } | ConvertTo-Json -Depth 4).Replace("`r`n", "`n").TrimEnd([char[]]"`r`n") + "`n"
}

function Test-FilesEqual {
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Target
    )

    if (-not (Test-Path -LiteralPath $Source -PathType Leaf)) { return $false }
    if (-not (Test-Path -LiteralPath $Target -PathType Leaf)) { return $false }
    if ((Get-Item -LiteralPath $Source).Length -eq (Get-Item -LiteralPath $Target).Length -and
        (Get-FileHash -LiteralPath $Source -Algorithm SHA256).Hash -eq
        (Get-FileHash -LiteralPath $Target -Algorithm SHA256).Hash) {
        return $true
    }

    $sourceText = [IO.File]::ReadAllText($Source).Replace("`r`n", "`n")
    $targetText = [IO.File]::ReadAllText($Target).Replace("`r`n", "`n")
    return $sourceText -ceq $targetText
}

function Get-CustomizationInstructionContent {
    param([Parameter(Mandatory)]$Target)

    $repositoryRoot = Get-CustomizationRepositoryRoot
    $sourcesProperty = $Target.instructions.PSObject.Properties['sources']
    if (-not $sourcesProperty) { throw 'Instruction source list is missing.' }
    $sources = @($sourcesProperty.Value)
    if ($sources.Count -eq 0) { throw 'Instruction source list is empty.' }
    $parts = [Collections.Generic.List[string]]::new()
    foreach ($source in $sources) {
        $sourcePath = Join-Path $repositoryRoot ([string]$source)
        if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
            throw "Instruction source not found: $source"
        }
        $content = [IO.File]::ReadAllText($sourcePath).Replace("`r`n", "`n").TrimEnd([char[]]"`r`n")
        if ([string]::IsNullOrWhiteSpace($content)) {
            throw "Instruction source is empty: $source"
        }
        $parts.Add($content)
    }
    return ($parts -join "`n`n") + "`n"
}

function Test-TextContentEqual {
    param(
        [Parameter(Mandatory)][string]$Expected,
        [Parameter(Mandatory)][string]$Target
    )

    if (-not (Test-Path -LiteralPath $Target -PathType Leaf)) { return $false }
    $actual = [IO.File]::ReadAllText($Target).Replace("`r`n", "`n")
    return $Expected.Replace("`r`n", "`n") -ceq $actual
}

function Get-CustomizationHookCommand {
    param(
        [Parameter(Mandatory)][string]$HomePath,
        [Parameter(Mandatory)]$Entry,
        [switch]$WithoutManagedIdentity
    )

    $scriptPath = Join-Path $HomePath ([string]$Entry.script)
    $command = 'pwsh -NoProfile -ExecutionPolicy Bypass -File "' + $scriptPath + '"'
    if ($WithoutManagedIdentity) { return $command }
    return $command + ' -ManagedHookId "' + [string]$Entry.id + '"'
}

function Get-CustomizationHookHandlerFormat {
    param([Parameter(Mandatory)]$Target)

    if ($Target.PSObject.Properties.Name -contains 'hooks' -and
        $Target.hooks.PSObject.Properties.Name -contains 'handlerFormat') {
        return [string]$Target.hooks.handlerFormat
    }
    return 'codex'
}

function Test-CustomizationHookHandlerIdentity {
    param(
        [Parameter(Mandatory)]$Handler,
        [Parameter(Mandatory)]$Entry,
        [Parameter(Mandatory)][string]$HomePath
    )

    $expectedCommand = Get-CustomizationHookCommand -HomePath $HomePath -Entry $Entry
    $legacyCommand = Get-CustomizationHookCommand -HomePath $HomePath -Entry $Entry -WithoutManagedIdentity
    $identitySuffix = ' -ManagedHookId "' + [string]$Entry.id + '"'
    foreach ($field in @('command', 'commandWindows')) {
        $property = $Handler.PSObject.Properties[$field]
        if (-not $property -or [string]::IsNullOrWhiteSpace([string]$property.Value)) { continue }
        $command = [string]$property.Value
        if ($command.Equals($expectedCommand, [StringComparison]::OrdinalIgnoreCase) -or
            $command.Equals($legacyCommand, [StringComparison]::OrdinalIgnoreCase) -or
            $command.EndsWith($identitySuffix, [StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function Test-CustomizationHookDefinition {
    param(
        [Parameter(Mandatory)]$Group,
        [Parameter(Mandatory)]$Handler,
        [Parameter(Mandatory)]$Entry,
        [Parameter(Mandatory)][string]$HomePath,
        [ValidateSet('codex', 'claude')][string]$Format = 'codex'
    )

    $expectedMatcher = if ($Entry.PSObject.Properties.Name -contains 'matcher') { [string]$Entry.matcher } else { '' }
    $actualMatcher = if ($Group.PSObject.Properties.Name -contains 'matcher') { [string]$Group.matcher } else { '' }
    if ($actualMatcher -cne $expectedMatcher) { return $false }

    $expectedCommand = Get-CustomizationHookCommand -HomePath $HomePath -Entry $Entry
    $expectedAsync = $Entry.PSObject.Properties.Name -contains 'async' -and [bool]$Entry.async
    if ($Format -eq 'claude') {
        # A managed Claude Code handler contains only the reviewed execution
        # fields; any other field changes semantics or fails settings validation.
        $allowedProperties = @('type', 'command', 'timeout')
        if ($expectedAsync) { $allowedProperties += 'async' }
        foreach ($property in $Handler.PSObject.Properties) {
            if ($property.Name -notin $allowedProperties) { return $false }
        }
        $typeProperty = $Handler.PSObject.Properties['type']
        $commandProperty = $Handler.PSObject.Properties['command']
        $timeoutProperty = $Handler.PSObject.Properties['timeout']
        if (-not $typeProperty -or -not $commandProperty -or -not $timeoutProperty) { return $false }
        $asyncProperty = $Handler.PSObject.Properties['async']
        if ($expectedAsync -and (-not $asyncProperty -or
            $asyncProperty.Value -isnot [bool] -or -not [bool]$asyncProperty.Value)) { return $false }
        return ([string]$typeProperty.Value -ceq 'command' -and
            [string]$commandProperty.Value -ceq $expectedCommand -and
            [int]$timeoutProperty.Value -eq [int]$Entry.timeout)
    }

    if ([string]$Handler.type -cne 'command' -or
        [string]$Handler.command -cne $expectedCommand -or
        [string]$Handler.commandWindows -cne $expectedCommand -or
        [int]$Handler.timeout -ne [int]$Entry.timeout) {
        return $false
    }

    $asyncProperty = $Handler.PSObject.Properties['async']
    if (($expectedAsync -and (-not $asyncProperty -or
            $asyncProperty.Value -isnot [bool] -or -not [bool]$asyncProperty.Value)) -or
        (-not $expectedAsync -and $asyncProperty)) {
        return $false
    }

    $expectedStatus = if ($Entry.PSObject.Properties.Name -contains 'statusMessage') { [string]$Entry.statusMessage } else { '' }
    $actualStatus = if ($Handler.PSObject.Properties.Name -contains 'statusMessage') { [string]$Handler.statusMessage } else { '' }
    return $actualStatus -ceq $expectedStatus
}

function Get-CustomizationHookState {
    param(
        [Parameter(Mandatory)][string]$HooksPath,
        [Parameter(Mandatory)]$Entry,
        [Parameter(Mandatory)][string]$HomePath,
        [ValidateSet('codex', 'claude')][string]$Format = 'codex'
    )

    if (-not (Test-Path -LiteralPath $HooksPath -PathType Leaf)) { return 'Missing' }
    try {
        $config = Get-Content -LiteralPath $HooksPath -Raw | ConvertFrom-Json
    } catch {
        return 'Different'
    }

    # Settings may exist without any hooks property (a first install into an
    # existing settings.json); under StrictMode that property must be probed.
    if (-not $config -or $null -eq $config.PSObject.Properties['hooks'] -or -not $config.hooks) { return 'Missing' }
    $candidateCount = 0
    $exactCount = 0
    foreach ($eventProperty in $config.hooks.PSObject.Properties) {
        foreach ($group in @($eventProperty.Value)) {
            foreach ($handler in @($group.hooks)) {
                if (-not (Test-CustomizationHookHandlerIdentity -Handler $handler -Entry $Entry -HomePath $HomePath)) { continue }
                $candidateCount++
                if ($eventProperty.Name -ceq [string]$Entry.event -and
                    (Test-CustomizationHookDefinition -Group $group -Handler $handler -Entry $Entry -HomePath $HomePath -Format $Format)) {
                    $exactCount++
                }
            }
        }
    }

    if ($candidateCount -eq 0) { return 'Missing' }
    if ($candidateCount -eq 1 -and $exactCount -eq 1) { return 'InSync' }
    return 'Different'
}

function Test-CustomizationHookHandlerMapIdentity {
    param(
        [Parameter(Mandatory)][Collections.IDictionary]$Handler,
        [Parameter(Mandatory)]$Entry,
        [Parameter(Mandatory)][string]$HomePath
    )

    $asObject = [pscustomobject]$Handler
    return Test-CustomizationHookHandlerIdentity -Handler $asObject -Entry $Entry -HomePath $HomePath
}

function Update-CustomizationHookFile {
    param(
        [Parameter(Mandatory)][string]$HooksPath,
        [Parameter(Mandatory)][object[]]$Entries,
        [Parameter(Mandatory)][string]$HomePath,
        [ValidateSet('codex', 'claude')][string]$Format = 'codex'
    )

    $config = if (Test-Path -LiteralPath $HooksPath -PathType Leaf) {
        Get-Content -LiteralPath $HooksPath -Raw | ConvertFrom-Json -AsHashtable
    } else {
        [ordered]@{}
    }
    if ($config -isnot [Collections.IDictionary]) {
        throw "Refusing to update a hook file whose root is not an object: $HooksPath"
    }
    if (-not $config.Contains('hooks')) {
        $config['hooks'] = [ordered]@{}
    } elseif ($config['hooks'] -isnot [Collections.IDictionary]) {
        throw "Refusing to replace a hook file whose 'hooks' value is not an object: $HooksPath"
    }

    foreach ($entry in $Entries) {
        $event = [string]$entry.event
        foreach ($configuredEvent in @($config['hooks'].Keys)) {
            $updatedConfiguredGroups = [Collections.Generic.List[object]]::new()
            foreach ($group in @($config['hooks'][$configuredEvent])) {
                if ($group -isnot [Collections.IDictionary]) {
                    $updatedConfiguredGroups.Add($group)
                    continue
                }
                $remainingHandlers = @(
                    foreach ($handler in @($group['hooks'])) {
                        if ($handler -isnot [Collections.IDictionary] -or
                            -not (Test-CustomizationHookHandlerMapIdentity -Handler $handler -Entry $entry -HomePath $HomePath)) {
                            $handler
                        }
                    }
                )
                if ($remainingHandlers.Count -gt 0) {
                    $group['hooks'] = $remainingHandlers
                    $updatedConfiguredGroups.Add($group)
                }
            }
            if ($updatedConfiguredGroups.Count -eq 0) {
                $config['hooks'].Remove($configuredEvent)
            } else {
                $config['hooks'][$configuredEvent] = $updatedConfiguredGroups.ToArray()
            }
        }

        $command = Get-CustomizationHookCommand -HomePath $HomePath -Entry $entry
        $handler = [ordered]@{
            type = 'command'
            command = $command
        }
        if ($Format -ne 'claude') {
            $handler['commandWindows'] = $command
        }
        $handler['timeout'] = [int]$entry.timeout
        if ($entry.PSObject.Properties.Name -contains 'async' -and [bool]$entry.async) {
            $handler['async'] = $true
        }
        if ($Format -ne 'claude' -and $entry.PSObject.Properties.Name -contains 'statusMessage') {
            $handler['statusMessage'] = [string]$entry.statusMessage
        }
        $newGroup = [ordered]@{}
        if ($entry.PSObject.Properties.Name -contains 'matcher') {
            $newGroup['matcher'] = [string]$entry.matcher
        }
        $newGroup['hooks'] = @($handler)
        $updatedGroups = [Collections.Generic.List[object]]::new()
        if ($config['hooks'].Contains($event)) {
            foreach ($group in @($config['hooks'][$event])) { $updatedGroups.Add($group) }
        }
        $updatedGroups.Add($newGroup)
        $config['hooks'][$event] = $updatedGroups.ToArray()
    }

    $directory = Split-Path -Parent $HooksPath
    $null = New-Item -ItemType Directory -Path $directory -Force
    $temporary = Join-Path $directory ('.hooks.install-' + [guid]::NewGuid().ToString('N') + '.json')
    $config | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $temporary -Encoding utf8
    Move-Item -LiteralPath $temporary -Destination $HooksPath -Force
}

function Get-CustomizationStatus {
    param(
        [Parameter(Mandatory)][string]$TargetName,
        [Parameter(Mandatory)][string]$HomePath
    )

    $repositoryRoot = Get-CustomizationRepositoryRoot
    $target = Get-CustomizationTarget -Name $TargetName
    $results = [Collections.Generic.List[object]]::new()

    $instructionContent = Get-CustomizationInstructionContent -Target $target
    $instructionTarget = Join-Path $HomePath ([string]$target.instructions.destination)
    $instructionState = if (-not (Test-Path -LiteralPath $instructionTarget -PathType Leaf)) {
        'Missing'
    } elseif (Test-TextContentEqual -Expected $instructionContent -Target $instructionTarget) {
        'InSync'
    } else {
        'Different'
    }
    $results.Add([pscustomobject]@{
        Target = $TargetName
        Kind = 'Instructions'
        Name = [string]$target.instructions.destination
        RelativePath = [string]$target.instructions.destination
        State = $instructionState
    })

    if ($null -ne $target.PSObject.Properties['pluginBundle'] -and $target.pluginBundle) {
        $bundleRelativePath = (([string]$target.pluginBundle.root).TrimEnd('/', '\') + '/plugin.json').Replace('\', '/')
        $bundleContent = Get-CustomizationPluginBundleContent -Target $target
        $bundleTarget = Join-Path $HomePath $bundleRelativePath
        $bundleState = if (-not (Test-Path -LiteralPath $bundleTarget -PathType Leaf)) {
            'Missing'
        } elseif (Test-TextContentEqual -Expected $bundleContent -Target $bundleTarget) {
            'InSync'
        } else {
            'Different'
        }
        $results.Add([pscustomobject]@{
            Target = $TargetName
            Kind = 'PluginBundle'
            Name = [string]$target.pluginBundle.name
            RelativePath = $bundleRelativePath
            State = $bundleState
        })
    }

    if ($target.PSObject.Properties.Name -contains 'hooks') {
        $hooksPath = Join-Path $HomePath ([string]$target.hooks.destination)
        $hookFormat = Get-CustomizationHookHandlerFormat -Target $target
        foreach ($entry in @($target.hooks.entries)) {
            $hookSource = Join-Path $repositoryRoot ([string]$entry.source)
            $hookTarget = Join-Path $HomePath ([string]$entry.script)
            # The registration (the JSON definition the agent fingerprints and
            # asks the user to trust) is tracked separately from the script it
            # runs, so a script-only update does not look like a definition change.
            $registrationState = Get-CustomizationHookState -HooksPath $hooksPath -Entry $entry -HomePath $HomePath -Format $hookFormat
            $hookState = if (-not (Test-Path -LiteralPath $hookTarget -PathType Leaf)) {
                'Missing'
            } elseif (-not (Test-FilesEqual -Source $hookSource -Target $hookTarget)) {
                'Different'
            } else {
                $registrationState
            }
            $results.Add([pscustomobject]@{
                Target = $TargetName
                Kind = 'Hook'
                Name = [string]$entry.id
                RelativePath = ([string]$target.hooks.destination) + '#' + ([string]$entry.event)
                State = $hookState
                RegistrationState = $registrationState
            })
        }
    }

    foreach ($item in Get-CustomizationDirectoryItems -TargetName $TargetName) {
        $targetFiles = Get-RelativeFileMap -Root (Join-Path $HomePath $item.Destination) -ExcludePrefix $item.ExcludePrefix
        if ($item.Kind -eq 'Skill') {
            $sourceEntries = Get-CustomizationSkillContentMap -SkillRoot $item.Source -TargetName $TargetName
            $relativePaths = @($sourceEntries.Keys) + @($targetFiles.Keys) | Sort-Object -Unique

            foreach ($relativePath in $relativePaths) {
                $sourceExists = $sourceEntries.ContainsKey($relativePath)
                $targetExists = $targetFiles.ContainsKey($relativePath)
                $state = if (-not $sourceExists) {
                    'Extra'
                } elseif (-not $targetExists) {
                    'Missing'
                } else {
                    $sourceEntry = $sourceEntries[$relativePath]
                    if ($sourceEntry.Kind -eq 'Text') {
                        if (Test-TextContentEqual -Expected $sourceEntry.Content -Target $targetFiles[$relativePath]) {
                            'InSync'
                        } else {
                            'Different'
                        }
                    } elseif (Test-FilesEqual -Source $sourceEntry.SourcePath -Target $targetFiles[$relativePath]) {
                        'InSync'
                    } else {
                        'Different'
                    }
                }

                $results.Add([pscustomobject]@{
                    Target = $TargetName
                    Kind = $item.Kind
                    Name = $item.Name
                    RelativePath = $relativePath
                    State = $state
                })
            }
            continue
        }

        $sourceFiles = Get-RelativeFileMap -Root $item.Source -ExcludePrefix $item.ExcludePrefix
        $relativePaths = @($sourceFiles.Keys) + @($targetFiles.Keys) | Sort-Object -Unique

        foreach ($relativePath in $relativePaths) {
            $sourceExists = $sourceFiles.ContainsKey($relativePath)
            $targetExists = $targetFiles.ContainsKey($relativePath)
            $state = if (-not $sourceExists) {
                'Extra'
            } elseif (-not $targetExists) {
                'Missing'
            } elseif (Test-FilesEqual -Source $sourceFiles[$relativePath] -Target $targetFiles[$relativePath]) {
                'InSync'
            } else {
                'Different'
            }

            $results.Add([pscustomobject]@{
                Target = $TargetName
                Kind = $item.Kind
                Name = $item.Name
                RelativePath = $relativePath
                State = $state
            })
        }
    }

    return $results
}
# A precondition from the reviewed live snapshot, not deployment authorization.
function Get-CustomizationInstructionHash {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return 'missing' }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Instruction target is not a file: $Path" }
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
}

function Assert-CustomizationInstructionHash {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Expected)
    $actual = Get-CustomizationInstructionHash -Path $Path
    if ($actual -ne $Expected) {
        throw "Live instructions changed since review: $Path (expected $Expected, found $actual). Compare the new content before installation."
    }
}
