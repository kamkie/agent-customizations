[CmdletBinding()]
param([Parameter(Mandatory)][string]$Sandbox)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../scripts/AgentCustomization.Common.ps1')

# The caller owns the disposable parent and its cleanup.
$root = Join-Path $Sandbox ('hook transition ' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $root
$preview = Join-Path $PSScriptRoot '../scripts/preview-hook-transition.ps1'
$file = Join-Path $root 'candidate.json'
$homes = @{ CodexHome = Join-Path $root 'codex'; ClaudeHome = Join-Path $root 'claude' }
$id = 'closing-phrase-stop'
$scriptPath = 'hooks/closing-phrase/ClosingPhrase.StopHook.ps1'
$baseline = Get-CustomizationManifest

function Assert-True($Condition, $Message) {
    if (-not $Condition) { throw $Message }
}

function Get-Snapshot {
    foreach ($item in Get-ChildItem -LiteralPath $root -Force -Recurse) {
        if ($item.PSIsContainer) { $item.FullName }
        else { $item.FullName + ' ' + (Get-FileHash -LiteralPath $item.FullName).Hash }
    }
}

function Get-Preview($Candidate, [hashtable]$Options = @{}) {
    $Candidate | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $file
    $before = @(Get-Snapshot)
    $result = & $preview -CandidateManifest $file @Options
    Assert-True ($result -notmatch 'local-only|my-secret') 'Local settings leaked into preview.'
    Assert-True (-not (Compare-Object $before @(Get-Snapshot))) 'Preview changed local files.'
    ($result | ConvertFrom-Json).changes
}

Assert-True (@(Get-Preview $baseline).Count -eq 0) 'Unchanged selection reported changes.'
$omitted = Get-CustomizationManifest
foreach ($name in 'codex', 'claude') {
    $hooks = $omitted.targets.$name.hooks
    $hooks.entries = @($hooks.entries | Where-Object id -ne $id)
}
$rows = @(Get-Preview $omitted)
Assert-True ($rows.Count -eq 2) 'Expected both closing bindings only.'
foreach ($row in $rows) {
    Assert-True ($row.id -ceq $id -and $row.change -eq 'Omitted' -and $null -eq $row.after) 'Wrong omission.'
    Assert-True ($null -eq $row.previousHomeState) 'Implicit home lookup.'
    Assert-True ($row.before.entry.event -eq 'Stop' -and $row.before.entry.script -eq $scriptPath) 'Missing old binding.'
    Assert-True ($row.instructionSources -join ',' -eq "global/shared.md,global/agents/$($row.target).md") 'Missing sources.'
}

$rows = @(Get-Preview $omitted $homes)
Assert-True ($rows.Count -eq 2) 'Omission disappeared for empty homes.'
foreach ($row in $rows) {
    Assert-True ($row.previousHomeState.registration -eq 'Missing' -and $row.previousHomeState.script -eq 'Missing') 'Empty home.'
}
$other = Join-Path $root 'unowned'
$null = New-Item -ItemType Directory -Path (Join-Path $other 'settings.json'), (Join-Path $other 'hooks/closing-phrase')
Set-Content -LiteralPath (Join-Path $other $scriptPath) -Value '# local-only'
Set-Content -LiteralPath (Join-Path $other 'hooks.json') -Value '{"hooks":{"Stop":[{"hooks":[{"command":"local-only"}]}]}}'
$rows = @(Get-Preview $omitted @{ CodexHome = $other; ClaudeHome = $other })
Assert-True ($rows[0].previousHomeState.registration -eq 'Missing' -and $rows[0].previousHomeState.script -eq 'Different') 'Local hook mistaken for the managed binding.'
Assert-True ($rows[1].previousHomeState.registration -eq 'Unknown') 'Non-file settings reported as absent.'

foreach ($name in 'codex', 'claude') {
    $target = $baseline.targets.$name
    $dir = $homes[$name + 'Home']
    $settings = Join-Path $dir $target.hooks.destination
    $installed = Join-Path $dir $scriptPath
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $installed)
    Copy-Item -LiteralPath (Join-Path (Get-CustomizationRepositoryRoot) 'hooks/shared/closing-phrase/ClosingPhrase.StopHook.ps1') -Destination $installed
    $local = @{ type = 'command'; command = 'local-only'; timeout = 8 }
    @{ hooks = @{ Stop = @(@{ hooks = @($local) }) }; env = @{ TOKEN = 'my-secret' } } |
        ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $settings
    Update-CustomizationHookFile -HooksPath $settings -Entries $target.hooks.entries -HomePath $dir -Format (Get-CustomizationHookHandlerFormat $target)
}
$rows = @(Get-Preview $omitted $homes)
Assert-True ($rows[0].before.destination -eq 'hooks.json' -and $rows[1].before.destination -eq 'settings.json') 'Wrong homes.'
foreach ($row in $rows) {
    Assert-True ($row.previousHomeState.registration -eq 'InSync' -and $row.previousHomeState.script -eq 'InSync') 'Missed surviving hook.'
}
foreach ($name in 'codex', 'claude') {
    $dir = $homes[$name + 'Home']
    $settings = Join-Path $dir $baseline.targets.$name.hooks.destination
    $data = Get-Content -LiteralPath $settings -Raw | ConvertFrom-Json
    $handler = $data.hooks.Stop.hooks | Where-Object { $_.command.Contains($id) }
    $handler.timeout = 9
    $data | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $settings
    Add-Content -LiteralPath (Join-Path $dir $scriptPath) -Value '# local-only'
}
$rows = @(Get-Preview $omitted $homes)
Assert-True ($rows.Count -eq 2) 'Omission disappeared for edited homes.'
foreach ($row in $rows) {
    Assert-True ($row.previousHomeState.registration -eq 'Different' -and $row.previousHomeState.script -eq 'Different') 'Local edits overlooked.'
}

$changed = Get-CustomizationManifest
($changed.targets.claude.hooks.entries | Where-Object id -eq $id).timeout = 11
$rows = @(Get-Preview $changed @{ CodexHome = $homes.CodexHome })
Assert-True ($rows.Count -eq 1 -and $rows[0].change -eq 'Changed' -and $rows[0].after.entry.timeout -eq 11) 'Changed timeout missed.'
Assert-True ($null -eq $rows[0].previousHomeState) 'Unselected Claude home inspected.'
$retirement = [pscustomobject]@{ id = $id; script = $scriptPath }
$omitted.targets.codex.retiredHooks.entries += $retirement
$omitted.targets.claude.retiredHooks.entries += $retirement
$rows = @(Get-Preview $omitted $homes)
Assert-True ($rows.Count -eq 2) 'Retirements disappeared.'
foreach ($row in $rows) {
    Assert-True ($row.change -eq 'Retired' -and $row.previousHomeState.script -eq 'Different') 'Retirement hid an edit.'
}
$omitted.targets.codex.retiredHooks.destination = 'another.json'
$omitted.targets.claude.hooks.entries = $baseline.targets.claude.hooks.entries
$rows = @(Get-Preview $omitted)
Assert-True ($rows.Count -eq 2) 'Retirement conflicts disappeared.'
foreach ($row in $rows) {
    Assert-True ($row.change -eq 'Conflict') 'Mismatched or still active retirement.'
}
$shared = Get-CustomizationManifest
$claude = $shared.targets.claude
$claude.hooks.entries = @($claude.hooks.entries | Where-Object id -ne 'managed-jobs-stop-failure')
$claude.retiredHooks.entries += @{ id = 'managed-jobs-stop-failure'; script = 'hooks/managed-jobs/ManagedJob.StopHook.ps1' }
$rows = @(Get-Preview $shared)
Assert-True ($rows.Count -eq 2 -and @($rows | Where-Object change -ne 'Conflict').Count -eq 0) 'Shared Stop script retirement went unnoticed.'
$skill = Get-CustomizationManifest
$codex = $skill.targets.codex
$start = $codex.hooks.entries | Where-Object event -eq 'SessionStart'
$codex.hooks.entries = @($codex.hooks.entries | Where-Object id -ne $start.id)
$codex.retiredHooks.entries += @{ id = $start.id; script = $start.script }
$rows = @(Get-Preview $skill)
Assert-True ($rows.Count -eq 1 -and $rows[0].change -eq 'Conflict') 'Retirement would remove an installed skill script.'

foreach ($name in 'codex', 'claude') {
    $move = Get-CustomizationManifest
    $target = $move.targets.$name
    $entry = $target.hooks.entries | Where-Object id -eq $id
    $entry.script = $target.retiredHooks.entries[0].script.Replace('/', '\')
    $rows = @(Get-Preview $move)
    Assert-True ($rows.Count -eq 1 -and $rows[0].change -eq 'Conflict') "$name moved onto a retired script."

    $entry.script = 'hooks/new/Stop.ps1'
    $target.retiredHooks.entries += @{ id = 'closing-phrase-old-path'; script = $scriptPath }
    $rows = @(Get-Preview $move)
    Assert-True ($rows.Count -eq 1 -and $rows[0].change -eq 'Changed') "$name released the old path."
    $previousSettings = $target.hooks.destination
    $target.hooks.destination = 'another.json'
    $rows = @(Get-Preview $move | Where-Object change -eq 'Conflict')
    Assert-True ($rows.Count -eq 1 -and $rows[0].id -eq $id) "$name removed a script still registered in the old settings."
    $target.hooks.destination = $previousSettings
    $target.hooks.entries = @($target.hooks.entries | Where-Object id -ne $id)
    $rows = @(Get-Preview $move)
    Assert-True ($rows.Count -eq 1 -and $rows[0].change -eq 'Conflict') "$name omitted the binding while dropping its script."

    $removed = Get-CustomizationManifest
    $target = $removed.targets.$name
    $target.skills = @($target.skills | Where-Object { $_ -ne 'managed-jobs' })
    $target.retiredSkills += 'managed-jobs'
    $rows = @(Get-Preview $removed)
    $ids = @($rows | Where-Object change -eq 'Conflict' | ForEach-Object { $_.before.entry.event } | Sort-Object)
    Assert-True ($rows.Count -eq 2 -and $ids -join ',' -eq 'PreToolUse,SessionStart') "$name kept scripts in a retired skill."
    ($target.hooks.entries | Where-Object id -eq $id).script = 'skills/managed-jobs/another.ps1'
    $rows = @(Get-Preview $removed)
    Assert-True ($rows.Count -eq 3 -and @($rows | Where-Object change -ne 'Conflict').Count -eq 0) "$name moved into a retired skill."
    ($target.hooks.entries | Where-Object event -eq 'SessionStart').script = 'hooks/new/start.ps1'
    $rows = @(Get-Preview $removed | Where-Object { $_.before.entry.event -eq 'SessionStart' })
    Assert-True ($rows.Count -eq 1 -and $rows[0].change -eq 'Changed') "$name released a script in a retired skill."
    $target.hooks.destination = 'another.json'
    $rows = @(Get-Preview $removed | Where-Object { $_.before.entry.event -eq 'SessionStart' })
    Assert-True ($rows.Count -eq 1 -and $rows[0].change -eq 'Conflict') "$name still needs the old skill in the previous settings."
}

Write-Host 'Hook transition preview: OK'
