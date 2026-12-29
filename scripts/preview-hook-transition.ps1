[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$CandidateManifest,
    [string]$CodexHome,
    [string]$ClaudeHome
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'AgentCustomization.Common.ps1')

$current = Get-CustomizationManifest
$candidate = Get-Content -LiteralPath $CandidateManifest -Raw | ConvertFrom-Json
if ($candidate.schemaVersion -ne $current.schemaVersion -or $candidate.targets -isnot [pscustomobject]) {
    throw 'Expected a candidate manifest with the current schema and targets.'
}

function Get-HookBinding($Target, $Entry) {
    # Flat entry fields have no meaningful JSON property order.
    $fields = [ordered]@{}
    foreach ($field in ($Entry.PSObject.Properties | Sort-Object Name)) {
        $fields[$field.Name] = $field.Value
    }
    [ordered]@{
        destination = $Target.hooks.destination
        format = Get-CustomizationHookHandlerFormat -Target $Target
        entry = $fields
    }
}

# Only inspect the reviewed paths in explicitly named homes. The candidate is data.
function Get-PreviousHookState($HomePath, $Binding, $Entry) {
    if ([string]::IsNullOrWhiteSpace($HomePath)) { return $null }
    $root = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($HomePath)
    $settings = Join-Path $root $Binding.destination
    $scriptPath = Join-Path $root $Entry.script
    $source = Join-Path (Get-CustomizationRepositoryRoot) $Entry.source
    $registration = try {
        if (Test-Path -LiteralPath $settings -PathType Container) { 'Unknown' }
        else { Get-CustomizationHookState -HooksPath $settings -Entry $Entry -HomePath $root -Format $Binding.format }
    } catch { 'Unknown' }
    $scriptState = try {
        if (-not (Test-Path -LiteralPath $scriptPath)) { 'Missing' }
        elseif (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) { 'Unknown' }
        elseif (Test-FilesEqual -Source $source -Target $scriptPath) { 'InSync' }
        else { 'Different' }
    } catch { 'Unknown' }
    [ordered]@{ registration = $registration; script = $scriptState }
}

$homes = [ordered]@{ codex = $CodexHome; claude = $ClaudeHome }
$changes = foreach ($name in $homes.Keys) {
    $old = $current.targets.$name
    $property = $candidate.targets.PSObject.Properties[$name]
    $next = if ($property) { $property.Value }
    $active = @()
    $retired = $null
    if ($next) {
        if ($next.PSObject.Properties['hooks']) { $active = @($next.hooks.entries) }
        $retired = Get-CustomizationRetiredHooksSpec -Target $next
    }
    foreach ($entry in $old.hooks.entries) {
        $before = Get-HookBinding $old $entry
        $matchesById = @($active | Where-Object id -eq $entry.id)
        $after = if ($matchesById.Count -eq 1) { Get-HookBinding $next $matchesById[0] }
        $script = $entry.script.Replace('\', '/')
        $retirements = @()
        $scriptRetired = $false
        if ($retired) {
            $retirements = @($retired.Entries | Where-Object id -eq $entry.id)
            $scriptRetired = @($retired.Entries | Where-Object { $_.script.Replace('\', '/') -eq $script }).Count -gt 0
        }
        $change = if ($matchesById.Count -gt 1 -or $retirements.Count -gt 1) {
            'Conflict'
        } elseif ($scriptRetired -and -not $retirements.Count) {
            # A different retired ID would still remove the script at this path.
            'Conflict'
        } elseif ($retirements.Count) {
            $stillUsed = @($active | Where-Object { $_.script.Replace('\', '/') -eq $script })
            $skillRoot = if ($next.PSObject.Properties['skillsDestination']) {
                $next.skillsDestination.Replace('\', '/').TrimEnd('/')
            } else { 'skills' }
            $inSkill = $script -match ('^' + [regex]::Escape($skillRoot) + '/([^/]+)/') -and $Matches[1] -in $next.skills
            if ($after -or $stillUsed.Count -or $inSkill -or $retirements[0].script.Replace('\', '/') -ne $script -or
                $retired.Destination.Replace('\', '/') -ne $before.destination.Replace('\', '/') -or
                $retired.Format -ne $before.format) { 'Conflict' }
            else { 'Retired' }
        } elseif (-not $after) {
            'Omitted'
        } elseif (($before | ConvertTo-Json -Compress) -cne ($after | ConvertTo-Json -Compress)) {
            'Changed'
        } else {
            continue
        }
        [ordered]@{
            target = $name
            id = $entry.id
            change = $change
            before = $before
            after = $after
            instructionSources = $old.instructions.sources
            previousHomeState = Get-PreviousHookState $homes[$name] $before $entry
        }
    }
}

[ordered]@{ changes = @($changes) } | ConvertTo-Json -Depth 10
