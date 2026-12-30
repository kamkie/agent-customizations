[CmdletBinding()]
param()

# Contract test for the calls agents make most often: a bounded wait that
# expires, a stop on a job that already ended, a collection listing, and the
# active-record scan that start runs while it holds the launch lock. Fixture
# records stand in for jobs, so only one short real job is launched.

$ErrorActionPreference = 'Stop'
$scriptsRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
$controller = Join-Path $scriptsRoot 'Invoke-ManagedJob.ps1'
. (Join-Path $scriptsRoot 'ManagedJob.Common.ps1')
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('managed-jobs-contract-' + [guid]::NewGuid().ToString('N'))
$stateRoot = Join-Path $testRoot 'state'
$assertionCount = 0
$startedId = $null

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "Assertion failed: $Message" }
    $script:assertionCount++
}

$delegate = Join-Path $scriptsRoot 'Start-AgentJob.ps1'
$request = @{ Name='demo'; Model='opus'; WorkingDirectory=$scriptsRoot; PromptFile=$PSCommandPath
    OutputFile=(Join-Path $testRoot 'fresh reply.md'); Lifetime='Session'; Plan=$true }
$author = & $delegate @request -Role ClaudeAuthor -Entrypoint sztafeta -Resume previous
Assert-True ($author.Arguments -contains 'acceptEdits' -and $author.Arguments -contains 'previous' -and
    $author.Arguments -contains 'sztafeta' -and $author.Arguments -contains $request.OutputFile) 'Author handoff'
Assert-True ($author.Arguments -notcontains '-AllowedTools') 'Author inherited panel tool defaults'
$custom = & $delegate @request -Role ClaudeAuthor -AllowedTools 'Bash(git diff *)','Bash(npm test)'
Assert-True ($custom.Arguments -contains 'Bash(git diff *),Bash(npm test)') 'Author lost explicit tools'
$request.Lifetime = 'Persistent'
$request.Model = 'claude-opus-5-6'
$member = & $delegate @request -Role ClaudePanel
Assert-True ($member.Arguments -contains '-ExactModel' -and $member.Arguments -contains 'dontAsk' -and
    $member.Arguments -contains 'Read,Glob,Grep' -and $member.Lifetime -eq 'Persistent') 'Claude panel'
$request.Model = 'example-codex'
$member = & $delegate @request -Role CodexPanel -Resume thread
Assert-True ($member.Arguments -contains '--configured-sandbox' -and $member.Arguments -contains 'thread' -and
    $member.Arguments -contains '--prompt-file' -and $member.Arguments -contains $PSCommandPath) 'Codex panel'

function New-FixtureRecord {
    param([string]$Id, [string]$Name, [string]$Status, [int]$AgeMinutes, [string]$Fingerprint = ('c' * 64))
    # A running fixture names this test process as its host, so reconciliation
    # keeps it active. Nothing in this test may stop a running fixture. Ended
    # fixtures name a process id that cannot exist.
    $active = $Status -in @('starting', 'running')
    $created = [datetime]::UtcNow.AddMinutes(-$AgeMinutes)
    $hostPid = switch ($Status) { 'starting' { $null } 'running' { $PID } default { 2147483647 } }
    $hostStarted = switch ($Status) {
        'starting' { $null }
        'running' { (Get-Process -Id $PID).StartTime.ToUniversalTime().ToString('o') }
        default { $created.AddSeconds(1).ToString('o') }
    }
    $record = [ordered]@{
        schemaVersion = 3; id = $Id; name = $Name; kind = 'test'; status = $Status
        lifetime = 'persistent'; ownerAgent = $null; ownerSessionId = $null; visible = $false; keepTerminalOpen = $false
        processContainment = 'windows-job-object-kill-on-close'; createdAtUtc = $created.ToString('o')
        startedAtUtc = $(if ($Status -eq 'starting') { $null } else { $created.AddSeconds(1).ToString('o') })
        finishedAtUtc = $(if ($active) { $null } else { $created.AddSeconds(2).ToString('o') })
        hostPid = $hostPid; hostStartedAtUtc = $hostStarted
        executable = 'fixture'; argumentCount = 0; environmentNames = @(); invocationFingerprint = $Fingerprint
        workingDirectory = $testRoot; logPath = (Join-Path $stateRoot "logs\$Id.log")
        exitCode = $(if ($active) { $null } else { 0 }); error = $null
    }
    Write-ManagedJob -Path (Get-ManagedJobFile -Id $Id) -Job $record
}

function Invoke-ControllerProcess {
    # A separate process shows the exit code a caller outside PowerShell sees.
    param([Parameter(Mandatory)][string[]]$Arguments)
    $output = (& $pwsh -NoProfile -ExecutionPolicy Bypass -File $controller @Arguments -StateRoot $stateRoot 2>&1 | Out-String)
    return [pscustomobject]@{ exitCode = $LASTEXITCODE; output = $output }
}

function Get-RecordKey {
    param([string]$Id)
    $file = [IO.FileInfo]::new((Get-ManagedJobFile -Id $Id))
    return '{0}|{1}|{2}' -f $file.Name, $file.LastWriteTimeUtc.Ticks, $file.Length
}

try {
    $pwsh = (Get-Command pwsh -ErrorAction Stop).Source
    Set-ManagedJobStateRoot -Path $stateRoot
    $cachePath = Join-Path (Get-ManagedJobRoot) '.terminal-records.cache'

    $completedId = '20000101-000000-contract-completed-000001'
    $failedId = '20000101-000000-contract-failed-000001'
    $stoppedId = '20000101-000000-contract-stopped-000001'
    $orphanedId = '20000101-000000-contract-orphaned-000001'
    $runningId = '20000101-000000-contract-running-000001'
    $terminalIds = @($completedId, $failedId, $stoppedId, $orphanedId)
    New-FixtureRecord -Id $completedId -Name 'contract build' -Status completed -AgeMinutes 50
    New-FixtureRecord -Id $failedId -Name 'contract build' -Status failed -AgeMinutes 40
    New-FixtureRecord -Id $stoppedId -Name 'contract server' -Status stopped -AgeMinutes 30
    New-FixtureRecord -Id $orphanedId -Name 'contract watcher' -Status orphaned -AgeMinutes 20
    New-FixtureRecord -Id $runningId -Name 'contract server' -Status running -AgeMinutes 10
    $damagedPath = Join-Path $stateRoot 'jobs\20000101-000000-contract-damaged-000001.json'
    Set-Content -LiteralPath $damagedPath -Value '{' -Encoding utf8

    # The scan returns only active records and remembers terminal ones, so the
    # next scan can skip them without opening their files.
    $scan = @(Get-ManagedJobActiveRecords)
    Assert-True ($scan.Count -eq 1 -and $scan[0].id -eq $runningId) `
        'The active scan should return only the record that is starting or running.'
    Assert-True (-not (Test-Path -LiteralPath $cachePath)) `
        'A scan that was not asked to update the cache must not write it.'
    $scan = @(Get-ManagedJobActiveRecords -UpdateCache)
    $expectedKeys = @($terminalIds | ForEach-Object { Get-RecordKey -Id $_ } | Sort-Object)
    $cachedKeys = @(Get-Content -LiteralPath $cachePath | Sort-Object)
    Assert-True ($scan.Count -eq 1 -and ($cachedKeys -join "`n") -eq ($expectedKeys -join "`n")) `
        'The cache should list exactly the terminal records, keyed by their file metadata.'
    $cacheWrittenAt = [IO.File]::GetLastWriteTimeUtc($cachePath)
    $scan = @(Get-ManagedJobActiveRecords -UpdateCache)
    Assert-True ($scan.Count -eq 1 -and [IO.File]::GetLastWriteTimeUtc($cachePath) -eq $cacheWrittenAt) `
        'A scan that recognizes every cached record should find nothing new and leave the cache untouched.'

    # A cached entry describes one exact file. A rewritten record is read again.
    New-FixtureRecord -Id $stoppedId -Name 'contract server' -Status running -AgeMinutes 30
    $scan = @(Get-ManagedJobActiveRecords -UpdateCache)
    Assert-True ($scan.Count -eq 2 -and $scan.id -contains $stoppedId) `
        'A record rewritten after it was cached must be read again and reported as active.'
    Assert-True (@(Get-Content -LiteralPath $cachePath).Count -eq 3) `
        'The cache should drop the entry of a record that is active again.'
    New-FixtureRecord -Id $stoppedId -Name 'contract server' -Status stopped -AgeMinutes 30
    $null = @(Get-ManagedJobActiveRecords -UpdateCache)

    # A late host can publish running over a terminal record while a scan is
    # under way, after the directory listing was read. The scan must notice
    # the new version whatever it concluded first: from a cache entry (the
    # stopped fixture, listed after the running one) or from a parsed record
    # (the nested fixture, read before it; its text mentions an active status,
    # so it is parsed and found terminal). The running fixture is emitted in
    # between, and both rewrites happen while the scan is paused on it.
    $nestedId = '20000101-000000-contract-nested-000001'
    New-FixtureRecord -Id $nestedId -Name 'contract nested' -Status completed -AgeMinutes 35
    $nestedRecord = Read-ManagedJob -Path (Get-ManagedJobFile -Id $nestedId)
    $nestedRecord | Add-Member -NotePropertyName previous -NotePropertyValue ([ordered]@{ status = 'running' })
    Write-ManagedJob -Path (Get-ManagedJobFile -Id $nestedId) -Job $nestedRecord
    $scan = @(Get-ManagedJobActiveRecords | ForEach-Object {
        if ($_.id -eq $runningId) {
            New-FixtureRecord -Id $stoppedId -Name 'contract server' -Status running -AgeMinutes 30
            New-FixtureRecord -Id $nestedId -Name 'contract nested' -Status running -AgeMinutes 35
        }
        $_
    })
    Assert-True ($scan.Count -eq 3 -and $scan.id -contains $stoppedId -and $scan.id -contains $nestedId) `
        "Records rewritten as active during a scan must still be reported by that scan. Reported: $($scan.id -join ', ')"
    Remove-Item -LiteralPath (Get-ManagedJobFile -Id $nestedId) -Force
    New-FixtureRecord -Id $stoppedId -Name 'contract server' -Status stopped -AgeMinutes 30
    Set-Content -LiteralPath $cachePath -Value @('not a cache entry', "$completedId.json|1|1") -Encoding utf8
    $scan = @(Get-ManagedJobActiveRecords -UpdateCache)
    $cachedKeys = @(Get-Content -LiteralPath $cachePath | Sort-Object)
    $expectedKeys = @($terminalIds | ForEach-Object { Get-RecordKey -Id $_ } | Sort-Object)
    Assert-True ($scan.Count -eq 1 -and ($cachedKeys -join "`n") -eq ($expectedKeys -join "`n")) `
        'A damaged or stale cache should cost one full scan and be rebuilt, never hide or invent a record.'

    # wait: expiry is a normal result, not an error.
    $waitTimer = [Diagnostics.Stopwatch]::StartNew()
    $expired = Invoke-ControllerProcess -Arguments @('wait', '-Id', $runningId, '-TimeoutSeconds', '1')
    $waitTimer.Stop()
    $expiredRecord = $expired.output | ConvertFrom-Json
    Assert-True ($expired.exitCode -eq 0 -and $expiredRecord.id -eq $runningId -and $expiredRecord.status -eq 'running' -and
        $expiredRecord.timedOut -eq $true) `
        "An expired wait should exit 0 and return the current record with timedOut set. Output: $($expired.output)"
    Assert-True ($waitTimer.Elapsed.TotalSeconds -ge 1) 'An expired wait should have waited for its bound.'
    $finished = Invoke-ControllerProcess -Arguments @('wait', '-Id', $completedId, '-TimeoutSeconds', '5')
    $finishedRecord = $finished.output | ConvertFrom-Json
    Assert-True ($finished.exitCode -eq 0 -and $finishedRecord.status -eq 'completed' -and $finishedRecord.timedOut -eq $false) `
        'A wait on a finished job should return its record with timedOut cleared.'
    $unknownWait = Invoke-ControllerProcess -Arguments @('wait', '-Id', '20000101-000000-contract-unknown-000001', '-TimeoutSeconds', '1')
    Assert-True ($unknownWait.exitCode -ne 0 -and $unknownWait.output -match 'record not found') `
        'A wait on an unknown id should still fail.'

    # stop: a job that already ended returns its record unchanged.
    foreach ($terminalId in $terminalIds) {
        $before = Get-Content -LiteralPath (Get-ManagedJobFile -Id $terminalId) -Raw
        $stopResult = Invoke-ControllerProcess -Arguments @('stop', '-Id', $terminalId)
        $stopRecord = $stopResult.output | ConvertFrom-Json
        Assert-True ($stopResult.exitCode -eq 0 -and $stopRecord.id -eq $terminalId -and
            $stopRecord.status -eq ($before | ConvertFrom-Json).status) `
            "Stopping a job that already ended should exit 0 and return its record. Output: $($stopResult.output)"
        Assert-True ((Get-Content -LiteralPath (Get-ManagedJobFile -Id $terminalId) -Raw) -eq $before) `
            'Stopping a job that already ended must not change its record.'
    }
    $unknownStop = Invoke-ControllerProcess -Arguments @('stop', '-Id', '20000101-000000-contract-unknown-000001')
    Assert-True ($unknownStop.exitCode -ne 0 -and $unknownStop.output -match 'record not found') `
        'A stop on an unknown id should still fail.'

    # list and status without -Id: JSON by default, narrowed by name and status.
    $listed = Invoke-ControllerProcess -Arguments @('list')
    $listedJobs = @($listed.output | ConvertFrom-Json)
    Assert-True ($listed.exitCode -eq 0 -and $listedJobs.Count -eq 6 -and $listedJobs[0].id -eq $runningId) `
        "A plain list should print every record as JSON, newest first. Output: $($listed.output)"
    $statusJobs = @((Invoke-ControllerProcess -Arguments @('status')).output | ConvertFrom-Json)
    Assert-True ($statusJobs.Count -eq 6) 'A status call without an id should print the same JSON collection.'
    $flaggedJobs = @((Invoke-ControllerProcess -Arguments @('list', '-Json')).output | ConvertFrom-Json)
    Assert-True ($flaggedJobs.Count -eq 6) 'Callers that already pass -Json should keep working.'
    $named = @((Invoke-ControllerProcess -Arguments @('list', '-Name', 'SERVER')).output | ConvertFrom-Json)
    Assert-True ($named.Count -eq 2 -and $named.id -contains $runningId -and $named.id -contains $stoppedId) `
        'A name filter without wildcards should match part of the job name, ignoring case.'
    $wildcard = @((Invoke-ControllerProcess -Arguments @('list', '-Name', 'contract b*')).output | ConvertFrom-Json)
    Assert-True ($wildcard.Count -eq 2 -and $wildcard.id -contains $completedId -and $wildcard.id -contains $failedId) `
        'A name filter with wildcards should be used as the pattern.'
    $lost = @((Invoke-ControllerProcess -Arguments @('list', '-Name', 'contract server', '-Status', 'running')).output | ConvertFrom-Json)
    Assert-True ($lost.Count -eq 1 -and $lost[0].id -eq $runningId) `
        'Name and status together should recover the id of a running job.'
    $nothing = Invoke-ControllerProcess -Arguments @('list', '-Name', 'no such job')
    Assert-True ($nothing.exitCode -eq 0 -and @($nothing.output | ConvertFrom-Json).Count -eq 0) `
        'A filter that matches nothing should print an empty JSON array.'
    $table = Invoke-ControllerProcess -Arguments @('list', '-Table', '-Status', 'running')
    # Some hosts colour the table header, so compare the text without styling.
    $tableText = $table.output -replace '\x1b\[[0-9;]*m', ''
    Assert-True ($table.exitCode -eq 0 -and $tableText -match '\bid\s+name\s+kind\s+status\b' -and
        $tableText -match [regex]::Escape($runningId) -and $tableText -notmatch '^\s*\[') `
        "The table view should stay available behind -Table. Exit code $($table.exitCode). Output: $tableText"
    $conflict = Invoke-ControllerProcess -Arguments @('list', '-Table', '-Json')
    Assert-True ($conflict.exitCode -ne 0 -and $conflict.output -match 'cannot be combined with -Json') `
        'Asking for both output forms should be rejected.'

    # start: the equivalent-job check still sees active records with a cached
    # history, and a real launch runs end to end through the shortened lock.
    $duplicateArguments = @('-NoProfile', '-Command', 'Start-Sleep -Seconds 29')
    $startingId = '20000101-000000-contract-starting-000001'
    New-FixtureRecord -Id $startingId -Name 'contract starting' -Status starting -AgeMinutes 0 -Fingerprint (
        Get-InvocationFingerprint -Executable $pwsh -Arguments $duplicateArguments -WorkingDirectory $testRoot -Environment @{})
    $duplicateError = $null
    try {
        & $controller start -StateRoot $stateRoot -Name 'contract duplicate' -Executable $pwsh -Arguments $duplicateArguments `
            -WorkingDirectory $testRoot -Lifetime Persistent | Out-Null
    } catch { $duplicateError = $_.Exception.Message }
    Assert-True ($duplicateError -match [regex]::Escape($startingId)) `
        "An equivalent active record should still block a launch. Error: $duplicateError"
    Remove-Item -LiteralPath (Get-ManagedJobFile -Id $startingId) -Force

    $started = (& $controller start -StateRoot $stateRoot -Name 'contract real' -Executable $pwsh `
        -Arguments @('-NoProfile', '-Command', 'Write-Output contract-ok') -WorkingDirectory $testRoot `
        -Lifetime Persistent | Out-String) | ConvertFrom-Json
    $startedId = $started.id
    $final = (& $controller wait -StateRoot $stateRoot -Id $startedId -TimeoutSeconds 60 | Out-String) | ConvertFrom-Json
    Assert-True ($final.status -eq 'completed' -and $final.exitCode -eq 0 -and $final.timedOut -eq $false) `
        "A real job should start and complete with terminal history present. Status: $($final.status)"
    $startedId = $null
    $cachedNames = @(Get-Content -LiteralPath $cachePath | ForEach-Object { ($_ -split '\|')[0] })
    Assert-True (@($terminalIds | Where-Object { "$_.json" -notin $cachedNames }).Count -eq 0) `
        'A start should leave the terminal history cached for the next launch.'
    Assert-True ((Get-ManagedJobActiveRecords).id -contains $runningId) `
        'The active fixture should still be reported after a real launch.'

    # run: start, wait, and print the outcome with the end of the log in one call.
    $ran = @(& $controller run -StateRoot $stateRoot -Name 'contract run' -Executable $pwsh `
        -Arguments @('-NoProfile', '-Command', '1..5 | ForEach-Object { "line $_" }; "marker run-ok"; exit 3') `
        -WorkingDirectory $testRoot -Lifetime Persistent -TimeoutSeconds 60 -LogPattern 'line [45]|marker')
    Assert-True ($ran[0] -match '^job \S+ status=failed exit=3 seconds=\d+ timedOut=False$') `
        "A run should print one status line with the job's exit code. Output: $($ran -join ' | ')"
    Assert-True ($ran[1] -match 'last 3 of 3 lines matching the pattern' -and $ran[-1] -eq 'marker run-ok' -and
        $ran -contains 'line 4' -and $ran -notcontains 'line 1') `
        "A run should print only the log lines its pattern selects. Output: $($ran -join ' | ')"

    # A run whose bound expires leaves the job running and says how to wait on.
    $slowRun = @(& $controller run -StateRoot $stateRoot -Name 'contract slow run' -Executable $pwsh `
        -Arguments @('-NoProfile', '-Command', 'Start-Sleep -Seconds 28') -WorkingDirectory $testRoot `
        -Lifetime Persistent -TimeoutSeconds 1 -Tail 0)
    Assert-True ($slowRun[0] -match '^job (?<id>\S+) status=(?:starting|running) exit=- seconds=\d+ timedOut=True$') `
        "An expired run should report the job as still running. Output: $($slowRun -join ' | ')"
    $startedId = $Matches['id']
    Assert-True ($slowRun.Count -eq 2 -and $slowRun[1] -eq "still running; wait again with: wait -Id $startedId -Summary -TimeoutSeconds <seconds>") `
        "An expired run should name the wait that continues it, and -Tail 0 should print no log. Output: $($slowRun -join ' | ')"

    # wait with several ids returns when the first of them has ended.
    $anyTimer = [Diagnostics.Stopwatch]::StartNew()
    $any = @((& $controller wait -StateRoot $stateRoot -Id $startedId, $completedId -TimeoutSeconds 20 | Out-String) | ConvertFrom-Json)
    $anyTimer.Stop()
    Assert-True ($any.Count -eq 2 -and $any[0].id -eq $startedId -and $any[0].status -eq 'running' -and
        $any[1].id -eq $completedId -and $any[1].status -eq 'completed' -and
        $any[0].timedOut -eq $false -and $any[1].timedOut -eq $false) `
        'A wait on several ids should return every record, in the order asked, once one job has ended.'
    Assert-True ($anyTimer.Elapsed.TotalSeconds -lt 15) 'A wait on several ids must not wait for the job that is still running.'
    $noneEnded = @((& $controller wait -StateRoot $stateRoot -Id $startedId, $runningId -TimeoutSeconds 1 | Out-String) | ConvertFrom-Json)
    Assert-True ($noneEnded.Count -eq 2 -and @($noneEnded | Where-Object { $_.timedOut -eq $true }).Count -eq 2) `
        'A wait on several running jobs should mark each of them timed out when the bound expires.'
    $summarized = Invoke-ControllerProcess -Arguments @('wait', '-Id', "$startedId,$completedId", '-Summary', '-Tail', '0')
    $summaryLines = @($summarized.output -split "`r?`n" | Where-Object { $_ -match '^job ' })
    Assert-True ($summarized.exitCode -eq 0 -and $summaryLines.Count -eq 2 -and
        $summaryLines[0] -match "^job $([regex]::Escape($startedId)) status=running " -and
        $summaryLines[1] -match "^job $([regex]::Escape($completedId)) status=completed exit=0 ") `
        "A comma-separated id list should work from another process, and -Summary should print one line per job. Output: $($summarized.output)"
    & $controller stop -StateRoot $stateRoot -Id $startedId | Out-Null
    $startedId = $null

    # A record that lacks optional fields still summarizes, and does not hide
    # the job listed after it.
    $sparseId = '20000101-000000-contract-sparse-000001'
    [ordered]@{ schemaVersion = 3; id = $sparseId; name = 'contract sparse'; status = 'completed' } |
        ConvertTo-Json | Set-Content -LiteralPath (Get-ManagedJobFile -Id $sparseId) -Encoding utf8
    $sparse = Invoke-ControllerProcess -Arguments @('wait', '-Id', "$sparseId,$completedId", '-Summary')
    $sparseLines = @($sparse.output -split "`r?`n" | Where-Object { $_ })
    Assert-True ($sparse.exitCode -eq 0 -and $sparseLines -contains "job $sparseId status=completed exit=- seconds=- timedOut=False" -and
        $sparseLines -contains "log of job ${sparseId}: no log path recorded" -and
        @($sparseLines | Where-Object { $_ -match "^job $([regex]::Escape($completedId)) status=completed exit=0 " }).Count -eq 1) `
        "A summary should print placeholders for a record without timestamps, exit code or log path, then the next job. Output: $($sparse.output)"
    Assert-True (@($sparseLines | Select-Object -First 2 | Where-Object { $_ -match '^job ' }).Count -eq 2) `
        "Every status line should come before any log. Output: $($sparse.output)"
    Remove-Item -LiteralPath (Get-ManagedJobFile -Id $sparseId) -Force

    # logs: a pattern selects lines before the tail is taken.
    $selected = @(& $controller logs -StateRoot $stateRoot -Id (($ran[0] -split ' ')[1]) -LogPattern '^line' -Tail 2)
    Assert-True (($selected -join ',') -eq 'line 4,line 5') "A log pattern should apply before the tail. Output: $($selected -join ',')"

    # The new parameters are rejected where they mean nothing.
    foreach ($rejected in @(
        @{ arguments = @('status', '-Id', "$completedId,$failedId"); message = 'valid only for wait' },
        @{ arguments = @('list', '-Summary'); message = '-Summary is valid only for wait' },
        @{ arguments = @('status', '-LogPattern', 'x'); message = '-LogPattern is valid only for' },
        @{ arguments = @('logs', '-Id', $completedId, '-LogPattern', 'x', '-Follow'); message = 'cannot be combined with -Follow' },
        @{ arguments = @('stop', '-Id', $completedId, '-TimeoutSeconds', '5'); message = 'valid only for wait and run' }
    )) {
        $rejection = Invoke-ControllerProcess -Arguments $rejected.arguments
        Assert-True ($rejection.exitCode -ne 0 -and $rejection.output -match [regex]::Escape($rejected.message)) `
            "The controller should reject: $($rejected.arguments -join ' '). Output: $($rejection.output)"
    }

    [pscustomobject]@{ result = 'passed'; assertions = $assertionCount } | ConvertTo-Json
} finally {
    if ($startedId) {
        try { & $controller stop -StateRoot $stateRoot -Id $startedId | Out-Null } catch {}
    }
    if ($testRoot.StartsWith([IO.Path]::GetTempPath(), [StringComparison]::OrdinalIgnoreCase) -and
        (Split-Path -Leaf $testRoot) -like 'managed-jobs-contract-*') {
        Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
