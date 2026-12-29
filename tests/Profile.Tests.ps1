#Requires -Version 7.2
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Sandbox)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../scripts/AgentCustomization.Common.ps1')
$export = Join-Path $PSScriptRoot '../scripts/export-profile.ps1'
$area = Join-Path $Sandbox ('profile test ' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $area

function Assert-Profile($Condition, [string]$Message) {
    if (!$Condition) { throw $Message }
}

function Get-TestExport($Selection) {
    $out = Join-Path $area $Selection
    $receipt = & $export -Profile $Selection -OutputDirectory $out
    $report = Get-Content -LiteralPath $receipt -Raw | ConvertFrom-Json -AsHashtable
    Assert-Profile ($report.schema -eq 1 -and $report.profile -ceq $Selection) "Bad receipt for $Selection"
    Assert-Profile ($report.targets.Count -eq 4) "Target count for $Selection"
    foreach ($name in Get-CustomizationTargetNames) {
        $map = Get-RelativeFileMap (Join-Path $out $name)
        $expected = $report.targets[$name].files
        Assert-Profile ($map.Count -eq $expected.Count) "File count for $Selection/$name"
        foreach ($key in $map.Keys) {
            $hash = (Get-FileHash -LiteralPath $map[$key]).Hash.ToLowerInvariant()
            Assert-Profile ($hash -ceq $expected[$key]) "Hash mismatch for $Selection/$name/$key"
        }
    }
    $report.targets
}

Write-Host 'Profiles: compare each clean home to the current installer contract'
$compatibility = Get-TestExport Compatibility
$omitted = Get-TestExport WithoutClosing
$team = Get-TestExport Team
$empty = Get-TestExport ProjectOnly
foreach ($name in Get-CustomizationTargetNames) {
    $config = Get-CustomizationTarget $name
    $standard = Join-Path $area "Compatibility/$name"
    $reduced = Join-Path $area "WithoutClosing/$name"
    $instruction = $config.instructions.destination
    $drift = @(Get-CustomizationStatus -TargetName $name -HomePath $standard | Where-Object State -ne InSync)
    Assert-Profile (!$drift.Count) "Compatibility drift for $name at $($drift | Out-String)"
    $content = [IO.File]::ReadAllText((Join-Path $standard $instruction))
    Assert-Profile ($content -ceq (Get-CustomizationInstructionContent $config)) "Compiled instructions for $name"
    Assert-Profile ($content.Contains('End every user-facing final answer')) "Missing closing text for $name"

    $next = [IO.File]::ReadAllText((Join-Path $reduced $instruction))
    Assert-Profile ($next -cnotmatch 'unchanged footer|Report blocked work below|Keep blocked cleanup|[*][*]Done:') "Closing leak for $name"
    Assert-Profile ($next.Contains('Never ask whether to continue')) "Missing next paragraph for $name"
    $diff = @(Get-CustomizationStatus -TargetName $name -HomePath $reduced | Where-Object State -ne InSync)
    $binding = $name -in 'codex','claude'
    Assert-Profile ($diff.Count -eq 2 + [int]$binding) "Unexpected impact for $name at $($diff | Out-String)"
    $closeout = @($omitted[$name].files.Keys | Where-Object { $_ -like '*/closeout-merged-pr/SKILL.md' })
    Assert-Profile ($closeout.Count -eq 1) "Missing closeout skill for $name"
    $cleanup = [IO.File]::ReadAllText((Join-Path $reduced $closeout[0]))
    Assert-Profile ($cleanup.Contains('report the blocked item as unfinished')) "Lost cleanup behavior for $name"
    foreach ($path in $omitted[$name].files.Keys | Where-Object { $_ -like '*.md' }) {
        $body = [IO.File]::ReadAllText((Join-Path $reduced $path))
        Assert-Profile ($body -notmatch '`Not done`|unchanged footer|closing-phrase-stop|\*\*(Done|Not done):') "Closing leak in $name/$path"
    }
    Assert-Profile (@($diff | Where-Object Kind -eq Instructions).Count -eq 1) "Unexpected instruction delta for $name"
    if ($binding) {
        $script = 'hooks/closing-phrase/ClosingPhrase.StopHook.ps1'
        Assert-Profile ((Test-Path -LiteralPath (Join-Path $standard $script)) -and
            !(Test-Path -LiteralPath (Join-Path $reduced $script))) "Script selection for $name"
        $settings = [IO.File]::ReadAllText((Join-Path $reduced $config.hooks.destination))
        Assert-Profile ($settings -notmatch 'closing-phrase') "Registration left in $name"
        Assert-Profile ($omitted[$name].hooks.Count -eq $compatibility[$name].hooks.Count - 1) "Unexpected hooks for $name"
    }
    $shared = [IO.File]::ReadAllText((Join-Path $area "Team/$name/$instruction"))
    Assert-Profile ($shared.Contains('steers work in progress') -and $shared.Contains('Scale validation')) "Missing core for $name"
    Assert-Profile ($shared -notmatch 'English|footer|kamkie|\bReady\b|Jira|GitLab|start delivery|managed-jobs|[*][*]Done:') "Personal defaults in team $name"
    Assert-Profile ($team[$name].files.Count -eq 1 + [int]($name -eq 'antigravity')) "Unexpected team file for $name"
    Assert-Profile (!$team[$name].skills.Count -and !$team[$name].hooks.Count -and !$team[$name].plugins.Count) "Team integrations for $name"
    Assert-Profile (!$empty[$name].files.Count) "Project-only files for $name"
}

Write-Host 'Profiles: a selected target in a fresh directory, preserving old and unrelated files'
$one = Join-Path $area 'one'
$receipt = & $export -Profile Team -Target Claude -OutputDirectory $one
$targets = (Get-Content -Raw -LiteralPath $receipt | ConvertFrom-Json -AsHashtable).targets
Assert-Profile ($targets.Count -eq 1 -and $targets.Contains('claude')) 'Selected target'
$before = (Get-FileHash -LiteralPath $receipt).Hash
$marker = Join-Path $one 'personal.txt'
[IO.File]::WriteAllText($marker, 'mine')
try {
    & $export -Profile Compatibility -OutputDirectory $one
    throw 'Existing selection overwritten'
} catch {
    if ($_.Exception.Message -notlike 'Destination already exists:*') { throw }
}
Assert-Profile ((Get-FileHash -LiteralPath $receipt).Hash -eq $before) 'Receipt changed'
Assert-Profile ([IO.File]::ReadAllText($marker) -ceq 'mine') 'Unrelated file changed'
'All profile exports passed.'
