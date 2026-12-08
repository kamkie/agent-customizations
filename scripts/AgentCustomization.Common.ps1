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

function Get-HtmlAnchorHrefValues {
    param([AllowEmptyString()][string]$Html = '')

    if ([string]::IsNullOrEmpty($Html)) { return }
    foreach ($tag in [regex]::Matches($Html, '<a\b([^>]*)>', [Text.RegularExpressions.RegexOptions]::IgnoreCase)) {
        $attrs = $tag.Groups[1].Value
        $hrefMatch = [regex]::Match($attrs, '(?:^|\s)href\s*=\s*(?:"([^"]*)"|''([^'']*)'')', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if (-not $hrefMatch.Success) { continue }
        $rawHref = if ($hrefMatch.Groups[1].Success) { $hrefMatch.Groups[1].Value } else { $hrefMatch.Groups[2].Value }
        [Net.WebUtility]::HtmlDecode($rawHref)
    }
}

function Get-MissingMarkdownFileLink {
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$BaseDirectory
    )

    # Rendering keeps fenced and inline code examples out of the anchor list.
    $html = (ConvertFrom-Markdown -LiteralPath $Path).Html
    $baseDir = if ([string]::IsNullOrWhiteSpace($BaseDirectory)) { Split-Path -Parent $Path } else { $BaseDirectory }
    foreach ($link in Get-HtmlAnchorHrefValues -Html $html) {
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
    foreach ($link in Get-HtmlAnchorHrefValues -Html $html) {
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
    return ([ordered]@{
        name = $bundleName
        managedBy = 'agent-customizations'
    } | ConvertTo-Json -Depth 4).Replace("`r`n", "`n").TrimEnd([char[]]"`r`n") + "`n"
}

function Get-CustomizationPluginBundleAllowedTopLevel {
    param([Parameter(Mandatory)]$Target)

    $allowed = [ordered]@{
        'plugin.json' = 'File'
        'rules' = 'Directory'
        'skills' = 'Directory'
    }
    $bundleProperty = $Target.PSObject.Properties['pluginBundle']
    $bundleRootPrefix = if ($bundleProperty -and $bundleProperty.Value -and -not [string]::IsNullOrWhiteSpace([string]$bundleProperty.Value.root)) {
        ([string]$bundleProperty.Value.root).TrimEnd('/', '\').Replace('\', '/') + '/'
    } else {
        $null
    }
    if ($Target.PSObject.Properties.Name -contains 'hooks' -and $null -ne $Target.hooks) {
        if (-not [string]::IsNullOrWhiteSpace($bundleRootPrefix)) {
            $hooksDestProp = $Target.hooks.PSObject.Properties['destination']
            if ($hooksDestProp -and -not [string]::IsNullOrWhiteSpace([string]$hooksDestProp.Value)) {
                $hooksDestRel = ([string]$hooksDestProp.Value).Replace('\', '/')
                if ($hooksDestRel.StartsWith($bundleRootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                    $destInside = $hooksDestRel.Substring($bundleRootPrefix.Length)
                    if ($destInside -like '*/*') {
                        $allowed[($destInside -split '/', 2)[0]] = 'Directory'
                    } else {
                        $allowed[$destInside] = 'File'
                    }
                }
            }
            foreach ($entry in @($Target.hooks.entries)) {
                if ($null -eq $entry) { continue }
                $scriptProp = $entry.PSObject.Properties['script']
                if (-not $scriptProp -or [string]::IsNullOrWhiteSpace([string]$scriptProp.Value)) { continue }
                $scriptRel = ([string]$scriptProp.Value).Replace('\', '/')
                if ($scriptRel.StartsWith($bundleRootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                    $scriptInside = $scriptRel.Substring($bundleRootPrefix.Length)
                    if ($scriptInside -like '*/*') {
                        $allowed[($scriptInside -split '/', 2)[0]] = 'Directory'
                    } else {
                        $allowed[$scriptInside] = 'File'
                    }
                }
            }
        } else {
            $allowed['hooks'] = 'Directory'
        }
    }
    return $allowed
}

function Get-CustomizationPluginBundleSubdirectorySpec {
    param([Parameter(Mandatory)]$Target)

    $bundleRootRelative = ([string]$Target.pluginBundle.root).TrimEnd('/', '\').Replace('\', '/')
    $bundleRootPrefix = $bundleRootRelative + '/'

    $instructionParentRel = $null
    $instructionLeafName = $null
    $instructionRelInsideBundle = $null
    $instructionsProp = $Target.PSObject.Properties['instructions']
    if ($instructionsProp -and $instructionsProp.Value -and
        -not [string]::IsNullOrWhiteSpace([string]$instructionsProp.Value.destination)) {
        $instructionsRelative = ([string]$instructionsProp.Value.destination).Replace('\', '/')
        if ($instructionsRelative.StartsWith($bundleRootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
            $instructionRelInsideBundle = $instructionsRelative.Substring($bundleRootPrefix.Length)
            $rawParent = [IO.Path]::GetDirectoryName($instructionRelInsideBundle)
            if (-not [string]::IsNullOrWhiteSpace($rawParent)) {
                $instructionParentRel = $rawParent.Replace('\', '/')
            }
            $instructionLeafName = [IO.Path]::GetFileName($instructionRelInsideBundle)
        }
    }

    $skillsDestination = if ($null -ne $Target.PSObject.Properties['skillsDestination'] -and
        -not [string]::IsNullOrWhiteSpace([string]$Target.skillsDestination)) {
        ([string]$Target.skillsDestination).TrimEnd('/', '\').Replace('\', '/')
    } else {
        'skills'
    }
    $skillsRelInsideBundle = $null
    $ownedSkillNames = [Collections.Generic.List[string]]::new()
    if ($skillsDestination.StartsWith($bundleRootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
        $skillsRelInsideBundle = $skillsDestination.Substring($bundleRootPrefix.Length)
        foreach ($skillName in @($Target.skills)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$skillName)) {
                $ownedSkillNames.Add([string]$skillName)
            }
        }
        $pluginsProp = $Target.PSObject.Properties['plugins']
        if ($pluginsProp -and $pluginsProp.Value -and
            ([string]$pluginsProp.Value.destination).TrimEnd('/', '\').Replace('\', '/').Equals($skillsDestination, [StringComparison]::OrdinalIgnoreCase)) {
            foreach ($pluginName in @($pluginsProp.Value.entries)) {
                if (-not [string]::IsNullOrWhiteSpace([string]$pluginName)) {
                    $ownedSkillNames.Add([string]$pluginName)
                }
            }
        }
    }

    $hooksInBundle = $false
    $hooksDestinationRelInsideBundle = $null
    $ownedHookScriptRelSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $ownedHookAncestorDirSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $ownedHookTopDirSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $hooksProp = $Target.PSObject.Properties['hooks']
    if ($hooksProp -and $hooksProp.Value) {
        $hooksDestProp = $hooksProp.Value.PSObject.Properties['destination']
        if ($hooksDestProp -and -not [string]::IsNullOrWhiteSpace([string]$hooksDestProp.Value)) {
            $hooksDestRel = ([string]$hooksDestProp.Value).Replace('\', '/')
            if ($hooksDestRel.StartsWith($bundleRootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                $hooksInBundle = $true
                $hooksDestinationRelInsideBundle = $hooksDestRel.Substring($bundleRootPrefix.Length)
            }
        }
        foreach ($entry in @($hooksProp.Value.entries)) {
            if ($null -eq $entry) { continue }
            $scriptProp = $entry.PSObject.Properties['script']
            if (-not $scriptProp -or [string]::IsNullOrWhiteSpace([string]$scriptProp.Value)) { continue }
            $scriptRel = ([string]$scriptProp.Value).Replace('\', '/')
            if ($scriptRel.StartsWith($bundleRootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                $hooksInBundle = $true
                $scriptInside = $scriptRel.Substring($bundleRootPrefix.Length)
                [void]$ownedHookScriptRelSet.Add($scriptInside)
                $segments = @($scriptInside -split '/')
                if ($segments.Count -gt 1) {
                    [void]$ownedHookTopDirSet.Add($segments[0])
                    $prefix = ''
                    for ($idx = 0; $idx -lt ($segments.Count - 1); $idx++) {
                        $prefix = if ([string]::IsNullOrEmpty($prefix)) { $segments[$idx] } else { "$prefix/$($segments[$idx])" }
                        [void]$ownedHookAncestorDirSet.Add($prefix)
                    }
                }
            }
        }
    }

    return [pscustomobject]@{
        BundleRootRelative = $bundleRootRelative
        InstructionRelInsideBundle = $instructionRelInsideBundle
        InstructionParentRel = $instructionParentRel
        InstructionLeafName = $instructionLeafName
        SkillsRelInsideBundle = $skillsRelInsideBundle
        OwnedSkillNames = $ownedSkillNames.ToArray()
        HooksInBundle = $hooksInBundle
        HooksDestinationRelInsideBundle = $hooksDestinationRelInsideBundle
        OwnedHookScriptRelPaths = @($ownedHookScriptRelSet | Sort-Object)
        OwnedHookAncestorDirs = @($ownedHookAncestorDirSet | Sort-Object)
        OwnedHookTopDirs = @($ownedHookTopDirSet | Sort-Object)
    }
}

function Move-CustomizationDirectoryExact {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$DestinationPath
    )

    # Exact-path directory rename; fails if DestinationPath already exists
    # rather than nesting SourcePath inside an existing directory.
    [IO.Directory]::Move($SourcePath, $DestinationPath)
}

function Test-IsDirectoryRenameLockError {
    param(
        [Parameter(Mandatory)]$ErrorRecord,
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$DestinationPath
    )

    if (-not (Test-Path -LiteralPath $SourcePath -PathType Container)) { return $false }
    if (Test-Path -LiteralPath $DestinationPath) { return $false }

    $ex = $ErrorRecord.Exception
    while ($null -ne $ex) {
        if ($ex -is [UnauthorizedAccessException]) {
            # Windows reports directory-handle locks during MoveFileEx as UnauthorizedAccessException (E_ACCESSDENIED),
            # indistinguishable from ACL denials until the backup-by-copy fallback attempts to write.
            return $true
        }
        if ($ex -is [IO.IOException]) {
            $hr = $ex.HResult
            if ($hr -lt 0 -and (($hr -band 0x7FFF0000) -eq 0x00070000) -and (($hr -band 0xFFFF) -in @(5, 32, 33))) {
                # Win32 ERROR_ACCESS_DENIED (5), ERROR_SHARING_VIOLATION (32), ERROR_LOCK_VIOLATION (33)
                return $true
            }
        }
        $ex = $ex.InnerException
    }
    return $false
}

function Assert-CustomizationNoReparsePoints {
    param([Parameter(Mandatory)][string]$RootPath)

    if (-not (Test-Path -LiteralPath $RootPath)) { return }
    $rootItem = Get-Item -LiteralPath $RootPath -Force
    if (($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Refusing to traverse reparse point: $RootPath"
    }
    if (-not $rootItem.PSIsContainer) { return }

    $queue = [Collections.Generic.Queue[string]]::new()
    $queue.Enqueue($rootItem.FullName)
    while ($queue.Count -gt 0) {
        $current = $queue.Dequeue()
        foreach ($child in @(Get-ChildItem -LiteralPath $current -Force)) {
            if (($child.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw "Refusing to traverse reparse point: $($child.FullName)"
            }
            if ($child.PSIsContainer) {
                $queue.Enqueue($child.FullName)
            }
        }
    }
}

function Copy-CustomizationDirectoryExact {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$DestinationPath
    )

    if (-not (Test-Path -LiteralPath $SourcePath -PathType Container)) {
        throw "Source directory does not exist: $SourcePath"
    }
    if (Test-Path -LiteralPath $DestinationPath) {
        throw "Destination path already exists: $DestinationPath"
    }
    Assert-CustomizationNoReparsePoints -RootPath $SourcePath

    $null = New-Item -ItemType Directory -Path $DestinationPath -Force
    $sourceFull = [IO.Path]::GetFullPath($SourcePath)
    $queue = [Collections.Generic.Queue[string]]::new()
    $queue.Enqueue($sourceFull)
    while ($queue.Count -gt 0) {
        $current = $queue.Dequeue()
        foreach ($child in @(Get-ChildItem -LiteralPath $current -Force)) {
            $rel = [IO.Path]::GetRelativePath($sourceFull, $child.FullName)
            $target = Join-Path $DestinationPath $rel
            if ($child.PSIsContainer) {
                $null = New-Item -ItemType Directory -Path $target -Force
                $queue.Enqueue($child.FullName)
            } else {
                $null = New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force
                [IO.File]::Copy($child.FullName, $target, $false)
            }
        }
    }
}

function Sync-CustomizationDirectoryFromStaging {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$DestinationPath
    )

    if (-not (Test-Path -LiteralPath $SourcePath -PathType Container)) {
        throw "Source directory does not exist: $SourcePath"
    }
    if (-not (Test-Path -LiteralPath $DestinationPath -PathType Container)) {
        throw "Destination directory does not exist: $DestinationPath"
    }
    Assert-CustomizationNoReparsePoints -RootPath $SourcePath
    Assert-CustomizationNoReparsePoints -RootPath $DestinationPath

    $sourceFull = [IO.Path]::GetFullPath($SourcePath)
    $destFull = [IO.Path]::GetFullPath($DestinationPath)

    $sourceFiles = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
    $sourceDirs = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $queue = [Collections.Generic.Queue[string]]::new()
    $queue.Enqueue($sourceFull)
    while ($queue.Count -gt 0) {
        $current = $queue.Dequeue()
        foreach ($child in @(Get-ChildItem -LiteralPath $current -Force)) {
            $rel = [IO.Path]::GetRelativePath($sourceFull, $child.FullName).Replace('\', '/')
            if ($child.PSIsContainer) {
                [void]$sourceDirs.Add($rel)
                $queue.Enqueue($child.FullName)
            } else {
                $sourceFiles[$rel] = $child.FullName
                $parentRel = (Split-Path -Parent $rel).Replace('\', '/')
                while (-not [string]::IsNullOrWhiteSpace($parentRel) -and $parentRel -ne '.') {
                    [void]$sourceDirs.Add($parentRel)
                    $parentRel = (Split-Path -Parent $parentRel).Replace('\', '/')
                }
            }
        }
    }

    # Ensure required directories exist (replacing any conflicting file at a directory path).
    foreach ($dirRel in @($sourceDirs | Sort-Object Length, { $_ })) {
        $targetDir = Join-Path $destFull $dirRel
        if (Test-Path -LiteralPath $targetDir -PathType Leaf) {
            Remove-Item -LiteralPath $targetDir -Force
        }
        if (-not (Test-Path -LiteralPath $targetDir -PathType Container)) {
            $null = New-Item -ItemType Directory -Path $targetDir -Force
        }
    }

    # Copy leaf files (hooks/ scripts, skills, rules) first and root metadata/registrations
    # (hooks.json, plugin.json) last so a running host never sees a new manifest pointing to
    # scripts that have not been written yet. Preserve exact staged filename casing and clear
    # ReadOnly on owned live files before overwriting or replacing them.
    $destActualRelByKey = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
    $queue.Clear()
    $queue.Enqueue($destFull)
    while ($queue.Count -gt 0) {
        $current = $queue.Dequeue()
        foreach ($child in @(Get-ChildItem -LiteralPath $current -Force)) {
            $rel = [IO.Path]::GetRelativePath($destFull, $child.FullName).Replace('\', '/')
            if ($child.PSIsContainer) {
                $queue.Enqueue($child.FullName)
            } else {
                $destActualRelByKey[$rel] = $rel
            }
        }
    }

    $orderedSourceKeys = @(
        $sourceFiles.Keys | Sort-Object -Property @(
            {
                if ($_.Contains('/')) { 0 }
                elseif ($_ -ieq 'hooks.json') { 2 }
                elseif ($_ -ieq 'plugin.json') { 3 }
                else { 1 }
            },
            { -($_.Split('/').Count) },
            { $_ }
        )
    )

    foreach ($rel in $orderedSourceKeys) {
        $srcFile = $sourceFiles[$rel]
        $targetFile = Join-Path $destFull $rel
        if (Test-Path -LiteralPath $targetFile -PathType Container) {
            Remove-Item -LiteralPath $targetFile -Recurse -Force
        }
        $caseMismatch = $destActualRelByKey.ContainsKey($rel) -and
            ([IO.Path]::GetFileName($destActualRelByKey[$rel]) -cne [IO.Path]::GetFileName($rel))
        $needsWrite = $caseMismatch -or
            (-not (Test-Path -LiteralPath $targetFile -PathType Leaf)) -or
            (-not (Test-FilesEqual -Source $srcFile -Target $targetFile))
        if ($needsWrite) {
            if ($caseMismatch) {
                $existingCasePath = Join-Path $destFull $destActualRelByKey[$rel]
                if (Test-Path -LiteralPath $existingCasePath -PathType Leaf) {
                    $existingAttrs = [IO.File]::GetAttributes($existingCasePath)
                    if (($existingAttrs -band [IO.FileAttributes]::ReadOnly) -ne 0) {
                        [IO.File]::SetAttributes($existingCasePath, ($existingAttrs -band (-bnot [IO.FileAttributes]::ReadOnly)))
                    }
                    [IO.File]::Delete($existingCasePath)
                }
            } elseif (Test-Path -LiteralPath $targetFile -PathType Leaf) {
                $existingAttrs = [IO.File]::GetAttributes($targetFile)
                if (($existingAttrs -band [IO.FileAttributes]::ReadOnly) -ne 0) {
                    [IO.File]::SetAttributes($targetFile, ($existingAttrs -band (-bnot [IO.FileAttributes]::ReadOnly)))
                }
            }
            $null = New-Item -ItemType Directory -Path (Split-Path -Parent $targetFile) -Force
            [IO.File]::Copy($srcFile, $targetFile, $true)
        }
    }

    # Remove stale files and stale empty subdirectories without deleting $DestinationPath itself.
    $destDirs = [Collections.Generic.List[string]]::new()
    $queue.Clear()
    $queue.Enqueue($destFull)
    while ($queue.Count -gt 0) {
        $current = $queue.Dequeue()
        foreach ($child in @(Get-ChildItem -LiteralPath $current -Force)) {
            $rel = [IO.Path]::GetRelativePath($destFull, $child.FullName).Replace('\', '/')
            if ($child.PSIsContainer) {
                $destDirs.Add($rel)
                $queue.Enqueue($child.FullName)
            } elseif (-not $sourceFiles.ContainsKey($rel)) {
                $staleAttrs = [IO.File]::GetAttributes($child.FullName)
                if (($staleAttrs -band [IO.FileAttributes]::ReadOnly) -ne 0) {
                    [IO.File]::SetAttributes($child.FullName, ($staleAttrs -band (-bnot [IO.FileAttributes]::ReadOnly)))
                }
                Remove-Item -LiteralPath $child.FullName -Force
            }
        }
    }
    foreach ($dirRel in @($destDirs | Sort-Object Length -Descending)) {
        if (-not $sourceDirs.Contains($dirRel)) {
            $staleDir = Join-Path $destFull $dirRel
            if (Test-Path -LiteralPath $staleDir -PathType Container) {
                [IO.Directory]::Delete($staleDir, $false)
            }
        }
    }

    # Verify the mirrored destination matches the validated staged source (content and exact filename casing).
    $actualFiles = Get-RelativeFileMap -Root $destFull
    if ($actualFiles.Count -ne $sourceFiles.Count) {
        throw "In-place sync file count mismatch at '$DestinationPath' (expected $($sourceFiles.Count), found $($actualFiles.Count))."
    }
    foreach ($pair in $sourceFiles.GetEnumerator()) {
        if (-not $actualFiles.ContainsKey($pair.Key)) {
            throw "In-place sync verification failed: missing '$($pair.Key)' at '$DestinationPath'."
        }
        $actualRel = [IO.Path]::GetRelativePath($destFull, $actualFiles[$pair.Key]).Replace('\', '/')
        if ([IO.Path]::GetFileName($actualRel) -cne [IO.Path]::GetFileName($pair.Key) -or -not (Test-FilesEqual -Source $pair.Value -Target $actualFiles[$pair.Key])) {
            throw "In-place sync verification failed for '$($pair.Key)' at '$DestinationPath'."
        }
    }
}

function Get-CustomizationRetiredSkillNames {
    param([Parameter(Mandatory)]$Target)

    $prop = $Target.PSObject.Properties['retiredSkills']
    if (-not $prop -or $null -eq $prop.Value) { return @() }
    return @($prop.Value | ForEach-Object { [string]$_ } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
}

function Get-CustomizationRetiredHooksSpec {
    param([Parameter(Mandatory)]$Target)

    $prop = $Target.PSObject.Properties['retiredHooks']
    if (-not $prop -or $null -eq $prop.Value) { return $null }
    $rh = $prop.Value
    $format = if ($rh.PSObject.Properties.Name -contains 'handlerFormat') {
        [string]$rh.handlerFormat
    } else {
        'codex'
    }
    return [pscustomobject]@{
        Destination = [string]$rh.destination
        Format = $format
        Entries = @($rh.entries)
    }
}

function Test-CustomizationAntigravityHooksFileValid {
    param([Parameter(Mandatory)][string]$HooksPath)

    if (-not (Test-Path -LiteralPath $HooksPath -PathType Leaf)) { return $false }
    try {
        $config = Get-Content -LiteralPath $HooksPath -Raw | ConvertFrom-Json
    } catch {
        return $false
    }
    if ($null -eq $config -or $config -isnot [PSCustomObject]) { return $false }
    foreach ($hookNameProp in $config.PSObject.Properties) {
        if ($null -eq $hookNameProp.Value -or $hookNameProp.Value -isnot [PSCustomObject]) { return $false }
        foreach ($eventProp in $hookNameProp.Value.PSObject.Properties) {
            if (-not (Test-AntigravityEventArrayShape -EventName $eventProp.Name -EventValue $eventProp.Value)) {
                return $false
            }
        }
    }
    return $true
}

function Get-CustomizationPluginBundleOwnershipIssues {
    param(
        [Parameter(Mandatory)]$Target,
        [Parameter(Mandatory)][string]$HomePath
    )

    $bundleProperty = $Target.PSObject.Properties['pluginBundle']
    if (-not $bundleProperty -or -not $bundleProperty.Value) {
        return @()
    }

    $bundleName = [string]$bundleProperty.Value.name
    $bundleRootRelative = ([string]$bundleProperty.Value.root).TrimEnd('/', '\').Replace('\', '/')
    $bundleRootPrefix = $bundleRootRelative + '/'
    $bundleRoot = Join-Path $HomePath $bundleRootRelative
    if (-not (Test-Path -LiteralPath $bundleRoot)) {
        return @()
    }

    $issues = [Collections.Generic.List[string]]::new()
    if (-not (Test-Path -LiteralPath $bundleRoot -PathType Container)) {
        $issues.Add("Plugin bundle path exists and is not a directory: $bundleRoot")
        return $issues.ToArray()
    }

    foreach ($shadowRel in @('.antigravity-plugin/plugin.json', '.gemini-plugin/plugin.json')) {
        $shadowPath = Join-Path $bundleRoot $shadowRel
        if (Test-Path -LiteralPath $shadowPath) {
            $issues.Add("Plugin bundle '$bundleRoot' contains a shadowing manifest: $shadowRel")
        }
    }

    $topLevelEntries = @(Get-ChildItem -LiteralPath $bundleRoot -Force)
    if ($topLevelEntries.Count -eq 0) {
        return $issues.ToArray()
    }

    $pluginJsonPath = Join-Path $bundleRoot 'plugin.json'
    if (-not (Test-Path -LiteralPath $pluginJsonPath -PathType Leaf)) {
        $issues.Add("Plugin bundle '$bundleRoot' is non-empty and lacks root plugin.json")
    } else {
        $parsed = $null
        $parseFailed = $false
        try {
            $parsed = Get-Content -LiteralPath $pluginJsonPath -Raw | ConvertFrom-Json
        } catch {
            $parseFailed = $true
            $issues.Add("Plugin bundle manifest is unparseable: $pluginJsonPath")
        }
        if (-not $parseFailed) {
            if ($null -eq $parsed) {
                $issues.Add("Plugin bundle manifest is empty or unparseable: $pluginJsonPath")
            } else {
                $nameProp = $parsed.PSObject.Properties['name']
                $managedByProp = $parsed.PSObject.Properties['managedBy']
                $actualName = if ($nameProp) { [string]$nameProp.Value } else { '' }
                $actualManagedBy = if ($managedByProp) { [string]$managedByProp.Value } else { '' }
                if ($actualManagedBy -cne 'agent-customizations' -or $actualName -cne $bundleName) {
                    $issues.Add("Plugin bundle '$bundleRoot' is not owned by agent-customizations (expected name='$bundleName', managedBy='agent-customizations'; found name='$actualName', managedBy='$actualManagedBy')")
                }
            }
        }
    }

    $retiredSkillNames = @(Get-CustomizationRetiredSkillNames -Target $Target)
    $retiredHooksSpec = Get-CustomizationRetiredHooksSpec -Target $Target
    $retiredHooksDestInsideBundle = $null
    $retiredHookScriptRelSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $retiredHookAncestorDirSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $retiredHookTopDirSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    if ($null -ne $retiredHooksSpec) {
        $rhDestNorm = $retiredHooksSpec.Destination.Replace('\', '/')
        if ($rhDestNorm.StartsWith($bundleRootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
            $retiredHooksDestInsideBundle = $rhDestNorm.Substring($bundleRootPrefix.Length)
        }
        foreach ($entry in @($retiredHooksSpec.Entries)) {
            if ($null -eq $entry) { continue }
            $scriptRel = ([string]$entry.script).Replace('\', '/')
            if ($scriptRel.StartsWith($bundleRootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                $scriptInside = $scriptRel.Substring($bundleRootPrefix.Length)
                [void]$retiredHookScriptRelSet.Add($scriptInside)
                $segments = @($scriptInside -split '/')
                if ($segments.Count -gt 1) {
                    [void]$retiredHookTopDirSet.Add($segments[0])
                    $prefix = ''
                    for ($idx = 0; $idx -lt ($segments.Count - 1); $idx++) {
                        $prefix = if ([string]::IsNullOrEmpty($prefix)) { $segments[$idx] } else { "$prefix/$($segments[$idx])" }
                        [void]$retiredHookAncestorDirSet.Add($prefix)
                    }
                }
            }
        }
    }

    $allowedTopLevel = Get-CustomizationPluginBundleAllowedTopLevel -Target $Target
    foreach ($entry in $topLevelEntries) {
        $matchedKey = $null
        foreach ($allowedName in $allowedTopLevel.Keys) {
            if ($entry.Name -ceq $allowedName) {
                $matchedKey = $allowedName
                break
            }
        }
        if ($null -eq $matchedKey) {
            if ($null -ne $retiredHooksSpec -and
                -not [string]::IsNullOrWhiteSpace($retiredHooksDestInsideBundle) -and
                $entry.Name -ceq $retiredHooksDestInsideBundle -and
                -not $entry.PSIsContainer) {
                if ($retiredHooksSpec.Format -eq 'antigravity' -and (Test-CustomizationAntigravityHooksFileValid -HooksPath $entry.FullName)) {
                    continue
                }
                $issues.Add("Plugin bundle '$bundleRoot' contains malformed or invalid hook file: $($entry.Name)")
                continue
            }
            if ($retiredHookTopDirSet.Contains($entry.Name) -and $entry.PSIsContainer) {
                continue
            }
            $issues.Add("Plugin bundle '$bundleRoot' contains unexpected unmanaged top-level entry: $($entry.Name)")
            continue
        }
        $expectedKind = $allowedTopLevel[$matchedKey]
        if ($expectedKind -eq 'File' -and $entry.PSIsContainer) {
            $issues.Add("Plugin bundle '$bundleRoot' top-level entry '$($entry.Name)' must be a file, not a directory")
        } elseif ($expectedKind -eq 'Directory' -and -not $entry.PSIsContainer) {
            $issues.Add("Plugin bundle '$bundleRoot' top-level entry '$($entry.Name)' must be a directory, not a file")
        }
    }

    $subSpec = Get-CustomizationPluginBundleSubdirectorySpec -Target $Target
    if (-not [string]::IsNullOrWhiteSpace($subSpec.InstructionParentRel)) {
        $instructionDirPath = Join-Path $bundleRoot $subSpec.InstructionParentRel
        if (Test-Path -LiteralPath $instructionDirPath -PathType Container) {
            foreach ($child in Get-ChildItem -LiteralPath $instructionDirPath -Force) {
                if ($child.Name -ceq $subSpec.InstructionLeafName) {
                    if ($child.PSIsContainer) {
                        $issues.Add("Plugin bundle '$bundleRoot' instruction path '$($subSpec.InstructionRelInsideBundle)' must be a file, not a directory")
                    }
                } else {
                    $issues.Add("Plugin bundle '$bundleRoot' contains unexpected unmanaged entry under '$($subSpec.InstructionParentRel)': $($subSpec.InstructionParentRel)/$($child.Name)")
                }
            }
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($subSpec.SkillsRelInsideBundle)) {
        $skillsDirPath = Join-Path $bundleRoot $subSpec.SkillsRelInsideBundle
        if (Test-Path -LiteralPath $skillsDirPath -PathType Container) {
            foreach ($child in Get-ChildItem -LiteralPath $skillsDirPath -Force) {
                $isOwnedSkill = $false
                foreach ($ownedName in $subSpec.OwnedSkillNames) {
                    if ($child.Name -ceq $ownedName) {
                        $isOwnedSkill = $true
                        break
                    }
                }
                if ($isOwnedSkill) {
                    if (-not $child.PSIsContainer) {
                        $issues.Add("Plugin bundle '$bundleRoot' skill entry '$($subSpec.SkillsRelInsideBundle)/$($child.Name)' must be a directory, not a file")
                    }
                } elseif ($child.PSIsContainer -and ($retiredSkillNames -ccontains $child.Name)) {
                    continue
                } else {
                    $issues.Add("Plugin bundle '$bundleRoot' contains unexpected unmanaged entry under '$($subSpec.SkillsRelInsideBundle)': $($subSpec.SkillsRelInsideBundle)/$($child.Name)")
                }
            }
        }
    }
    $allHookTopDirs = @($subSpec.OwnedHookTopDirs) + @($retiredHookTopDirSet) | Sort-Object -Unique
    foreach ($topHookDir in $allHookTopDirs) {
        $hooksDirPath = Join-Path $bundleRoot $topHookDir
        if (-not (Test-Path -LiteralPath $hooksDirPath -PathType Container)) { continue }
        $reportedUnhandledDirPrefixes = [Collections.Generic.List[string]]::new()
        foreach ($child in Get-ChildItem -LiteralPath $hooksDirPath -Recurse -Force | Sort-Object FullName) {
            $relInside = [IO.Path]::GetRelativePath($bundleRoot, $child.FullName).Replace('\', '/')
            $underReportedDir = $false
            foreach ($prefix in $reportedUnhandledDirPrefixes) {
                if ($relInside.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                    $underReportedDir = $true
                    break
                }
            }
            if ($underReportedDir) { continue }

            $isOwnedScript = $retiredHookScriptRelSet.Contains($relInside)
            if (-not $isOwnedScript) {
                foreach ($ownedScript in $subSpec.OwnedHookScriptRelPaths) {
                    if ($relInside -ceq $ownedScript) {
                        $isOwnedScript = $true
                        break
                    }
                }
            }
            $isOwnedAncestorDir = $retiredHookAncestorDirSet.Contains($relInside)
            if (-not $isOwnedAncestorDir) {
                foreach ($ownedDir in $subSpec.OwnedHookAncestorDirs) {
                    if ($relInside -ceq $ownedDir) {
                        $isOwnedAncestorDir = $true
                        break
                    }
                }
            }

            if ($child.PSIsContainer) {
                if ($isOwnedScript) {
                    $issues.Add("Plugin bundle '$bundleRoot' hook script path '$relInside' must be a file, not a directory")
                    $reportedUnhandledDirPrefixes.Add($relInside + '/')
                } elseif (-not $isOwnedAncestorDir) {
                    $issues.Add("Plugin bundle '$bundleRoot' contains unexpected unmanaged entry under '$topHookDir': $relInside")
                    $reportedUnhandledDirPrefixes.Add($relInside + '/')
                }
            } else {
                if ($isOwnedAncestorDir) {
                    $issues.Add("Plugin bundle '$bundleRoot' hook directory '$relInside' must be a directory, not a file")
                } elseif (-not $isOwnedScript) {
                    $issues.Add("Plugin bundle '$bundleRoot' contains unexpected unmanaged entry under '$topHookDir': $relInside")
                }
            }
        }
    }

    return $issues.ToArray()
}

function Test-CustomizationPluginBundleOwnership {
    param(
        [Parameter(Mandatory)]$Target,
        [Parameter(Mandatory)][string]$HomePath
    )

    return (@(Get-CustomizationPluginBundleOwnershipIssues -Target $Target -HomePath $HomePath).Count -eq 0)
}

function Assert-CustomizationPluginBundleOwnership {
    param(
        [Parameter(Mandatory)]$Target,
        [Parameter(Mandatory)][string]$HomePath
    )

    $issues = @(Get-CustomizationPluginBundleOwnershipIssues -Target $Target -HomePath $HomePath)
    if ($issues.Count -gt 0) {
        throw ('Refusing to modify unrecognized or unsafe plugin bundle: ' + ($issues -join '; '))
    }
}

function Install-CustomizationPluginBundle {
    param(
        [Parameter(Mandatory)]$Target,
        [Parameter(Mandatory)][string]$TargetName,
        [Parameter(Mandatory)][string]$HomePath,
        [Parameter(Mandatory)][string]$BackupRoot
    )

    $bundleProperty = $Target.PSObject.Properties['pluginBundle']
    if (-not $bundleProperty -or -not $bundleProperty.Value) {
        throw "Target '$TargetName' does not declare a pluginBundle."
    }

    Assert-CustomizationPluginBundleOwnership -Target $Target -HomePath $HomePath

    $bundleName = [string]$bundleProperty.Value.name
    $bundleRootRelative = ([string]$bundleProperty.Value.root).TrimEnd('/', '\').Replace('\', '/')
    $bundleRootPrefix = $bundleRootRelative + '/'
    $bundleDestination = Join-Path $HomePath $bundleRootRelative
    $bundleBackup = Join-Path $BackupRoot $bundleRootRelative

    # Stage the complete bundle directly under $HomePath (never inside plugins/
    # where Antigravity discovers plugins) so the primary directory swap is atomic;
    # the Windows locked-directory fallback mirrors validated staged files in place
    # (leaf files before root manifests/hooks) and is non-atomic.
    New-Item -ItemType Directory -Path $HomePath -Force | Out-Null
    $staging = Join-Path $HomePath ('.plugin-bundle.install-' + [guid]::NewGuid().ToString('N'))

    $instructionsRelative = ([string]$Target.instructions.destination).Replace('\', '/')
    $instructionsInBundle = $instructionsRelative.StartsWith($bundleRootPrefix, [StringComparison]::OrdinalIgnoreCase)
    $instructionRelInsideBundle = if ($instructionsInBundle) {
        $instructionsRelative.Substring($bundleRootPrefix.Length)
    } else {
        $null
    }

    $directoryItems = @(Get-CustomizationDirectoryItems -TargetName $TargetName | Where-Object {
        ([string]$_.Destination).Replace('\', '/').StartsWith($bundleRootPrefix, [StringComparison]::OrdinalIgnoreCase)
    })
    $subSpec = Get-CustomizationPluginBundleSubdirectorySpec -Target $Target
    $hooksInBundle = [bool]$subSpec.HooksInBundle

    $bundleMovedToBackup = $false
    $backupCopyStarted = $false
    $bundleCopiedToBackup = $false
    $inPlaceSyncStarted = $false
    $syncedInPlace = $false
    try {
        New-Item -ItemType Directory -Path $staging -Force | Out-Null

        $bundleContent = Get-CustomizationPluginBundleContent -Target $Target
        $stagedManifest = Join-Path $staging 'plugin.json'
        [IO.File]::WriteAllText($stagedManifest, $bundleContent, [Text.UTF8Encoding]::new($false))

        $instructionContent = $null
        if ($instructionsInBundle) {
            $instructionContent = Get-CustomizationInstructionContent -Target $Target
            $stagedInstruction = Join-Path $staging $instructionRelInsideBundle
            New-Item -ItemType Directory -Path (Split-Path -Parent $stagedInstruction) -Force | Out-Null
            [IO.File]::WriteAllText($stagedInstruction, $instructionContent, [Text.UTF8Encoding]::new($false))
        }

        $expectedItemMaps = [Collections.Generic.List[object]]::new()
        foreach ($item in $directoryItems) {
            $itemRelInsideBundle = ([string]$item.Destination).Replace('\', '/').Substring($bundleRootPrefix.Length)
            $stagedItemRoot = Join-Path $staging $itemRelInsideBundle
            if ($item.Kind -eq 'Skill') {
                New-Item -ItemType Directory -Path $stagedItemRoot -Force | Out-Null
                $skillContentMap = Get-CustomizationSkillContentMap -SkillRoot $item.Source -TargetName $TargetName
                foreach ($entry in $skillContentMap.GetEnumerator()) {
                    $stagedFile = Join-Path $stagedItemRoot $entry.Key
                    New-Item -ItemType Directory -Path (Split-Path -Parent $stagedFile) -Force | Out-Null
                    if ($entry.Value.Kind -eq 'Text') {
                        [IO.File]::WriteAllText($stagedFile, [string]$entry.Value.Content, [Text.UTF8Encoding]::new($false))
                    } else {
                        Copy-Item -LiteralPath $entry.Value.SourcePath -Destination $stagedFile -Force
                    }
                }
                $expectedItemMaps.Add([pscustomobject]@{
                    Item = $item
                    StagedRoot = $stagedItemRoot
                    ExpectedKeys = @($skillContentMap.Keys)
                })
            } else {
                New-Item -ItemType Directory -Path (Split-Path -Parent $stagedItemRoot) -Force | Out-Null
                Copy-Item -LiteralPath $item.Source -Destination $stagedItemRoot -Recurse -Force
                $sourceMap = Get-RelativeFileMap -Root $item.Source -ExcludePrefix $item.ExcludePrefix
                $expectedItemMaps.Add([pscustomobject]@{
                    Item = $item
                    StagedRoot = $stagedItemRoot
                    ExpectedKeys = @($sourceMap.Keys)
                })
            }
        }

        $stagedHookScripts = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
        $stagedHooksPath = $null
        $hookFormat = $null
        if ($hooksInBundle) {
            $repositoryRoot = Get-CustomizationRepositoryRoot
            $hookFormat = Get-CustomizationHookHandlerFormat -Target $Target
            foreach ($entry in @($Target.hooks.entries)) {
                $scriptRel = ([string]$entry.script).Replace('\', '/')
                if (-not $scriptRel.StartsWith($bundleRootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                    throw "Hook '$($entry.id)' script '$scriptRel' must reside inside plugin bundle '$bundleRootRelative'."
                }
                $scriptRelInsideBundle = $scriptRel.Substring($bundleRootPrefix.Length)
                $hookScriptSource = Join-Path $repositoryRoot ([string]$entry.source)
                if (-not (Test-Path -LiteralPath $hookScriptSource -PathType Leaf)) {
                    throw "Hook script source not found: $($entry.source)"
                }
                $stagedHookScript = Join-Path $staging $scriptRelInsideBundle
                New-Item -ItemType Directory -Path (Split-Path -Parent $stagedHookScript) -Force | Out-Null
                Copy-Item -LiteralPath $hookScriptSource -Destination $stagedHookScript -Force
                $stagedHookScripts[$scriptRelInsideBundle] = $hookScriptSource
            }
            if ([string]::IsNullOrWhiteSpace($subSpec.HooksDestinationRelInsideBundle)) {
                throw "Plugin bundle target '$TargetName' hooks destination must reside inside '$bundleRootRelative'."
            }
            $stagedHooksPath = Join-Path $staging $subSpec.HooksDestinationRelInsideBundle
            $liveHooksPath = Join-Path $HomePath ([string]$Target.hooks.destination)
            if (Test-Path -LiteralPath $liveHooksPath -PathType Leaf) {
                New-Item -ItemType Directory -Path (Split-Path -Parent $stagedHooksPath) -Force | Out-Null
                Copy-Item -LiteralPath $liveHooksPath -Destination $stagedHooksPath -Force
            }
            Update-CustomizationHookFile `
                -HooksPath $stagedHooksPath `
                -Entries @($Target.hooks.entries) `
                -HomePath $HomePath `
                -Format $hookFormat `
                -BundleRootRelative $bundleRootRelative
        }

        $retiredHooksSpec = Get-CustomizationRetiredHooksSpec -Target $Target
        if ($null -ne $retiredHooksSpec) {
            $retiredDestNorm = $retiredHooksSpec.Destination.Replace('\', '/')
            if ($retiredDestNorm.StartsWith($bundleRootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                $retiredDestInsideBundle = $retiredDestNorm.Substring($bundleRootPrefix.Length)
                $stagedRetiredHooksPath = Join-Path $staging $retiredDestInsideBundle
                $liveRetiredHooksPath = Join-Path $HomePath $retiredHooksSpec.Destination
                if ($hooksInBundle -and (Test-Path -LiteralPath $stagedRetiredHooksPath -PathType Leaf)) {
                    $null = Remove-CustomizationRetiredHooksFromFile `
                        -HooksPath $stagedRetiredHooksPath `
                        -Entries $retiredHooksSpec.Entries `
                        -HomePath $HomePath `
                        -Format $retiredHooksSpec.Format `
                        -BundleRootRelative $bundleRootRelative
                } elseif (-not $hooksInBundle -and (Test-Path -LiteralPath $liveRetiredHooksPath -PathType Leaf)) {
                    New-Item -ItemType Directory -Path (Split-Path -Parent $stagedRetiredHooksPath) -Force | Out-Null
                    Copy-Item -LiteralPath $liveRetiredHooksPath -Destination $stagedRetiredHooksPath -Force
                    $null = Remove-CustomizationRetiredHooksFromFile `
                        -HooksPath $stagedRetiredHooksPath `
                        -Entries $retiredHooksSpec.Entries `
                        -HomePath $HomePath `
                        -Format $retiredHooksSpec.Format `
                        -BundleRootRelative $bundleRootRelative `
                        -DeleteIfEmpty
                }
            }
        }

        # Validate the staged bundle is complete before touching the live destination.
        if (-not (Test-TextContentEqual -Expected $bundleContent -Target $stagedManifest)) {
            throw "Staged plugin bundle manifest validation failed: $stagedManifest"
        }
        $parsedStagedManifest = Get-Content -LiteralPath $stagedManifest -Raw | ConvertFrom-Json
        if ([string]$parsedStagedManifest.name -cne $bundleName -or
            [string]$parsedStagedManifest.managedBy -cne 'agent-customizations') {
            throw "Staged plugin bundle manifest ownership fields are invalid: $stagedManifest"
        }
        if ($instructionsInBundle) {
            $stagedInstruction = Join-Path $staging $instructionRelInsideBundle
            if (-not (Test-TextContentEqual -Expected $instructionContent -Target $stagedInstruction)) {
                throw "Staged plugin bundle instruction validation failed: $stagedInstruction"
            }
        }
        foreach ($expected in $expectedItemMaps) {
            if (-not (Test-Path -LiteralPath $expected.StagedRoot -PathType Container)) {
                throw "Staged plugin bundle is missing $($expected.Item.Kind) '$($expected.Item.Name)'."
            }
            if ($expected.Item.Kind -eq 'Skill' -and
                -not (Test-Path -LiteralPath (Join-Path $expected.StagedRoot 'SKILL.md') -PathType Leaf)) {
                throw "Staged plugin bundle skill '$($expected.Item.Name)' is missing SKILL.md."
            }
            $stagedFiles = Get-RelativeFileMap -Root $expected.StagedRoot -ExcludePrefix $expected.Item.ExcludePrefix
            if ($stagedFiles.Count -ne $expected.ExpectedKeys.Count) {
                throw "Staged plugin bundle $($expected.Item.Kind) '$($expected.Item.Name)' file count mismatch (expected $($expected.ExpectedKeys.Count), found $($stagedFiles.Count))."
            }
            foreach ($expectedKey in $expected.ExpectedKeys) {
                if (-not $stagedFiles.ContainsKey($expectedKey)) {
                    throw "Staged plugin bundle $($expected.Item.Kind) '$($expected.Item.Name)' is missing expected file '$expectedKey'."
                }
            }
        }
        if ($hooksInBundle) {
            foreach ($pair in $stagedHookScripts.GetEnumerator()) {
                $stagedScriptFile = Join-Path $staging $pair.Key
                if (-not (Test-FilesEqual -Source $pair.Value -Target $stagedScriptFile)) {
                    throw "Staged plugin bundle hook script validation failed: $($pair.Key)"
                }
            }
            if (-not (Test-Path -LiteralPath $stagedHooksPath -PathType Leaf)) {
                throw "Staged plugin bundle is missing hooks file: $($subSpec.HooksDestinationRelInsideBundle)"
            }
            foreach ($entry in @($Target.hooks.entries)) {
                $stagedHookState = Get-CustomizationHookState `
                    -HooksPath $stagedHooksPath `
                    -Entry $entry `
                    -HomePath $HomePath `
                    -Format $hookFormat `
                    -BundleRootRelative $bundleRootRelative
                if ($stagedHookState -cne 'InSync') {
                    throw "Staged plugin bundle hook '$($entry.id)' validation failed with state '$stagedHookState'."
                }
            }
        }

        New-Item -ItemType Directory -Path (Split-Path -Parent $bundleDestination) -Force | Out-Null
        if (Test-Path -LiteralPath $bundleDestination -PathType Container) {
            New-Item -ItemType Directory -Path (Split-Path -Parent $bundleBackup) -Force | Out-Null
            try {
                Move-CustomizationDirectoryExact -SourcePath $bundleDestination -DestinationPath $bundleBackup
                $bundleMovedToBackup = $true
            } catch {
                $renameError = $_
                if (-not (Test-IsDirectoryRenameLockError -ErrorRecord $renameError -SourcePath $bundleDestination -DestinationPath $bundleBackup)) {
                    throw
                }
                # Windows denies renaming a directory watched by a running host (such as Antigravity).
                # Back up by copy and mirror the validated staged bundle into place without renaming the root.
                $backupCopyStarted = $true
                try {
                    Copy-CustomizationDirectoryExact -SourcePath $bundleDestination -DestinationPath $bundleBackup
                } catch {
                    throw "Directory rename failed ($($renameError.Exception.Message)), and backup-by-copy fallback also failed: $($_.Exception.Message)"
                }
                $bundleCopiedToBackup = $true
                $inPlaceSyncStarted = $true
                Sync-CustomizationDirectoryFromStaging -SourcePath $staging -DestinationPath $bundleDestination
                $syncedInPlace = $true
            }
        }
        if (-not $syncedInPlace) {
            Move-CustomizationDirectoryExact -SourcePath $staging -DestinationPath $bundleDestination
        }
    } catch {
        $originalError = $_
        $recoveryErrors = [Collections.Generic.List[string]]::new()
        if ($bundleMovedToBackup -and (Test-Path -LiteralPath $bundleBackup)) {
            if (-not (Test-Path -LiteralPath $bundleDestination)) {
                try {
                    [IO.Directory]::Move($bundleBackup, $bundleDestination)
                } catch {
                    $recoveryErrors.Add("Failed to restore previous plugin bundle from '$bundleBackup' to '$bundleDestination': $($_.Exception.Message)")
                }
            } else {
                $recoveryErrors.Add("Rollback conflict: preserved existing path at '$bundleDestination'; previous plugin bundle remains intact at '$bundleBackup'")
            }
        } elseif ($inPlaceSyncStarted -and $bundleCopiedToBackup -and (Test-Path -LiteralPath $bundleBackup -PathType Container)) {
            try {
                Sync-CustomizationDirectoryFromStaging -SourcePath $bundleBackup -DestinationPath $bundleDestination
            } catch {
                $recoveryErrors.Add("Failed to restore previous plugin bundle in place from '$bundleBackup' to '$bundleDestination': $($_.Exception.Message)")
            }
        } elseif ($backupCopyStarted -and (-not $bundleCopiedToBackup) -and (Test-Path -LiteralPath $bundleBackup)) {
            try {
                Remove-Item -LiteralPath $bundleBackup -Recurse -Force
            } catch {
                $recoveryErrors.Add("Failed to remove partial plugin bundle backup '$bundleBackup': $($_.Exception.Message)")
            }
        }
        if (Test-Path -LiteralPath $staging) {
            try {
                Remove-Item -LiteralPath $staging -Recurse -Force
            } catch {
                $recoveryErrors.Add("Failed to remove staged plugin bundle '$staging': $($_.Exception.Message)")
            }
        }
        $errorMessage = "Failed to install plugin bundle '$bundleName' at '$bundleDestination': $($originalError.Exception.Message)"
        if ($recoveryErrors.Count -gt 0) {
            $errorMessage += ' Recovery errors: ' + ($recoveryErrors -join '; ')
        }
        throw $errorMessage
    }

    if ($syncedInPlace -and (Test-Path -LiteralPath $staging)) {
        try {
            Remove-Item -LiteralPath $staging -Recurse -Force
        } catch {
            Write-Warning "Failed to remove staged plugin bundle '$staging' after in-place sync: $($_.Exception.Message)"
        }
    }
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
    return [String]::Equals($sourceText, $targetText, [StringComparison]::Ordinal)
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
    return [String]::Equals($Expected.Replace("`r`n", "`n"), $actual, [StringComparison]::Ordinal)
}

function Test-AntigravityGroupedHookEvent {
    param([Parameter(Mandatory)][string]$EventName)

    return $EventName -cin @('PreToolUse', 'PostToolUse')
}

function Get-AntigravityObjectProperty {
    param(
        [AllowNull()]$Object,
        [Parameter(Mandatory)][string]$Name
    )

    if ($null -eq $Object) {
        return [pscustomobject]@{ Exists = $false; Value = $null }
    }
    if ($Object -is [Collections.IDictionary]) {
        foreach ($key in $Object.Keys) {
            if ([string]$key -ceq $Name) {
                return [pscustomobject]@{ Exists = $true; Value = $Object[$key] }
            }
        }
        return [pscustomobject]@{ Exists = $false; Value = $null }
    }
    if ($Object -is [PSCustomObject]) {
        foreach ($prop in $Object.PSObject.Properties) {
            if ($prop.Name -ceq $Name) {
                return [pscustomobject]@{ Exists = $true; Value = $prop.Value }
            }
        }
    }
    return [pscustomobject]@{ Exists = $false; Value = $null }
}

function Test-AntigravityCommandHandlerObject {
    param([AllowNull()]$Item)

    if ($null -eq $Item -or ($Item -isnot [PSCustomObject] -and $Item -isnot [Collections.IDictionary])) {
        return $false
    }
    $matcherProp = Get-AntigravityObjectProperty -Object $Item -Name 'matcher'
    $hooksProp = Get-AntigravityObjectProperty -Object $Item -Name 'hooks'
    if ($matcherProp.Exists -or $hooksProp.Exists) {
        return $false
    }
    $commandProp = Get-AntigravityObjectProperty -Object $Item -Name 'command'
    if (-not $commandProp.Exists -or $commandProp.Value -isnot [string] -or [string]::IsNullOrWhiteSpace($commandProp.Value)) {
        return $false
    }
    return $true
}

function Test-AntigravityEventArrayShape {
    param(
        [Parameter(Mandatory)][string]$EventName,
        [AllowNull()]$EventValue,
        [ref]$ErrorReason
    )

    $setReason = {
        param([string]$Message)
        if ($null -ne $ErrorReason) {
            $ErrorReason.Value = $Message
        }
    }

    if ($null -eq $EventValue -or $EventValue -isnot [System.Array]) {
        & $setReason "event '$EventName' value must be an array"
        return $false
    }

    $isGrouped = Test-AntigravityGroupedHookEvent -EventName $EventName
    for ($idx = 0; $idx -lt $EventValue.Length; $idx++) {
        $item = $EventValue[$idx]
        if ($isGrouped) {
            if ($null -eq $item -or ($item -isnot [PSCustomObject] -and $item -isnot [Collections.IDictionary])) {
                & $setReason "entry [$idx] in grouped event '$EventName' must be a group object with a 'hooks' array"
                return $false
            }
            $commandProp = Get-AntigravityObjectProperty -Object $item -Name 'command'
            if ($commandProp.Exists) {
                & $setReason "entry [$idx] in grouped event '$EventName' must be a group object, not a flat command handler"
                return $false
            }
            $matcherProp = Get-AntigravityObjectProperty -Object $item -Name 'matcher'
            if ($matcherProp.Exists -and $null -ne $matcherProp.Value -and $matcherProp.Value -isnot [string]) {
                & $setReason "entry [$idx] in grouped event '$EventName' has a non-string 'matcher' property"
                return $false
            }
            $hooksProp = Get-AntigravityObjectProperty -Object $item -Name 'hooks'
            if (-not $hooksProp.Exists -or $null -eq $hooksProp.Value -or $hooksProp.Value -isnot [System.Array]) {
                & $setReason "entry [$idx] in grouped event '$EventName' must contain a 'hooks' array of command handler objects"
                return $false
            }
            for ($hIdx = 0; $hIdx -lt $hooksProp.Value.Length; $hIdx++) {
                if (-not (Test-AntigravityCommandHandlerObject -Item $hooksProp.Value[$hIdx])) {
                    & $setReason "entry [$idx].hooks[$hIdx] in grouped event '$EventName' must be a command handler object with a 'command' string and no 'matcher' or 'hooks' properties"
                    return $false
                }
            }
        } else {
            if (-not (Test-AntigravityCommandHandlerObject -Item $item)) {
                & $setReason "entry [$idx] in flat event '$EventName' must be a command handler object with a 'command' string and no 'matcher' or 'hooks' properties"
                return $false
            }
        }
    }

    return $true
}

function Get-CustomizationHookCommand {
    param(
        [Parameter(Mandatory)][string]$HomePath,
        [Parameter(Mandatory)]$Entry,
        [ValidateSet('codex', 'claude', 'antigravity')][string]$Format = 'codex',
        [string]$BundleRootRelative,
        [switch]$WithoutManagedIdentity
    )

    $scriptPath = Join-Path $HomePath ([string]$Entry.script)
    if ($Format -eq 'antigravity' -and -not [string]::IsNullOrWhiteSpace($BundleRootRelative)) {
        # Antigravity runs plugin hooks with the plugin directory containing hooks.json
        # as the working directory, so bundle-internal scripts use relative ./hooks/... paths.
        $normalizedScript = ([string]$Entry.script).Replace('\', '/')
        $bundlePrefix = $BundleRootRelative.TrimEnd('/', '\').Replace('\', '/') + '/'
        if ($normalizedScript.StartsWith($bundlePrefix, [StringComparison]::OrdinalIgnoreCase)) {
            $scriptPath = './' + $normalizedScript.Substring($bundlePrefix.Length)
        }
    }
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
        [Parameter(Mandatory)][string]$HomePath,
        [ValidateSet('codex', 'claude', 'antigravity')][string]$Format = 'codex',
        [string]$BundleRootRelative
    )

    $expectedCommand = Get-CustomizationHookCommand -HomePath $HomePath -Entry $Entry -Format $Format -BundleRootRelative $BundleRootRelative
    $legacyCommand = Get-CustomizationHookCommand -HomePath $HomePath -Entry $Entry -Format $Format -BundleRootRelative $BundleRootRelative -WithoutManagedIdentity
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
        [AllowNull()]$Group,
        [Parameter(Mandatory)]$Handler,
        [Parameter(Mandatory)]$Entry,
        [Parameter(Mandatory)][string]$HomePath,
        [ValidateSet('codex', 'claude', 'antigravity')][string]$Format = 'codex',
        [string]$BundleRootRelative
    )

    $expectedMatcher = if ($Entry.PSObject.Properties.Name -contains 'matcher') { [string]$Entry.matcher } else { '' }
    $expectedCommand = Get-CustomizationHookCommand -HomePath $HomePath -Entry $Entry -Format $Format -BundleRootRelative $BundleRootRelative
    $expectedAsync = $Entry.PSObject.Properties.Name -contains 'async' -and [bool]$Entry.async

    if ($Format -eq 'antigravity') {
        $isGrouped = Test-AntigravityGroupedHookEvent -EventName ([string]$Entry.event)
        if ($isGrouped) {
            if ($null -eq $Group) { return $false }
            $actualMatcher = if ($Group.PSObject.Properties.Name -contains 'matcher') { [string]$Group.matcher } else { '' }
            if ($actualMatcher -cne $expectedMatcher) { return $false }
        } else {
            if ($null -ne $Group) { return $false }
        }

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

    if ($null -eq $Group) { return $false }
    $actualMatcher = if ($Group.PSObject.Properties.Name -contains 'matcher') { [string]$Group.matcher } else { '' }
    if ($actualMatcher -cne $expectedMatcher) { return $false }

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
        [ValidateSet('codex', 'claude', 'antigravity')][string]$Format = 'codex',
        [string]$BundleRootRelative
    )

    if (-not (Test-Path -LiteralPath $HooksPath -PathType Leaf)) { return 'Missing' }
    try {
        $config = Get-Content -LiteralPath $HooksPath -Raw | ConvertFrom-Json
    } catch {
        return 'Different'
    }

    if ($Format -eq 'antigravity') {
        if ($null -eq $config -or $config -isnot [PSCustomObject]) { return 'Different' }
        $candidateCount = 0
        $exactCount = 0
        $expectedHookName = if ($Entry.PSObject.Properties['hookName']) { [string]$Entry.hookName } else { '' }
        $expectedEvent = [string]$Entry.event
        $expectedGrouped = Test-AntigravityGroupedHookEvent -EventName $expectedEvent

        if (-not [string]::IsNullOrWhiteSpace($expectedHookName)) {
            $expectedBlockProp = $config.PSObject.Properties[$expectedHookName]
            if ($null -ne $expectedBlockProp) {
                if ($null -eq $expectedBlockProp.Value -or $expectedBlockProp.Value -isnot [PSCustomObject]) {
                    return 'Different'
                }
                $expectedEventProp = $expectedBlockProp.Value.PSObject.Properties[$expectedEvent]
                if ($null -ne $expectedEventProp) {
                    if (-not (Test-AntigravityEventArrayShape -EventName $expectedEvent -EventValue $expectedEventProp.Value)) {
                        return 'Different'
                    }
                }
            }
        }

        foreach ($hookNameProp in $config.PSObject.Properties) {
            if ($null -eq $hookNameProp.Value -or $hookNameProp.Value -isnot [PSCustomObject]) { continue }
            foreach ($eventProp in $hookNameProp.Value.PSObject.Properties) {
                $isArray = ($eventProp.Value -is [System.Array])
                foreach ($item in @($eventProp.Value)) {
                    if ($null -eq $item -or $item -isnot [PSCustomObject]) { continue }
                    $hooksProp = $item.PSObject.Properties['hooks']
                    if ($null -ne $hooksProp) {
                        $hooksArrayValid = ($hooksProp.Value -is [System.Array])
                        foreach ($handler in @($hooksProp.Value)) {
                            if ($null -eq $handler -or $handler -isnot [PSCustomObject]) { continue }
                            if (-not (Test-CustomizationHookHandlerIdentity -Handler $handler -Entry $Entry -HomePath $HomePath -Format 'antigravity' -BundleRootRelative $BundleRootRelative)) { continue }
                            $candidateCount++
                            if ($isArray -and $hooksArrayValid -and
                                $hookNameProp.Name -ceq $expectedHookName -and
                                $eventProp.Name -ceq $expectedEvent -and
                                $expectedGrouped -and
                                (Test-CustomizationHookDefinition -Group $item -Handler $handler -Entry $Entry -HomePath $HomePath -Format 'antigravity' -BundleRootRelative $BundleRootRelative)) {
                                $exactCount++
                            }
                        }
                    } else {
                        if (-not (Test-CustomizationHookHandlerIdentity -Handler $item -Entry $Entry -HomePath $HomePath -Format 'antigravity' -BundleRootRelative $BundleRootRelative)) { continue }
                        $candidateCount++
                        if ($isArray -and
                            $hookNameProp.Name -ceq $expectedHookName -and
                            $eventProp.Name -ceq $expectedEvent -and
                            (-not $expectedGrouped) -and
                            (Test-CustomizationHookDefinition -Group $null -Handler $item -Entry $Entry -HomePath $HomePath -Format 'antigravity' -BundleRootRelative $BundleRootRelative)) {
                            $exactCount++
                        }
                    }
                }
            }
        }

        if ($candidateCount -eq 0) { return 'Missing' }
        if ($candidateCount -eq 1 -and $exactCount -eq 1) { return 'InSync' }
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
                if (-not (Test-CustomizationHookHandlerIdentity -Handler $handler -Entry $Entry -HomePath $HomePath -Format $Format -BundleRootRelative $BundleRootRelative)) { continue }
                $candidateCount++
                if ($eventProperty.Name -ceq [string]$Entry.event -and
                    (Test-CustomizationHookDefinition -Group $group -Handler $handler -Entry $Entry -HomePath $HomePath -Format $Format -BundleRootRelative $BundleRootRelative)) {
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
        [Parameter(Mandatory)][string]$HomePath,
        [ValidateSet('codex', 'claude', 'antigravity')][string]$Format = 'codex',
        [string]$BundleRootRelative
    )

    $asObject = [pscustomobject]$Handler
    return Test-CustomizationHookHandlerIdentity -Handler $asObject -Entry $Entry -HomePath $HomePath -Format $Format -BundleRootRelative $BundleRootRelative
}

function Update-CustomizationHookFile {
    param(
        [Parameter(Mandatory)][string]$HooksPath,
        [Parameter(Mandatory)][object[]]$Entries,
        [Parameter(Mandatory)][string]$HomePath,
        [ValidateSet('codex', 'claude', 'antigravity')][string]$Format = 'codex',
        [string]$BundleRootRelative
    )

    $config = if (Test-Path -LiteralPath $HooksPath -PathType Leaf) {
        Get-Content -LiteralPath $HooksPath -Raw | ConvertFrom-Json -AsHashtable
    } else {
        [ordered]@{}
    }
    if ($config -isnot [Collections.IDictionary]) {
        throw "Refusing to update a hook file whose root is not an object: $HooksPath"
    }

    if ($Format -eq 'antigravity') {
        foreach ($entry in $Entries) {
            $hookNameProp = $entry.PSObject.Properties['hookName']
            $hookName = if ($hookNameProp) { [string]$hookNameProp.Value } else { '' }
            if ([string]::IsNullOrWhiteSpace($hookName)) {
                throw "Antigravity hook '$($entry.id)' requires a non-empty hookName."
            }
            $event = [string]$entry.event
            $isGrouped = Test-AntigravityGroupedHookEvent -EventName $event

            foreach ($configuredHookName in @($config.Keys)) {
                if ($config[$configuredHookName] -isnot [Collections.IDictionary]) { continue }
                $hookBlock = $config[$configuredHookName]
                $removedFromBlock = $false
                foreach ($configuredEvent in @($hookBlock.Keys)) {
                    $removedFromEvent = $false
                    $updatedEventItems = [Collections.Generic.List[object]]::new()
                    foreach ($item in @($hookBlock[$configuredEvent])) {
                        if ($item -isnot [Collections.IDictionary]) {
                            $updatedEventItems.Add($item)
                            continue
                        }
                        if ($item.Contains('hooks')) {
                            $removedFromItem = $false
                            $remainingHandlers = [Collections.Generic.List[object]]::new()
                            foreach ($handler in @($item['hooks'])) {
                                if ($handler -is [Collections.IDictionary] -and
                                    (Test-CustomizationHookHandlerMapIdentity -Handler $handler -Entry $entry -HomePath $HomePath -Format 'antigravity' -BundleRootRelative $BundleRootRelative)) {
                                    $removedFromItem = $true
                                    $removedFromEvent = $true
                                    $removedFromBlock = $true
                                } else {
                                    $remainingHandlers.Add($handler)
                                }
                            }
                            if ($removedFromItem) {
                                if ($remainingHandlers.Count -gt 0) {
                                    $item['hooks'] = $remainingHandlers.ToArray()
                                    $updatedEventItems.Add($item)
                                }
                            } else {
                                $updatedEventItems.Add($item)
                            }
                        } else {
                            if (Test-CustomizationHookHandlerMapIdentity -Handler $item -Entry $entry -HomePath $HomePath -Format 'antigravity' -BundleRootRelative $BundleRootRelative) {
                                $removedFromEvent = $true
                                $removedFromBlock = $true
                            } else {
                                $updatedEventItems.Add($item)
                            }
                        }
                    }
                    if ($removedFromEvent) {
                        if ($updatedEventItems.Count -eq 0) {
                            $hookBlock.Remove($configuredEvent)
                        } else {
                            $hookBlock[$configuredEvent] = $updatedEventItems.ToArray()
                        }
                    }
                }
                if ($removedFromBlock -and $hookBlock.Count -eq 0) {
                    $config.Remove($configuredHookName)
                }
            }

            if (-not $config.Contains($hookName)) {
                $config[$hookName] = [ordered]@{}
            } elseif ($config[$hookName] -isnot [Collections.IDictionary]) {
                throw "Refusing to replace an Antigravity hook file whose '$hookName' value is not an object: $HooksPath"
            }

            $command = Get-CustomizationHookCommand -HomePath $HomePath -Entry $entry -Format 'antigravity' -BundleRootRelative $BundleRootRelative
            $handler = [ordered]@{
                type = 'command'
                command = $command
                timeout = [int]$entry.timeout
            }
            if ($entry.PSObject.Properties.Name -contains 'async' -and [bool]$entry.async) {
                $handler['async'] = $true
            }

            $targetEventItems = [Collections.Generic.List[object]]::new()
            if ($config[$hookName].Contains($event)) {
                $shapeError = ''
                if (-not (Test-AntigravityEventArrayShape -EventName $event -EventValue $config[$hookName][$event] -ErrorReason ([ref]$shapeError))) {
                    throw "Refusing to update Antigravity hook file '$HooksPath': invalid entry in manifest-owned event '$hookName.$event' ($shapeError)."
                }
                foreach ($existingItem in @($config[$hookName][$event])) { $targetEventItems.Add($existingItem) }
            }
            if ($isGrouped) {
                $newGroup = [ordered]@{}
                if ($entry.PSObject.Properties.Name -contains 'matcher') {
                    $newGroup['matcher'] = [string]$entry.matcher
                }
                $newGroup['hooks'] = @($handler)
                $targetEventItems.Add($newGroup)
            } else {
                $targetEventItems.Add($handler)
            }
            $config[$hookName][$event] = $targetEventItems.ToArray()
        }

        $directory = Split-Path -Parent $HooksPath
        $null = New-Item -ItemType Directory -Path $directory -Force
        $temporary = Join-Path $directory ('.hooks.install-' + [guid]::NewGuid().ToString('N') + '.json')
        $jsonText = ($config | ConvertTo-Json -Depth 20).Replace("`r`n", "`n").TrimEnd([char[]]"`r`n") + "`n"
        [IO.File]::WriteAllText($temporary, $jsonText, [Text.UTF8Encoding]::new($false))
        Move-Item -LiteralPath $temporary -Destination $HooksPath -Force
        return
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
                            -not (Test-CustomizationHookHandlerMapIdentity -Handler $handler -Entry $entry -HomePath $HomePath -Format $Format -BundleRootRelative $BundleRootRelative)) {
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

        $command = Get-CustomizationHookCommand -HomePath $HomePath -Entry $entry -Format $Format -BundleRootRelative $BundleRootRelative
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
    $jsonText = ($config | ConvertTo-Json -Depth 20).Replace("`r`n", "`n").TrimEnd([char[]]"`r`n") + "`n"
    [IO.File]::WriteAllText($temporary, $jsonText, [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $temporary -Destination $HooksPath -Force
}

function Test-CustomizationRetiredHookPresent {
    param(
        [Parameter(Mandatory)][string]$HooksPath,
        [Parameter(Mandatory)]$Entry,
        [Parameter(Mandatory)][string]$HomePath,
        [ValidateSet('codex', 'claude', 'antigravity')][string]$Format = 'codex',
        [string]$BundleRootRelative
    )

    if (-not (Test-Path -LiteralPath $HooksPath -PathType Leaf)) { return $false }
    try {
        $config = Get-Content -LiteralPath $HooksPath -Raw | ConvertFrom-Json
    } catch {
        return $false
    }
    if (-not $config -or $config -isnot [PSCustomObject]) { return $false }
    if ($Format -eq 'antigravity') {
        foreach ($hookNameProp in $config.PSObject.Properties) {
            if ($null -eq $hookNameProp.Value -or $hookNameProp.Value -isnot [PSCustomObject]) { continue }
            foreach ($eventProp in $hookNameProp.Value.PSObject.Properties) {
                foreach ($item in @($eventProp.Value)) {
                    if ($null -eq $item -or $item -isnot [PSCustomObject]) { continue }
                    $hooksProp = $item.PSObject.Properties['hooks']
                    if ($null -ne $hooksProp) {
                        foreach ($handler in @($hooksProp.Value)) {
                            if ($null -eq $handler -or $handler -isnot [PSCustomObject]) { continue }
                            if (Test-CustomizationHookHandlerIdentity -Handler $handler -Entry $Entry -HomePath $HomePath -Format 'antigravity' -BundleRootRelative $BundleRootRelative) {
                                return $true
                            }
                        }
                    } elseif (Test-CustomizationHookHandlerIdentity -Handler $item -Entry $Entry -HomePath $HomePath -Format 'antigravity' -BundleRootRelative $BundleRootRelative) {
                        return $true
                    }
                }
            }
        }
        return $false
    }
    if ($null -eq $config.PSObject.Properties['hooks'] -or -not $config.hooks) { return $false }
    foreach ($eventProperty in $config.hooks.PSObject.Properties) {
        foreach ($group in @($eventProperty.Value)) {
            if ($null -eq $group -or $null -eq $group.PSObject.Properties['hooks']) { continue }
            foreach ($handler in @($group.hooks)) {
                if ($null -eq $handler) { continue }
                if (Test-CustomizationHookHandlerIdentity -Handler $handler -Entry $Entry -HomePath $HomePath -Format $Format -BundleRootRelative $BundleRootRelative) {
                    return $true
                }
            }
        }
    }
    return $false
}

function Remove-CustomizationRetiredHooksFromFile {
    param(
        [Parameter(Mandatory)][string]$HooksPath,
        [Parameter(Mandatory)][object[]]$Entries,
        [Parameter(Mandatory)][string]$HomePath,
        [ValidateSet('codex', 'claude', 'antigravity')][string]$Format = 'codex',
        [string]$BundleRootRelative,
        [switch]$DeleteIfEmpty
    )

    if (-not (Test-Path -LiteralPath $HooksPath -PathType Leaf)) { return 0 }
    $config = Get-Content -LiteralPath $HooksPath -Raw | ConvertFrom-Json -AsHashtable
    if ($config -isnot [Collections.IDictionary]) {
        throw "Refusing to update a hook file whose root is not an object: $HooksPath"
    }

    if ($Format -eq 'antigravity') {
        $changed = $false
        foreach ($entry in $Entries) {
            foreach ($configuredHookName in @($config.Keys)) {
                if ($config[$configuredHookName] -isnot [Collections.IDictionary]) { continue }
                $hookBlock = $config[$configuredHookName]
                $removedFromBlock = $false
                foreach ($configuredEvent in @($hookBlock.Keys)) {
                    $removedFromEvent = $false
                    $updatedEventItems = [Collections.Generic.List[object]]::new()
                    foreach ($item in @($hookBlock[$configuredEvent])) {
                        if ($item -isnot [Collections.IDictionary]) {
                            $updatedEventItems.Add($item)
                            continue
                        }
                        if ($item.Contains('hooks')) {
                            $removedFromItem = $false
                            $remainingHandlers = [Collections.Generic.List[object]]::new()
                            foreach ($handler in @($item['hooks'])) {
                                if ($handler -is [Collections.IDictionary] -and
                                    (Test-CustomizationHookHandlerMapIdentity -Handler $handler -Entry $entry -HomePath $HomePath -Format 'antigravity' -BundleRootRelative $BundleRootRelative)) {
                                    $removedFromItem = $true
                                    $removedFromEvent = $true
                                    $removedFromBlock = $true
                                    $changed = $true
                                } else {
                                    $remainingHandlers.Add($handler)
                                }
                            }
                            if ($removedFromItem) {
                                if ($remainingHandlers.Count -gt 0) {
                                    $item['hooks'] = $remainingHandlers.ToArray()
                                    $updatedEventItems.Add($item)
                                }
                            } else {
                                $updatedEventItems.Add($item)
                            }
                        } else {
                            if (Test-CustomizationHookHandlerMapIdentity -Handler $item -Entry $entry -HomePath $HomePath -Format 'antigravity' -BundleRootRelative $BundleRootRelative) {
                                $removedFromEvent = $true
                                $removedFromBlock = $true
                                $changed = $true
                            } else {
                                $updatedEventItems.Add($item)
                            }
                        }
                    }
                    if ($removedFromEvent) {
                        if ($updatedEventItems.Count -eq 0) {
                            $hookBlock.Remove($configuredEvent)
                        } else {
                            $hookBlock[$configuredEvent] = $updatedEventItems.ToArray()
                        }
                    }
                }
                if ($removedFromBlock -and $hookBlock.Count -eq 0) {
                    $config.Remove($configuredHookName)
                }
            }
        }
        if ($DeleteIfEmpty -and $config.Count -eq 0) {
            Remove-Item -LiteralPath $HooksPath -Force
            return 0
        }
        if ($changed) {
            $directory = Split-Path -Parent $HooksPath
            $temporary = Join-Path $directory ('.hooks.install-' + [guid]::NewGuid().ToString('N') + '.json')
            $jsonText = ($config | ConvertTo-Json -Depth 20).Replace("`r`n", "`n").TrimEnd([char[]]"`r`n") + "`n"
            [IO.File]::WriteAllText($temporary, $jsonText, [Text.UTF8Encoding]::new($false))
            Move-Item -LiteralPath $temporary -Destination $HooksPath -Force
        }
        return $config.Count
    }

    if (-not $config.Contains('hooks') -or $config['hooks'] -isnot [Collections.IDictionary]) {
        return 0
    }

    $changed = $false
    foreach ($entry in $Entries) {
        foreach ($configuredEvent in @($config['hooks'].Keys)) {
            $updatedConfiguredGroups = [Collections.Generic.List[object]]::new()
            foreach ($group in @($config['hooks'][$configuredEvent])) {
                if ($group -isnot [Collections.IDictionary]) {
                    $updatedConfiguredGroups.Add($group)
                    continue
                }
                $remainingHandlers = [Collections.Generic.List[object]]::new()
                foreach ($handler in @($group['hooks'])) {
                    if ($handler -is [Collections.IDictionary] -and
                        (Test-CustomizationHookHandlerMapIdentity -Handler $handler -Entry $entry -HomePath $HomePath -Format $Format -BundleRootRelative $BundleRootRelative)) {
                        $changed = $true
                    } else {
                        $remainingHandlers.Add($handler)
                    }
                }
                if ($remainingHandlers.Count -gt 0) {
                    $group['hooks'] = $remainingHandlers.ToArray()
                    $updatedConfiguredGroups.Add($group)
                }
            }
            if ($updatedConfiguredGroups.Count -eq 0) {
                $config['hooks'].Remove($configuredEvent)
            } else {
                $config['hooks'][$configuredEvent] = $updatedConfiguredGroups.ToArray()
            }
        }
    }

    if (-not $changed) { return $config['hooks'].Count }
    $directory = Split-Path -Parent $HooksPath
    $temporary = Join-Path $directory ('.hooks.install-' + [guid]::NewGuid().ToString('N') + '.json')
    $jsonText = ($config | ConvertTo-Json -Depth 20).Replace("`r`n", "`n").TrimEnd([char[]]"`r`n") + "`n"
    [IO.File]::WriteAllText($temporary, $jsonText, [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $temporary -Destination $HooksPath -Force
    return $config['hooks'].Count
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

    $hasPluginBundle = ($null -ne $target.PSObject.Properties['pluginBundle'] -and $null -ne $target.pluginBundle)
    $bundleRootRelative = $null
    $bundleSubSpec = $null
    $reportedBundlePaths = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

    if ($hasPluginBundle) {
        $bundleRootRelative = ([string]$target.pluginBundle.root).TrimEnd('/', '\').Replace('\', '/')
        $bundleSubSpec = Get-CustomizationPluginBundleSubdirectorySpec -Target $target
        $bundleRootPath = Join-Path $HomePath $bundleRootRelative
        $bundleRelativePath = ($bundleRootRelative + '/plugin.json').Replace('\', '/')
        $bundleContent = Get-CustomizationPluginBundleContent -Target $target
        $bundleTarget = Join-Path $HomePath $bundleRelativePath
        $bundleState = if ((Test-Path -LiteralPath $bundleRootPath -PathType Leaf) -or
            (Test-Path -LiteralPath $bundleTarget -PathType Container)) {
            'Different'
        } elseif (-not (Test-Path -LiteralPath $bundleTarget -PathType Leaf)) {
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

        if (Test-Path -LiteralPath $bundleRootPath -PathType Container) {
            $bundleName = [string]$target.pluginBundle.name
            $addExtraEntry = {
                param([IO.FileSystemInfo]$FsEntry)
                if ($FsEntry.PSIsContainer) {
                    $nestedFiles = @(Get-ChildItem -LiteralPath $FsEntry.FullName -Recurse -File -Force)
                    if ($nestedFiles.Count -eq 0) {
                        $relInside = [IO.Path]::GetRelativePath($bundleRootPath, $FsEntry.FullName).Replace('\', '/')
                        $entryRelative = ($bundleRootRelative + '/' + $relInside).Replace('\', '/')
                        if ($reportedBundlePaths.Add($entryRelative)) {
                            $results.Add([pscustomobject]@{
                                Target = $TargetName
                                Kind = 'PluginBundle'
                                Name = $bundleName
                                RelativePath = $entryRelative
                                State = 'Extra'
                            })
                        }
                    } else {
                        foreach ($nestedFile in $nestedFiles) {
                            $nestedRel = [IO.Path]::GetRelativePath($bundleRootPath, $nestedFile.FullName).Replace('\', '/')
                            $entryRelative = ($bundleRootRelative + '/' + $nestedRel).Replace('\', '/')
                            if ($reportedBundlePaths.Add($entryRelative)) {
                                $results.Add([pscustomobject]@{
                                    Target = $TargetName
                                    Kind = 'PluginBundle'
                                    Name = $bundleName
                                    RelativePath = $entryRelative
                                    State = 'Extra'
                                })
                            }
                        }
                    }
                } else {
                    $relInside = [IO.Path]::GetRelativePath($bundleRootPath, $FsEntry.FullName).Replace('\', '/')
                    $entryRelative = ($bundleRootRelative + '/' + $relInside).Replace('\', '/')
                    if ($reportedBundlePaths.Add($entryRelative)) {
                        $results.Add([pscustomobject]@{
                            Target = $TargetName
                            Kind = 'PluginBundle'
                            Name = $bundleName
                            RelativePath = $entryRelative
                            State = 'Extra'
                        })
                    }
                }
            }

            foreach ($shadowRel in @('.antigravity-plugin/plugin.json', '.gemini-plugin/plugin.json')) {
                $shadowPath = Join-Path $bundleRootPath $shadowRel
                if (Test-Path -LiteralPath $shadowPath) {
                    $shadowRelative = ($bundleRootRelative + '/' + $shadowRel).Replace('\', '/')
                    if ($reportedBundlePaths.Add($shadowRelative)) {
                        $results.Add([pscustomobject]@{
                            Target = $TargetName
                            Kind = 'PluginBundle'
                            Name = $bundleName
                            RelativePath = $shadowRelative
                            State = 'Extra'
                        })
                    }
                }
            }

            $retiredHooksSpecForStatus = Get-CustomizationRetiredHooksSpec -Target $target
            $retiredHooksDestInsideBundleForStatus = $null
            if ($null -ne $retiredHooksSpecForStatus) {
                $rhNorm = $retiredHooksSpecForStatus.Destination.Replace('\', '/')
                $bPrefix = $bundleRootRelative + '/'
                if ($rhNorm.StartsWith($bPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                    $retiredHooksDestInsideBundleForStatus = $rhNorm.Substring($bPrefix.Length)
                }
            }

            $allowedTopLevel = Get-CustomizationPluginBundleAllowedTopLevel -Target $target
            foreach ($entry in Get-ChildItem -LiteralPath $bundleRootPath -Force) {
                $matchedKey = $null
                foreach ($allowedName in $allowedTopLevel.Keys) {
                    if ($entry.Name -ceq $allowedName) {
                        $matchedKey = $allowedName
                        break
                    }
                }
                if ($null -ne $matchedKey) {
                    $expectedKind = $allowedTopLevel[$matchedKey]
                    $wrongType = ($expectedKind -eq 'File' -and $entry.PSIsContainer) -or
                        ($expectedKind -eq 'Directory' -and -not $entry.PSIsContainer)
                    if ($wrongType -and $matchedKey -cne 'plugin.json') {
                        $entryRelative = ($bundleRootRelative + '/' + $entry.Name).Replace('\', '/')
                        if ($reportedBundlePaths.Add($entryRelative)) {
                            $results.Add([pscustomobject]@{
                                Target = $TargetName
                                Kind = 'PluginBundle'
                                Name = $bundleName
                                RelativePath = $entryRelative
                                State = 'Different'
                            })
                        }
                    }
                    continue
                }

                if ($null -ne $retiredHooksSpecForStatus -and
                    -not [string]::IsNullOrWhiteSpace($retiredHooksDestInsideBundleForStatus) -and
                    $entry.Name -ceq $retiredHooksDestInsideBundleForStatus -and
                    -not $entry.PSIsContainer -and
                    $retiredHooksSpecForStatus.Format -eq 'antigravity' -and
                    (Test-CustomizationAntigravityHooksFileValid -HooksPath $entry.FullName)) {
                    $hasRetiredInFile = $false
                    foreach ($rhEntry in @($retiredHooksSpecForStatus.Entries)) {
                        if (Test-CustomizationRetiredHookPresent -HooksPath $entry.FullName -Entry $rhEntry -HomePath $HomePath -Format 'antigravity' -BundleRootRelative $bundleRootRelative) {
                            $hasRetiredInFile = $true
                            break
                        }
                    }
                    $parsedUserHooks = Get-Content -LiteralPath $entry.FullName -Raw | ConvertFrom-Json
                    $hasAnyGroup = @($parsedUserHooks.PSObject.Properties).Count -gt 0
                    if (-not $hasRetiredInFile -and $hasAnyGroup) {
                        continue
                    }
                }

                & $addExtraEntry $entry
            }

            $subSpec = $bundleSubSpec
            if (-not [string]::IsNullOrWhiteSpace($subSpec.InstructionParentRel)) {
                $instructionDirPath = Join-Path $bundleRootPath $subSpec.InstructionParentRel
                if (Test-Path -LiteralPath $instructionDirPath -PathType Container) {
                    foreach ($child in Get-ChildItem -LiteralPath $instructionDirPath -Force) {
                        if ($child.Name -cne $subSpec.InstructionLeafName) {
                            & $addExtraEntry $child
                        }
                    }
                }
            }
            if (-not [string]::IsNullOrWhiteSpace($subSpec.SkillsRelInsideBundle)) {
                $skillsDirPath = Join-Path $bundleRootPath $subSpec.SkillsRelInsideBundle
                if (Test-Path -LiteralPath $skillsDirPath -PathType Container) {
                    foreach ($child in Get-ChildItem -LiteralPath $skillsDirPath -Force) {
                        $isOwnedSkill = $false
                        foreach ($ownedName in $subSpec.OwnedSkillNames) {
                            if ($child.Name -ceq $ownedName) {
                                $isOwnedSkill = $true
                                break
                            }
                        }
                        if (-not $isOwnedSkill) {
                            & $addExtraEntry $child
                        } elseif (-not $child.PSIsContainer) {
                            $entryRelative = ($bundleRootRelative + '/' + $subSpec.SkillsRelInsideBundle + '/' + $child.Name).Replace('\', '/')
                            if ($reportedBundlePaths.Add($entryRelative)) {
                                $results.Add([pscustomobject]@{
                                    Target = $TargetName
                                    Kind = 'PluginBundle'
                                    Name = $bundleName
                                    RelativePath = $entryRelative
                                    State = 'Different'
                                })
                            }
                        }
                    }
                }
            }
            foreach ($topHookDir in $subSpec.OwnedHookTopDirs) {
                $hooksDirPath = Join-Path $bundleRootPath $topHookDir
                if (-not (Test-Path -LiteralPath $hooksDirPath -PathType Container)) { continue }
                $reportedHookDirPrefixes = [Collections.Generic.List[string]]::new()
                foreach ($child in Get-ChildItem -LiteralPath $hooksDirPath -Recurse -Force | Sort-Object FullName) {
                    $relInside = [IO.Path]::GetRelativePath($bundleRootPath, $child.FullName).Replace('\', '/')
                    $underReportedDir = $false
                    foreach ($prefix in $reportedHookDirPrefixes) {
                        if ($relInside.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                            $underReportedDir = $true
                            break
                        }
                    }
                    if ($underReportedDir) { continue }

                    $isOwnedScript = $false
                    foreach ($ownedScript in $subSpec.OwnedHookScriptRelPaths) {
                        if ($relInside -ceq $ownedScript) {
                            $isOwnedScript = $true
                            break
                        }
                    }
                    $isOwnedAncestorDir = $false
                    foreach ($ownedDir in $subSpec.OwnedHookAncestorDirs) {
                        if ($relInside -ceq $ownedDir) {
                            $isOwnedAncestorDir = $true
                            break
                        }
                    }

                    if ($child.PSIsContainer) {
                        if ($isOwnedScript) {
                            $entryRelative = ($bundleRootRelative + '/' + $relInside).Replace('\', '/')
                            if ($reportedBundlePaths.Add($entryRelative)) {
                                $results.Add([pscustomobject]@{
                                    Target = $TargetName
                                    Kind = 'PluginBundle'
                                    Name = $bundleName
                                    RelativePath = $entryRelative
                                    State = 'Different'
                                })
                            }
                            $reportedHookDirPrefixes.Add($relInside + '/')
                        } elseif (-not $isOwnedAncestorDir) {
                            & $addExtraEntry $child
                            $reportedHookDirPrefixes.Add($relInside + '/')
                        }
                    } else {
                        if ($isOwnedAncestorDir) {
                            $entryRelative = ($bundleRootRelative + '/' + $relInside).Replace('\', '/')
                            if ($reportedBundlePaths.Add($entryRelative)) {
                                $results.Add([pscustomobject]@{
                                    Target = $TargetName
                                    Kind = 'PluginBundle'
                                    Name = $bundleName
                                    RelativePath = $entryRelative
                                    State = 'Different'
                                })
                            }
                        } elseif (-not $isOwnedScript) {
                            & $addExtraEntry $child
                        }
                    }
                }
            }
        }
    }

    if ($target.PSObject.Properties.Name -contains 'hooks') {
        $hooksPath = Join-Path $HomePath ([string]$target.hooks.destination)
        $hookFormat = Get-CustomizationHookHandlerFormat -Target $target
        $hookStateParams = @{
            HooksPath = $hooksPath
            HomePath = $HomePath
            Format = $hookFormat
        }
        if ($hasPluginBundle -and -not [string]::IsNullOrWhiteSpace($bundleRootRelative)) {
            $hookStateParams['BundleRootRelative'] = $bundleRootRelative
        }
        foreach ($entry in @($target.hooks.entries)) {
            $hookSource = Join-Path $repositoryRoot ([string]$entry.source)
            $hookTarget = Join-Path $HomePath ([string]$entry.script)
            # The registration (the JSON definition the agent fingerprints and
            # asks the user to trust) is tracked separately from the script it
            # runs, so a script-only update does not look like a definition change.
            $registrationState = Get-CustomizationHookState @hookStateParams -Entry $entry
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

    $skillsDestination = if ($null -ne $target.PSObject.Properties['skillsDestination'] -and
        -not [string]::IsNullOrWhiteSpace([string]$target.skillsDestination)) {
        ([string]$target.skillsDestination).TrimEnd('/', '\').Replace('\', '/')
    } else {
        'skills'
    }
    $bundleRootPrefixForRetired = if ($hasPluginBundle -and -not [string]::IsNullOrWhiteSpace($bundleRootRelative)) {
        $bundleRootRelative + '/'
    } else {
        $null
    }

    foreach ($retiredSkill in @(Get-CustomizationRetiredSkillNames -Target $target)) {
        $retiredSkillRel = ($skillsDestination + '/' + $retiredSkill).Replace('\', '/')
        if (-not [string]::IsNullOrWhiteSpace($bundleRootPrefixForRetired) -and
            $retiredSkillRel.StartsWith($bundleRootPrefixForRetired, [StringComparison]::OrdinalIgnoreCase)) {
            continue
        }
        $retiredSkillPath = Join-Path $HomePath $retiredSkillRel
        if (Test-Path -LiteralPath $retiredSkillPath) {
            $results.Add([pscustomobject]@{
                Target = $TargetName
                Kind = 'RetiredSkill'
                Name = $retiredSkill
                RelativePath = $retiredSkillRel
                State = 'Extra'
            })
        }
    }

    $retiredHooksSpec = Get-CustomizationRetiredHooksSpec -Target $target
    if ($null -ne $retiredHooksSpec) {
        $retiredDestNorm = $retiredHooksSpec.Destination.Replace('\', '/')
        $retiredInBundle = (-not [string]::IsNullOrWhiteSpace($bundleRootPrefixForRetired)) -and
            $retiredDestNorm.StartsWith($bundleRootPrefixForRetired, [StringComparison]::OrdinalIgnoreCase)
        if (-not $retiredInBundle) {
            $retiredHooksPath = Join-Path $HomePath $retiredHooksSpec.Destination
            foreach ($entry in @($retiredHooksSpec.Entries)) {
                $regPresent = Test-CustomizationRetiredHookPresent `
                    -HooksPath $retiredHooksPath `
                    -Entry $entry `
                    -HomePath $HomePath `
                    -Format $retiredHooksSpec.Format
                $scriptPresent = Test-Path -LiteralPath (Join-Path $HomePath ([string]$entry.script)) -PathType Leaf
                if ($regPresent -or $scriptPresent) {
                    $results.Add([pscustomobject]@{
                        Target = $TargetName
                        Kind = 'RetiredHook'
                        Name = [string]$entry.id
                        RelativePath = $retiredHooksSpec.Destination + '#' + ([string]$entry.id)
                        State = 'Extra'
                        RegistrationState = if ($regPresent) { 'Extra' } else { 'InSync' }
                    })
                }
            }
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
