#Requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Compatibility', 'WithoutClosing', 'Team', 'ProjectOnly', 'Contextual')][string]$Profile,
    [ValidateSet('source', 'campaign', 'planning', 'review', 'interface', 'all')][string]$Context = 'source',
    [string[]]$IncludeSkill = @(),
    [ValidateSet('All', 'Codex', 'Claude', 'Copilot', 'Antigravity')][string]$Target = 'All',
    [switch]$NativeLayout,
    [Parameter(Mandatory)][string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'AgentCustomization.Common.ps1')
if ($Profile -eq 'Contextual') {
    . (Join-Path $PSScriptRoot 'ProfileContext.ps1')
} elseif ($IncludeSkill.Count -or $PSBoundParameters.ContainsKey('Context')) {
    throw 'Select the Contextual profile to configure a context.'
}

# Cut the coupled group out of the original text at build time. Changes to
# its boundaries need a fresh comparison with the installed behavior.
function Remove-ProfileSpan([string]$Text, [string]$Pattern) {
    $span = [regex]::Matches($Text, $Pattern)
    if ($span.Count -ne 1) { throw "Expected one profile span matching $Pattern" }
    $Text.Remove($span[0].Index, $span[0].Length)
}

function Get-ProfileInstructions($Config, $Name, $Selection) {
    if ($Profile -eq 'Team') {
        $shared = [IO.File]::ReadAllLines((Join-Path $root 'global/shared.md'))
        $prefixes = @(
            '## Authority', '', '- Use decisions already made.', '- When the user steers work',
            '', '## Execution', '', '- At each milestone', '- Check mechanisms,', '- Scale validation',
            '', '## Cleanup', '', 'Preserve dirty, divergent,'
        )
        $lines = foreach ($prefix in $prefixes) {
            if (!$prefix) { ''; continue }
            $match = @($shared | Where-Object { $_.StartsWith($prefix, [StringComparison]::Ordinal) })
            if ($match.Count -ne 1) { throw "Expected one shared line for $prefix" }
            $match[0]
        }
        return ($lines -join "`n") + "`n"
    }
    $content = Get-CustomizationInstructionContent -Target $Config
    if ($Profile -eq 'Compatibility') { return $content }
    if ($Profile -eq 'Contextual') { return Get-ContextInstructions $content $Selection }

    $content = Remove-ProfileSpan $content ' Keep blocked cleanup in [^\n]+? and finish independent steps\.'
    $content = Remove-ProfileSpan $content '(?<=Report blocked work) below(?=\.)'
    $content = Remove-ProfileSpan $content 'End every user-facing final answer,[\s\S]*?(?=Never ask whether to continue)'
    if ($Name -eq 'claude') {
        $content = Remove-ProfileSpan $content 'After a Stop reprompt [^\n]*?unchanged footer\. '
    }
    return $content
}

function Write-ProfileFile($Folder, [string]$Relative, [string]$Text, [string]$Source) {
    $path = Join-Path $Folder $Relative
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
    if ($Source) {
        [IO.File]::Copy($Source, $path)
    } else {
        [IO.File]::WriteAllText($path, $Text)
    }
}

function Copy-ProfileItem($Folder, $Item, $Name, [string]$Adapter) {
    if ($Item.Kind -eq 'Skill') {
        $map = Get-CustomizationSkillContentMap -SkillRoot $Item.Source -TargetName $Name
        if (!$map.ContainsKey('SKILL.md')) { throw "Missing skill $($Item.Name)" }
        if ($Adapter -and !$map.ContainsKey($Adapter)) { throw "Missing adapter $($Item.Name)/$Adapter" }
        foreach ($pair in $map.GetEnumerator()) {
            if ($Adapter -and $pair.Key -notlike 'scripts/*') { continue }
            $relative = Join-Path $Item.Destination $pair.Key
            if ($Profile -eq 'Contextual' -and $pair.Key -eq 'SKILL.md') {
                $text = if ($pair.Value.Kind -eq 'File') {
                    [IO.File]::ReadAllText($pair.Value.SourcePath)
                } else { $pair.Value.Content }
                Write-ProfileFile $folder $relative -Text (Get-ContextSkillText $text)
            } elseif ($Profile -eq 'WithoutClosing' -and $Item.Name -eq 'closeout-merged-pr' -and $pair.Key -eq 'SKILL.md') {
                $text = if ($pair.Value.Kind -eq 'File') {
                    [IO.File]::ReadAllText($pair.Value.SourcePath)
                } else { $pair.Value.Content }
                $span = 'keep only the blocked item in `Not done`'
                if ([regex]::Matches($text, [regex]::Escape($span)).Count -ne 1) {
                    throw 'Review the closeout workflow closing reference.'
                }
                Write-ProfileFile $folder $relative -Text $text.Replace($span, 'report the blocked item as unfinished')
            } elseif ($pair.Value.Kind -eq 'File') {
                Write-ProfileFile $Folder $relative -Source $pair.Value.SourcePath
            } else {
                Write-ProfileFile $Folder $relative -Text $pair.Value.Content
            }
        }
    } else {
        $map = Get-RelativeFileMap -Root $Item.Source -ExcludePrefix $Item.ExcludePrefix
        if (!$map.Count) { throw "Missing plugin $($Item.Name)" }
        foreach ($pair in $map.GetEnumerator()) {
            Write-ProfileFile $Folder (Join-Path $Item.Destination $pair.Key) -Source $pair.Value
        }
    }
}

function Export-ProfileTarget([string]$Name) {
    $config = Get-CustomizationTarget -Name $Name
    $directory = if ($NativeLayout -and $Name -eq 'antigravity') { "$Name/.gemini/config" } else { $Name }
    $folder = Join-Path $stage $directory
    $null = [IO.Directory]::CreateDirectory($folder)
    $info = [ordered]@{
        directory = $directory
        mapping = $config
        instructions = $null
        skills = @()
        plugins = @()
        hooks = @()
        files = [ordered]@{}
    }
    if ($Profile -eq 'ProjectOnly') { return $info }
    $selection = $null
    if ($Profile -eq 'Contextual') {
        $selection = Get-ProfileContext $config $contextSpec
        $info.context = $Context
        $info.adapters = $selection.Helpers
        $info.unavailable = $selection.Unavailable
        $info.campaign = $selection.Campaign
        $info.includeSkill = @($IncludeSkill)
        $info.summaryBytes = $selection.SummaryBytes
    }
    $info.instructions = $config.instructions.destination
    Write-ProfileFile $folder $info.instructions -Text (Get-ProfileInstructions $config $Name $selection)
    if ($config.PSObject.Properties['pluginBundle']) {
        $manifest = Join-Path $config.pluginBundle.root 'plugin.json'
        Write-ProfileFile $folder $manifest -Text (Get-CustomizationPluginBundleContent -Target $config)
    }

    if ($Profile -ne 'Team') {
        foreach ($item in Get-CustomizationDirectoryItems -TargetName $Name) {
            if ($selection -and $item.Kind -eq 'Skill' -and $item.Name -cnotin $selection.Visible) {
                if ($selection.Helpers.Contains($item.Name)) {
                    Copy-ProfileItem $folder $item $Name -Adapter $selection.Helpers[$item.Name]
                }
                continue
            }
            Copy-ProfileItem $folder $item $Name
            if ($item.Kind -eq 'Skill') { $info.skills += $item.Name }
            else { $info.plugins += $item.Name }
        }
        if ($config.PSObject.Properties['hooks']) {
            $entries = @($config.hooks.entries)
            if ($Profile -eq 'WithoutClosing') {
                $closing = @($entries | Where-Object id -CEQ 'closing-phrase-stop')
                if ($closing.Count -ne 1 -or $closing[0].event -cne 'Stop' -or
                    $closing[0].source -cne 'hooks/shared/closing-phrase/ClosingPhrase.StopHook.ps1' -or
                    $closing[0].script -cne 'hooks/closing-phrase/ClosingPhrase.StopHook.ps1') {
                    throw "Review the closing binding for $Name"
                }
                $entries = @($entries | Where-Object id -CNE $closing[0].id)
            }
            foreach ($entry in $entries) {
                $source = Join-Path $root $entry.source
                $path = Join-Path $folder $entry.script
                # A skill may already have supplied the same script.
                if ([IO.File]::Exists($path)) {
                    if (!(Test-FilesEqual -Source $source -Target $path)) { throw "Conflicting script $path" }
                } else {
                    Write-ProfileFile $folder $entry.script -Source $source
                }
                $info.hooks += $entry.id
            }
            # Hook commands must refer to the final home, even during staging.
            Update-CustomizationHookFile -HooksPath (Join-Path $folder $config.hooks.destination) `
                -HomePath (Join-Path $outputPath $directory) -Entries $entries `
                -Format (Get-CustomizationHookHandlerFormat -Target $config)
            $generated = Get-Content -LiteralPath (Join-Path $folder $config.hooks.destination) -Raw | ConvertFrom-Json
            $info.bindings = $generated.hooks
            $info.settings = [ordered]@{}
            foreach ($field in $generated.PSObject.Properties) {
                if ($field.Name -cne 'hooks') { $info.settings[$field.Name] = $field.Value }
            }
        }
    }

    $files = Get-RelativeFileMap -Root $folder
    foreach ($key in $files.Keys | Sort-Object) {
        $info.files[$key] = (Get-FileHash -LiteralPath $files[$key]).Hash.ToLowerInvariant()
    }
    return $info
}

# An archive or a modified working copy still has exact output fingerprints.
function Get-ProfileSourceCommit {
    if (!(Test-Path -LiteralPath (Join-Path $root '.git')) -or !(Get-Command git -ErrorAction SilentlyContinue)) { return }
    $commit = git -C $root rev-parse --verify HEAD
    if ($LASTEXITCODE) { return }
    $changes = git -C $root status --porcelain --untracked-files=all --ignored -- config global hooks plugins skills scripts
    if (!$LASTEXITCODE -and !$changes) { return $commit }
}

$root = Get-CustomizationRepositoryRoot
$outputPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
if (Test-Path -LiteralPath $outputPath) { throw "Destination already exists: $outputPath" }
$parent = [IO.Path]::GetDirectoryName([IO.Path]::TrimEndingDirectorySeparator($outputPath))
if (![IO.Directory]::Exists($parent)) { throw "Missing parent directory: $parent" }
$stage = Join-Path $parent ('.profile-' + [guid]::NewGuid().ToString('N'))
$receipt = [ordered]@{
    schema = 1
    profile = $Profile
    sourceCommit = Get-ProfileSourceCommit
    manifestHash = (Get-FileHash -LiteralPath (Join-Path $root 'config/manifest.json')).Hash.ToLowerInvariant()
    targets = [ordered]@{}
}
if ($Profile -eq 'Contextual') {
    $bytes = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot 'profile-catalog.json'))
    $contextSpec = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
    $receipt.contextHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
    $receipt.contextAdapters = $contextSpec.adapters
}
try {
    $null = New-Item -ItemType Directory -Path $stage
    foreach ($name in Get-CustomizationTargetNames -Target $Target) {
        $receipt.targets[$name] = Export-ProfileTarget $name
    }
    $json = ($receipt | ConvertTo-Json -Depth 24).Replace("`r`n", "`n") + "`n"
    Write-ProfileFile $stage 'profile.json' -Text $json
    [IO.Directory]::Move($stage, $outputPath)
} catch {
    throw "Profile export failed during staging at $stage. $($_.Exception.Message)"
}
Join-Path $outputPath 'profile.json'
