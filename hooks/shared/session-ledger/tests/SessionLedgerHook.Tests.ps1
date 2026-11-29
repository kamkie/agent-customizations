[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$hookPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'SessionLedger.Hook.ps1'
$repoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)))
$cliPath = Join-Path $repoRoot 'skills/session-ledger/scripts/Invoke-SessionLedger.ps1'
$pwsh = (Get-Command pwsh -ErrorAction Stop).Source
$utf8 = [Text.UTF8Encoding]::new($false)
$assertionCount = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "Assertion failed: $Message" }
    $script:assertionCount++
}

function Invoke-LedgerHook {
    param(
        [AllowEmptyString()][string]$InputText,
        [Parameter(Mandatory)][string]$LedgerRoot,
        [hashtable]$ExtraEnv = @{}
    )

    $savedRoot = $env:SESSION_LEDGER_ROOT
    $savedExtra = @{}
    $env:SESSION_LEDGER_ROOT = $LedgerRoot
    foreach ($k in $ExtraEnv.Keys) {
        $savedExtra[$k] = [Environment]::GetEnvironmentVariable($k)
        [Environment]::SetEnvironmentVariable($k, $ExtraEnv[$k])
    }
    try {
        $output = ($InputText | & $pwsh -NoProfile -ExecutionPolicy Bypass -File $hookPath -ManagedHookId session-ledger-test 2>&1 | Out-String).Trim()
        Assert-True ($LASTEXITCODE -eq 0) "Hook must always exit 0: $InputText"
        return $output
    } finally {
        $env:SESSION_LEDGER_ROOT = $savedRoot
        foreach ($k in $ExtraEnv.Keys) {
            [Environment]::SetEnvironmentVariable($k, $savedExtra[$k])
        }
    }
}

function Invoke-LedgerSet {
    param(
        [Parameter(Mandatory)][string]$LedgerRoot,
        [Parameter(Mandatory)][string]$SessionId,
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][string]$Title,
        [Parameter(Mandatory)][string]$Status,
        [string]$Detail
    )

    $savedRoot = $env:SESSION_LEDGER_ROOT
    $env:SESSION_LEDGER_ROOT = $LedgerRoot
    try {
        $cliArgs = @('set', '-SessionId', $SessionId, '-Id', $Id, '-Title', $Title, '-Status', $Status)
        if ($PSBoundParameters.ContainsKey('Detail')) {
            $cliArgs += @('-Detail', $Detail)
        }
        $null = & $pwsh -NoProfile -ExecutionPolicy Bypass -File $cliPath @cliArgs
        Assert-True ($LASTEXITCODE -eq 0) "CLI set failed for $SessionId/$Id"
    } finally {
        $env:SESSION_LEDGER_ROOT = $savedRoot
    }
}

function Invoke-LedgerShow {
    param(
        [Parameter(Mandatory)][string]$LedgerRoot,
        [Parameter(Mandatory)][string]$SessionId,
        [switch]$Compact,
        [switch]$IncludeParked
    )

    $savedRoot = $env:SESSION_LEDGER_ROOT
    $env:SESSION_LEDGER_ROOT = $LedgerRoot
    try {
        $cliArgs = @('show', '-SessionId', $SessionId)
        if ($Compact) { $cliArgs += '-Compact' }
        if ($IncludeParked) { $cliArgs += '-IncludeParked' }
        $output = (& $pwsh -NoProfile -ExecutionPolicy Bypass -File $cliPath @cliArgs 2>&1 | Out-String).Trim()
        Assert-True ($LASTEXITCODE -eq 0) "CLI show failed for ${SessionId}: $output"
        return $output
    } finally {
        $env:SESSION_LEDGER_ROOT = $savedRoot
    }
}

function Invoke-LedgerClear {
    param(
        [Parameter(Mandatory)][string]$LedgerRoot,
        [Parameter(Mandatory)][string]$SessionId
    )

    $savedRoot = $env:SESSION_LEDGER_ROOT
    $env:SESSION_LEDGER_ROOT = $LedgerRoot
    try {
        $null = & $pwsh -NoProfile -ExecutionPolicy Bypass -File $cliPath clear -SessionId $SessionId
        Assert-True ($LASTEXITCODE -eq 0) "CLI clear failed for $SessionId"
    } finally {
        $env:SESSION_LEDGER_ROOT = $savedRoot
    }
}

function Get-LedgerPathForSession {
    param([string]$LedgerRoot, [string]$SessionId)
    $hex = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes($SessionId))).ToLowerInvariant()
    Join-Path $LedgerRoot "$hex.ledger.json"
}

function Get-AgyReminderPathForSession {
    param([string]$LedgerRoot, [string]$SessionId)
    $hex = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes($SessionId))).ToLowerInvariant()
    Join-Path $LedgerRoot "$hex.agy-reminder.json"
}

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("session-ledger-hook-tests-" + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($tempRoot)

try {
    # 1. Fail-open on malformed, empty, or unknown payloads.
    $malformed = @(
        '',
        'not json',
        '[]',
        '{}',
        '{"hook_event_name":"UserPromptSubmit"}',
        '{"hook_event_name":"Stop","session_id":"","stop_hook_active":false}',
        '{"hook_event_name":"UnknownEvent","session_id":"s1"}',
        '{"hookEventName":"PreInvocation"}',
        '{"hookEventName":"UnknownEvent","conversationId":"c1"}'
    )
    foreach ($bad in $malformed) {
        $out = Invoke-LedgerHook -InputText $bad -LedgerRoot $tempRoot
        Assert-True ($out -eq '') "Malformed/unknown payload must fail open with empty stdout: $bad"
    }

    # Fail-open on corrupt ledger file.
    $corruptPath = Get-LedgerPathForSession -LedgerRoot $tempRoot -SessionId 'corrupt-sess'
    [IO.File]::WriteAllText($corruptPath, '{corrupt', $utf8)
    $corruptOut = Invoke-LedgerHook -InputText '{"hook_event_name":"Stop","session_id":"corrupt-sess","stop_hook_active":false}' -LedgerRoot $tempRoot
    Assert-True ($corruptOut -eq '') 'Corrupt ledger file must fail open silently.'

    # 2. Codex/Claude UserPromptSubmit: absent -> silent; only done/parked -> silent; active -> 2-line reminder.
    $sCodex = 'codex-session-01'
    $promptPayload = ([ordered]@{ hook_event_name = 'UserPromptSubmit'; session_id = $sCodex } | ConvertTo-Json -Compress)
    Assert-True ((Invoke-LedgerHook -InputText $promptPayload -LedgerRoot $tempRoot) -eq '') 'Absent ledger must emit nothing on UserPromptSubmit.'

    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sCodex -Id 'done-1' -Title 'Done item' -Status 'done'
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sCodex -Id 'parked-1' -Title 'Parked item' -Status 'parked'
    Assert-True ((Invoke-LedgerHook -InputText $promptPayload -LedgerRoot $tempRoot) -eq '') 'Only done/parked items must emit nothing on UserPromptSubmit.'

    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sCodex -Id 'open-1' -Title 'Fix tests' -Status 'open'
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sCodex -Id 'wait-1' -Title 'Watch CI' -Status 'waiting_external'
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sCodex -Id 'ask-1' -Title 'Confirm rollout' -Status 'blocked_on_user'

    $promptOut = Invoke-LedgerHook -InputText $promptPayload -LedgerRoot $tempRoot
    Assert-True (-not [string]::IsNullOrWhiteSpace($promptOut)) 'Active items must emit reminder on UserPromptSubmit.'
    $promptJson = $promptOut | ConvertFrom-Json
    Assert-True ($promptJson.hookSpecificOutput.hookEventName -ceq 'UserPromptSubmit') 'hookEventName must be UserPromptSubmit.'
    $ctx = [string]$promptJson.hookSpecificOutput.additionalContext
    $ctxLines = @($ctx -split "`n")
    Assert-True ($ctxLines.Count -eq 2) "Reminder should be compact 2 lines, got $($ctxLines.Count): $ctx"
    Assert-True ($ctx.Contains('3 active')) "Reminder should report active count: $ctx"
    Assert-True ($ctx.Contains('[open-1] Fix tests (open)')) "Reminder missing open-1: $ctx"
    Assert-True ($ctx.Contains('[wait-1] Watch CI (waiting_external)')) "Reminder missing wait-1: $ctx"
    Assert-True ($ctx.Contains('[ask-1] Confirm rollout (blocked_on_user)')) "Reminder missing ask-1: $ctx"
    Assert-True (-not $ctx.Contains('done-1') -and -not $ctx.Contains('parked-1')) "Reminder must exclude done/parked items: $ctx"

    # Cap at 10 items + '...' for large active lists.
    $sMany = 'codex-many-items'
    for ($i = 1; $i -le 12; $i++) {
        Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sMany -Id "task-$i" -Title "Task $i" -Status 'open'
    }
    $manyOut = Invoke-LedgerHook -InputText (([ordered]@{ hook_event_name = 'UserPromptSubmit'; session_id = $sMany } | ConvertTo-Json -Compress)) -LedgerRoot $tempRoot
    $manyCtx = ($manyOut | ConvertFrom-Json).hookSpecificOutput.additionalContext
    Assert-True ($manyCtx.Contains('task-10') -and -not $manyCtx.Contains('task-11') -and $manyCtx.Contains('... (+2 more)')) "Reminder must cap cleanly at 10 items: $manyCtx"

    # 3. Antigravity PreInvocation: deduped reminders + clearing message on completion (Sol-4).
    $sAg = 'ag-conv-101'
    $preInvPayload = ([ordered]@{ hookEventName = 'PreInvocation'; conversationId = $sAg } | ConvertTo-Json -Compress)
    $agReminderFile = Get-AgyReminderPathForSession -LedgerRoot $tempRoot -SessionId $sAg
    Assert-True ((Invoke-LedgerHook -InputText $preInvPayload -LedgerRoot $tempRoot) -eq '') 'Absent ledger must emit nothing on PreInvocation.'

    # First PreInvocation injects reminder and stores fingerprint state.
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sAg -Id 'ag-open' -Title 'Verify schema' -Status 'open'
    $preOut1 = Invoke-LedgerHook -InputText $preInvPayload -LedgerRoot $tempRoot
    Assert-True (-not [string]::IsNullOrWhiteSpace($preOut1)) 'First PreInvocation with active items must inject reminder.'
    $preJson1 = $preOut1 | ConvertFrom-Json
    Assert-True (@($preJson1.injectSteps).Count -eq 1) 'Antigravity PreInvocation must emit 1 injectSteps entry.'
    $agMsg1 = [string]$preJson1.injectSteps[0].systemMessage.systemMessage
    Assert-True ($agMsg1.Contains('[ag-open] Verify schema (open)')) "Antigravity reminder missing item: $agMsg1"
    Assert-True (@($agMsg1 -split "`n").Count -eq 2) "Antigravity reminder should be 2 lines: $agMsg1"
    Assert-True ([IO.File]::Exists($agReminderFile)) 'PreInvocation must persist .agy-reminder.json fingerprint state.'

    # Second unchanged PreInvocation must emit NOTHING (no duplicate trajectory spam).
    $preOut2 = Invoke-LedgerHook -InputText $preInvPayload -LedgerRoot $tempRoot
    Assert-True ($preOut2 -eq '') "Second unchanged PreInvocation must emit nothing, got: $preOut2"

    # Changing status/items changes fingerprint and injects updated reminder.
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sAg -Id 'ag-open' -Title 'Verify schema' -Status 'waiting_external'
    $preOut3 = Invoke-LedgerHook -InputText $preInvPayload -LedgerRoot $tempRoot
    Assert-True (-not [string]::IsNullOrWhiteSpace($preOut3)) 'Status change must trigger updated PreInvocation reminder.'
    $agMsg3 = [string]($preOut3 | ConvertFrom-Json).injectSteps[0].systemMessage.systemMessage
    Assert-True ($agMsg3.Contains('[ag-open] Verify schema (waiting_external)')) "Updated PreInvocation reminder missing new status: $agMsg3"

    # Unchanged again -> silent.
    Assert-True ((Invoke-LedgerHook -InputText $preInvPayload -LedgerRoot $tempRoot) -eq '') 'Repeated PreInvocation after update must emit nothing.'

    # Completing all active items emits ONE clearing message and removes .agy-reminder.json.
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sAg -Id 'ag-open' -Title 'Verify schema' -Status 'done'
    $preClear = Invoke-LedgerHook -InputText $preInvPayload -LedgerRoot $tempRoot
    Assert-True (-not [string]::IsNullOrWhiteSpace($preClear)) 'Completing all active items must emit clearing message on PreInvocation.'
    $agClearMsg = [string]($preClear | ConvertFrom-Json).injectSteps[0].systemMessage.systemMessage
    Assert-True ($agClearMsg -ceq 'Session ledger: no active items remain.') "Unexpected clearing message: $agClearMsg"
    Assert-True (-not [IO.File]::Exists($agReminderFile)) 'Clearing message must remove .agy-reminder.json state file.'

    # Subsequent PreInvocation emits NOTHING.
    Assert-True ((Invoke-LedgerHook -InputText $preInvPayload -LedgerRoot $tempRoot) -eq '') 'PreInvocation after clearing must emit nothing.'

    # Clearing the ledger file entirely via CLI also triggers ONE clearing message then silence.
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sAg -Id 'ag-open' -Title 'Verify schema' -Status 'open'
    Assert-True (-not [string]::IsNullOrWhiteSpace((Invoke-LedgerHook -InputText $preInvPayload -LedgerRoot $tempRoot))) 'Re-opening item must inject again.'
    Invoke-LedgerClear -LedgerRoot $tempRoot -SessionId $sAg
    $preClearAfterCli = Invoke-LedgerHook -InputText $preInvPayload -LedgerRoot $tempRoot
    $agClearCliMsg = [string]($preClearAfterCli | ConvertFrom-Json).injectSteps[0].systemMessage.systemMessage
    Assert-True ($agClearCliMsg -ceq 'Session ledger: no active items remain.') "CLI clear must trigger clearing message on next PreInvocation: $agClearCliMsg"
    Assert-True ((Invoke-LedgerHook -InputText $preInvPayload -LedgerRoot $tempRoot) -eq '') 'PreInvocation after CLI clear message must emit nothing.'

    # Restore ag-open as open for Stop tests below.
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sAg -Id 'ag-open' -Title 'Verify schema' -Status 'open'

    # 4. Codex/Claude Stop: blocks ONLY on open items when stop_hook_active is explicitly false.
    $sNonOpen = 'codex-non-open'
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sNonOpen -Id 'w' -Title 'Waiting' -Status 'waiting_external'
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sNonOpen -Id 'b' -Title 'Blocked' -Status 'blocked_on_user'
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sNonOpen -Id 'p' -Title 'Parked' -Status 'parked'
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sNonOpen -Id 'd' -Title 'Done' -Status 'done'
    $stopNonOpen = ([ordered]@{ hook_event_name = 'Stop'; session_id = $sNonOpen; stop_hook_active = $false } | ConvertTo-Json -Compress)
    Assert-True ((Invoke-LedgerHook -InputText $stopNonOpen -LedgerRoot $tempRoot) -eq '') 'Non-open statuses must never block Stop.'

    $stopCodex = ([ordered]@{ hook_event_name = 'Stop'; session_id = $sCodex; stop_hook_active = $false } | ConvertTo-Json -Compress)
    $stopCodexOut = Invoke-LedgerHook -InputText $stopCodex -LedgerRoot $tempRoot
    Assert-True ($stopCodexOut -and $stopCodexOut -notmatch '[^\x20-\x7E]') "Codex Stop block must be one-line ASCII JSON: $stopCodexOut"
    $stopCodexJson = $stopCodexOut | ConvertFrom-Json
    Assert-True ($stopCodexJson.decision -ceq 'block') "Codex Stop must emit decision=block: $stopCodexOut"
    Assert-True ($stopCodexJson.reason.Contains('[open-1] Fix tests')) "Codex Stop reason must name open item: $($stopCodexJson.reason)"
    Assert-True ($stopCodexJson.reason.Contains('waiting_external') -and $stopCodexJson.reason.Contains('blocked_on_user')) 'Codex Stop reason must name reclassification statuses.'

    # stop_hook_active: true or missing/non-bool must NOT block.
    $stopCodexActive = ([ordered]@{ hook_event_name = 'Stop'; session_id = $sCodex; stop_hook_active = $true } | ConvertTo-Json -Compress)
    Assert-True ((Invoke-LedgerHook -InputText $stopCodexActive -LedgerRoot $tempRoot) -eq '') 'stop_hook_active=true must pass silently.'
    $stopCodexMissingFlag = ([ordered]@{ hook_event_name = 'Stop'; session_id = $sCodex } | ConvertTo-Json -Compress)
    Assert-True ((Invoke-LedgerHook -InputText $stopCodexMissingFlag -LedgerRoot $tempRoot) -eq '') 'Missing stop_hook_active must pass silently.'
    $stopCodexStringFlag = ([ordered]@{ hook_event_name = 'Stop'; session_id = $sCodex; stop_hook_active = 'false' } | ConvertTo-Json -Compress)
    Assert-True ((Invoke-LedgerHook -InputText $stopCodexStringFlag -LedgerRoot $tempRoot) -eq '') 'Non-bool stop_hook_active must pass silently.'

    # 5. Antigravity Stop: decision=continue on open items when continuationActive != true and terminationReason absent or NO_TOOL_CALL.
    $agStopOk = ([ordered]@{ hookEventName = 'Stop'; conversationId = $sAg; continuationActive = $false; terminationReason = 'NO_TOOL_CALL' } | ConvertTo-Json -Compress)
    $agStopOut = Invoke-LedgerHook -InputText $agStopOk -LedgerRoot $tempRoot
    Assert-True ($agStopOut -and $agStopOut -notmatch '[^\x20-\x7E]') "Antigravity Stop must be one-line ASCII JSON: $agStopOut"
    $agStopJson = $agStopOut | ConvertFrom-Json
    Assert-True ($agStopJson.decision -ceq 'continue') "Antigravity Stop must emit decision=continue: $agStopOut"
    Assert-True ($agStopJson.reason.Contains('[ag-open] Verify schema')) "Antigravity Stop reason must name open item: $($agStopJson.reason)"

    $agStopNoReason = ([ordered]@{ hookEventName = 'Stop'; conversationId = $sAg; continuationActive = $false } | ConvertTo-Json -Compress)
    $agStopNoReasonJson = (Invoke-LedgerHook -InputText $agStopNoReason -LedgerRoot $tempRoot) | ConvertFrom-Json
    Assert-True ($agStopNoReasonJson.decision -ceq 'continue') 'Antigravity Stop with omitted terminationReason must continue.'

    $agStopActive = ([ordered]@{ hookEventName = 'Stop'; conversationId = $sAg; continuationActive = $true; terminationReason = 'NO_TOOL_CALL' } | ConvertTo-Json -Compress)
    Assert-True ((Invoke-LedgerHook -InputText $agStopActive -LedgerRoot $tempRoot) -eq '') 'Antigravity continuationActive=true must pass silently.'

    $agStopCancelled = ([ordered]@{ hookEventName = 'Stop'; conversationId = $sAg; continuationActive = $false; terminationReason = 'USER_CANCELLED' } | ConvertTo-Json -Compress)
    Assert-True ((Invoke-LedgerHook -InputText $agStopCancelled -LedgerRoot $tempRoot) -eq '') 'Antigravity non-NO_TOOL_CALL terminationReason must pass silently.'

    # Non-open items must not trigger Antigravity Stop continuation.
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sAg -Id 'ag-open' -Title 'Verify schema' -Status 'waiting_external'
    Assert-True ((Invoke-LedgerHook -InputText $agStopOk -LedgerRoot $tempRoot) -eq '') 'Antigravity Stop must not continue when no open items remain.'

    # 6. Codex/Claude SessionEnd: retains any non-done items (including parked) across resume,
    # deletes only when all items are done (or empty) or reason=='clear' (Opus-2, Sol-1, Sol-R2-1, Opus-R2-3).
    foreach ($nonDoneStatus in @('open', 'waiting_external', 'blocked_on_user', 'parked')) {
        $sessKeep = "sess-retain-$nonDoneStatus"
        Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sessKeep -Id 'k1' -Title "Kept $nonDoneStatus" -Status $nonDoneStatus
        $keepFile = Get-LedgerPathForSession -LedgerRoot $tempRoot -SessionId $sessKeep
        $endKeep = ([ordered]@{ hook_event_name = 'SessionEnd'; session_id = $sessKeep; reason = 'prompt_input_exit' } | ConvertTo-Json -Compress)
        Assert-True ((Invoke-LedgerHook -InputText $endKeep -LedgerRoot $tempRoot) -eq '') "SessionEnd must emit empty stdout for $nonDoneStatus."
        Assert-True ([IO.File]::Exists($keepFile)) "SessionEnd must RETAIN ledger with $nonDoneStatus item so resume keeps it."
    }

    # Ledger with done + parked items (including detail) survives SessionEnd and remains readable on resume.
    $sessDoneParked = 'sess-done-and-parked'
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sessDoneParked -Id 'd1' -Title 'Done task' -Status 'done'
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sessDoneParked -Id 'p1' -Title 'Parked follow-up' -Status 'parked' -Detail 'Revisit after release freeze'
    $doneParkedFile = Get-LedgerPathForSession -LedgerRoot $tempRoot -SessionId $sessDoneParked
    Assert-True ([IO.File]::Exists($doneParkedFile)) 'Done+parked ledger should exist before SessionEnd.'
    $endDoneParked = ([ordered]@{ hook_event_name = 'SessionEnd'; session_id = $sessDoneParked } | ConvertTo-Json -Compress)
    Assert-True ((Invoke-LedgerHook -InputText $endDoneParked -LedgerRoot $tempRoot) -eq '') 'SessionEnd must emit empty stdout for done+parked ledger.'
    Assert-True ([IO.File]::Exists($doneParkedFile)) 'SessionEnd must PRESERVE ledger when parked items remain.'
    $resumedShow = (Invoke-LedgerShow -LedgerRoot $tempRoot -SessionId $sessDoneParked) | ConvertFrom-Json -NoEnumerate
    $resumedParked = @($resumedShow.items | Where-Object { $_.id -ceq 'p1' })
    Assert-True ($resumedParked.Count -eq 1 -and $resumedParked[0].status -ceq 'parked' -and $resumedParked[0].detail -ceq 'Revisit after release freeze') 'Parked item and detail must remain intact on resume after SessionEnd.'
    $resumedCompact = Invoke-LedgerShow -LedgerRoot $tempRoot -SessionId $sessDoneParked -Compact -IncludeParked
    Assert-True ($resumedCompact -ceq '[p1] Parked follow-up (parked)') "show -Compact -IncludeParked after SessionEnd resume mismatch: $resumedCompact"

    # SessionEnd deletes ledger when ALL items are done.
    $sessAllDone = 'sess-all-done'
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sessAllDone -Id 'd1' -Title 'Done task 1' -Status 'done'
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sessAllDone -Id 'd2' -Title 'Done task 2' -Status 'done'
    $allDoneFile = Get-LedgerPathForSession -LedgerRoot $tempRoot -SessionId $sessAllDone
    Assert-True ([IO.File]::Exists($allDoneFile)) 'All-done ledger should exist before SessionEnd.'
    $endAllDone = ([ordered]@{ hook_event_name = 'SessionEnd'; session_id = $sessAllDone } | ConvertTo-Json -Compress)
    Assert-True ((Invoke-LedgerHook -InputText $endAllDone -LedgerRoot $tempRoot) -eq '') 'SessionEnd must emit empty stdout for all-done ledger.'
    Assert-True (-not [IO.File]::Exists($allDoneFile)) 'SessionEnd must DELETE ledger when every item is done.'

    # SessionEnd with reason=='clear' deletes ledger EVEN WHEN open or parked items exist.
    $codexFile = Get-LedgerPathForSession -LedgerRoot $tempRoot -SessionId $sCodex
    Assert-True ([IO.File]::Exists($codexFile)) 'Codex active ledger should exist before SessionEnd clear.'
    $endClear = ([ordered]@{ hook_event_name = 'SessionEnd'; session_id = $sCodex; reason = 'clear' } | ConvertTo-Json -Compress)
    Assert-True ((Invoke-LedgerHook -InputText $endClear -LedgerRoot $tempRoot) -eq '') 'SessionEnd clear must emit empty stdout.'
    Assert-True (-not [IO.File]::Exists($codexFile)) 'SessionEnd with reason=clear must delete ledger even with active items.'
    Assert-True ((Invoke-LedgerHook -InputText $endClear -LedgerRoot $tempRoot) -eq '') 'SessionEnd on already-absent ledger must succeed silently.'

    $endClearParked = ([ordered]@{ hook_event_name = 'SessionEnd'; session_id = $sessDoneParked; reason = 'clear' } | ConvertTo-Json -Compress)
    Assert-True ((Invoke-LedgerHook -InputText $endClearParked -LedgerRoot $tempRoot) -eq '') 'SessionEnd clear on parked ledger must emit empty stdout.'
    Assert-True (-not [IO.File]::Exists($doneParkedFile)) 'SessionEnd with reason=clear must delete ledger even with parked items.'

    # 7. TTL expiry pruning during SessionEnd and Stop (Opus-7, Sol-R2-2).
    $ttlRoot = Join-Path $tempRoot 'ttl-hook-prune'
    $null = [IO.Directory]::CreateDirectory($ttlRoot)
    $oldDt = [DateTime]::UtcNow.AddDays(-20)
    $oldTs = [DateTimeOffset]::UtcNow.AddDays(-20).ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [Globalization.CultureInfo]::InvariantCulture)
    $veryOldDt = [DateTime]::UtcNow.AddDays(-30)
    $veryOldTs = [DateTimeOffset]::UtcNow.AddDays(-30).ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [Globalization.CultureInfo]::InvariantCulture)
    $freshTs = [DateTimeOffset]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [Globalization.CultureInfo]::InvariantCulture)

    $staleByJson = Join-Path $ttlRoot '1111111111111111111111111111111111111111111111111111111111111111.ledger.json'
    $staleByMtime = Join-Path $ttlRoot '2222222222222222222222222222222222222222222222222222222222222222.ledger.json'
    $staleAgy = Join-Path $ttlRoot '3333333333333333333333333333333333333333333333333333333333333333.agy-reminder.json'
    $freshLedger = Join-Path $ttlRoot '4444444444444444444444444444444444444444444444444444444444444444.ledger.json'
    $lockedHash = '5555555555555555555555555555555555555555555555555555555555555555'
    $lockedStale = Join-Path $ttlRoot "$lockedHash.ledger.json"
    $lockedStaleLock = Join-Path $ttlRoot "$lockedHash.ledger.lock"

    [IO.File]::WriteAllText($staleByJson, (@{ schemaVersion = 1; updatedAtUtc = $oldTs; items = @() } | ConvertTo-Json -Compress), $utf8)
    [IO.File]::SetLastWriteTimeUtc($staleByJson, $oldDt)
    [IO.File]::WriteAllText($staleByMtime, '{corrupt-no-timestamp', $utf8)
    [IO.File]::SetLastWriteTimeUtc($staleByMtime, $oldDt)
    [IO.File]::WriteAllText($staleAgy, (@{ fingerprint = 'stale'; updatedAtUtc = $oldTs } | ConvertTo-Json -Compress), $utf8)
    [IO.File]::SetLastWriteTimeUtc($staleAgy, $oldDt)
    [IO.File]::WriteAllText($freshLedger, (@{ schemaVersion = 1; updatedAtUtc = $freshTs; items = @() } | ConvertTo-Json -Compress), $utf8)
    [IO.File]::WriteAllText($lockedStale, (@{ schemaVersion = 1; updatedAtUtc = $oldTs; items = @() } | ConvertTo-Json -Compress), $utf8)
    [IO.File]::SetLastWriteTimeUtc($lockedStale, $oldDt)

    $heldLock = [IO.File]::Open($lockedStaleLock, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    try {
        $endPrunePayload = ([ordered]@{ hook_event_name = 'SessionEnd'; session_id = 'prune-trigger' } | ConvertTo-Json -Compress)
        $pruneOut = Invoke-LedgerHook -InputText $endPrunePayload -LedgerRoot $ttlRoot -ExtraEnv @{ SESSION_LEDGER_TTL_DAYS = '14' }
        Assert-True ($pruneOut -eq '') 'SessionEnd with TTL pruning must emit empty stdout.'
    } finally {
        $heldLock.Dispose()
        if ([IO.File]::Exists($lockedStaleLock)) { [IO.File]::Delete($lockedStaleLock) }
    }

    Assert-True (-not [IO.File]::Exists($staleByJson)) 'SessionEnd must prune expired .ledger.json (updatedAtUtc + mtime).'
    Assert-True (-not [IO.File]::Exists($staleByMtime)) 'SessionEnd must prune expired .ledger.json (LastWriteTimeUtc fallback).'
    Assert-True (-not [IO.File]::Exists($staleAgy)) 'SessionEnd must prune expired .agy-reminder.json.'
    Assert-True ([IO.File]::Exists($freshLedger)) 'SessionEnd must keep fresh .ledger.json within TTL.'
    Assert-True ([IO.File]::Exists($lockedStale)) 'SessionEnd must skip locked expired .ledger.json safely.'

    # Stop hook also runs TTL pruning (now that lock is released, $lockedStale is pruned on Stop).
    $stopPrunePayload = ([ordered]@{ hook_event_name = 'Stop'; session_id = 'stop-prune-trigger'; stop_hook_active = $false } | ConvertTo-Json -Compress)
    Assert-True ((Invoke-LedgerHook -InputText $stopPrunePayload -LedgerRoot $ttlRoot -ExtraEnv @{ SESSION_LEDGER_TTL_DAYS = '14' }) -eq '') 'Stop pruning must pass silently when no open items exist.'
    Assert-True (-not [IO.File]::Exists($lockedStale)) 'Stop hook must prune expired stale ledger once unlocked.'
    Assert-True ([IO.File]::Exists($freshLedger)) 'Stop hook must preserve fresh ledger within TTL.'

    # 8. Sol-R2-2: Activity refresh via UserPromptSubmit / show / PreInvocation protects aged ledgers from TTL pruning,
    # and Stop never prunes the current session's own hash.
    $agedCodexSess = 'aged-active-codex'
    $agedCodexPath = Get-LedgerPathForSession -LedgerRoot $ttlRoot -SessionId $agedCodexSess
    $agedLedgerJson = ([ordered]@{
        schemaVersion = 1
        updatedAtUtc  = $veryOldTs
        items         = @(
            [ordered]@{
                id           = 'old-open'
                title        = 'Still open long-running task'
                status       = 'open'
                detail       = ''
                link         = ''
                updatedAtUtc = $veryOldTs
            }
        )
    } | ConvertTo-Json -Depth 4 -Compress)
    [IO.File]::WriteAllText($agedCodexPath, $agedLedgerJson, $utf8)
    [IO.File]::SetLastWriteTimeUtc($agedCodexPath, $veryOldDt)

    # Accessing via UserPromptSubmit refreshes LastWriteTimeUtc without mutating item updatedAtUtc.
    $agedPromptOut = Invoke-LedgerHook -InputText (([ordered]@{ hook_event_name = 'UserPromptSubmit'; session_id = $agedCodexSess } | ConvertTo-Json -Compress)) -LedgerRoot $ttlRoot -ExtraEnv @{ SESSION_LEDGER_TTL_DAYS = '14' }
    Assert-True ($agedPromptOut.Contains('[old-open] Still open long-running task (open)')) "UserPromptSubmit on aged ledger must inject reminder: $agedPromptOut"

    # Trigger TTL pruning from ANOTHER session -> must NOT prune $agedCodexPath because activity was refreshed.
    Assert-True ((Invoke-LedgerHook -InputText $stopPrunePayload -LedgerRoot $ttlRoot -ExtraEnv @{ SESSION_LEDGER_TTL_DAYS = '14' }) -eq '') 'Other session Stop prune should succeed.'
    Assert-True ([IO.File]::Exists($agedCodexPath)) 'Aged ledger accessed via UserPromptSubmit must NOT be pruned by TTL.'

    # Stop on $agedCodexSess must NOT prune it and MUST still fire the open Stop guard!
    $agedStopOut = Invoke-LedgerHook -InputText (([ordered]@{ hook_event_name = 'Stop'; session_id = $agedCodexSess; stop_hook_active = $false } | ConvertTo-Json -Compress)) -LedgerRoot $ttlRoot -ExtraEnv @{ SESSION_LEDGER_TTL_DAYS = '14' }
    Assert-True (-not [string]::IsNullOrWhiteSpace($agedStopOut)) 'Stop on refreshed aged ledger must still fire open Stop guard.'
    $agedStopJson = $agedStopOut | ConvertFrom-Json
    Assert-True ($agedStopJson.decision -ceq 'block' -and $agedStopJson.reason.Contains('[old-open]')) "Unexpected aged Stop block output: $agedStopOut"
    Assert-True ([IO.File]::Exists($agedCodexPath)) 'Aged ledger must survive Stop.'

    # Even WITHOUT prior prompt/show touch, Stop must NEVER prune its own session hash during that invocation.
    $selfOldSess = 'aged-self-stop-never-pruned'
    $selfOldPath = Get-LedgerPathForSession -LedgerRoot $ttlRoot -SessionId $selfOldSess
    [IO.File]::WriteAllText($selfOldPath, $agedLedgerJson, $utf8)
    [IO.File]::SetLastWriteTimeUtc($selfOldPath, $veryOldDt)
    $selfStopOut = Invoke-LedgerHook -InputText (([ordered]@{ hook_event_name = 'Stop'; session_id = $selfOldSess; stop_hook_active = $false } | ConvertTo-Json -Compress)) -LedgerRoot $ttlRoot -ExtraEnv @{ SESSION_LEDGER_TTL_DAYS = '14' }
    Assert-True (-not [string]::IsNullOrWhiteSpace($selfStopOut)) 'Stop must never prune its own session hash before checking open items.'
    Assert-True (($selfStopOut | ConvertFrom-Json).decision -ceq 'block') "Self aged Stop should block on open item: $selfStopOut"
    Assert-True ([IO.File]::Exists($selfOldPath)) 'Self aged ledger must still exist and have refreshed activity after Stop.'

    # Same activity refresh check for Antigravity PreInvocation -> other-session prune -> Antigravity Stop continue guard.
    $agedAgSess = 'aged-active-ag'
    $agedAgPath = Get-LedgerPathForSession -LedgerRoot $ttlRoot -SessionId $agedAgSess
    [IO.File]::WriteAllText($agedAgPath, $agedLedgerJson, $utf8)
    [IO.File]::SetLastWriteTimeUtc($agedAgPath, $veryOldDt)
    $agedAgPreOut = Invoke-LedgerHook -InputText (([ordered]@{ hookEventName = 'PreInvocation'; conversationId = $agedAgSess } | ConvertTo-Json -Compress)) -LedgerRoot $ttlRoot -ExtraEnv @{ SESSION_LEDGER_TTL_DAYS = '14' }
    Assert-True ($agedAgPreOut.Contains('[old-open] Still open long-running task (open)')) "PreInvocation on aged ledger must inject reminder: $agedAgPreOut"
    Assert-True ((Invoke-LedgerHook -InputText $stopPrunePayload -LedgerRoot $ttlRoot -ExtraEnv @{ SESSION_LEDGER_TTL_DAYS = '14' }) -eq '') 'Other session prune after PreInvocation should succeed.'
    Assert-True ([IO.File]::Exists($agedAgPath)) 'Aged Antigravity ledger accessed via PreInvocation must NOT be pruned.'
    $agedAgStopOut = Invoke-LedgerHook -InputText (([ordered]@{ hookEventName = 'Stop'; conversationId = $agedAgSess; continuationActive = $false; terminationReason = 'NO_TOOL_CALL' } | ConvertTo-Json -Compress)) -LedgerRoot $ttlRoot -ExtraEnv @{ SESSION_LEDGER_TTL_DAYS = '14' }
    Assert-True (($agedAgStopOut | ConvertFrom-Json).decision -ceq 'continue') "Aged Antigravity Stop must still emit decision=continue: $agedAgStopOut"

    # 9. Sol-R2-6 + Opus-R2-1: Antigravity turn reset on Stop, concurrent PreInvocation deduplication, and prune vs refresh lock safety.
    $sAgTurn = 'ag-turn-reset-session'
    $agTurnPre = ([ordered]@{ hookEventName = 'PreInvocation'; conversationId = $sAgTurn } | ConvertTo-Json -Compress)
    $agTurnStopFinish = ([ordered]@{ hookEventName = 'Stop'; conversationId = $sAgTurn; continuationActive = $false; terminationReason = 'NO_TOOL_CALL' } | ConvertTo-Json -Compress)
    $agTurnStopContActive = ([ordered]@{ hookEventName = 'Stop'; conversationId = $sAgTurn; continuationActive = $true; terminationReason = 'NO_TOOL_CALL' } | ConvertTo-Json -Compress)
    $agTurnReminderFile = Get-AgyReminderPathForSession -LedgerRoot $tempRoot -SessionId $sAgTurn

    # Turn 1 with waiting_external item: PreInvocation injects -> second PreInvocation silent -> Stop allows finish & resets -> next turn re-anchors.
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sAgTurn -Id 'ci-1' -Title 'Wait for CI' -Status 'waiting_external'
    $turn1Pre1 = Invoke-LedgerHook -InputText $agTurnPre -LedgerRoot $tempRoot
    Assert-True ($turn1Pre1.Contains('[ci-1] Wait for CI (waiting_external)')) "Turn 1 first PreInvocation must inject: $turn1Pre1"
    Assert-True ([IO.File]::Exists($agTurnReminderFile)) 'Turn 1 PreInvocation must create .agy-reminder.json.'
    Assert-True ((Invoke-LedgerHook -InputText $agTurnPre -LedgerRoot $tempRoot) -eq '') 'Turn 1 second unchanged PreInvocation must be silent.'
    Assert-True ((Invoke-LedgerHook -InputText $agTurnStopFinish -LedgerRoot $tempRoot) -eq '') 'Stop with no open items must allow turn to finish.'
    Assert-True (-not [IO.File]::Exists($agTurnReminderFile)) 'Antigravity Stop allowing turn finish must delete .agy-reminder.json.'
    $turn2Pre1 = Invoke-LedgerHook -InputText $agTurnPre -LedgerRoot $tempRoot
    Assert-True ($turn2Pre1.Contains('[ci-1] Wait for CI (waiting_external)')) "Next turn PreInvocation must re-anchor after Stop reset: $turn2Pre1"
    Assert-True ([IO.File]::Exists($agTurnReminderFile)) 'Next turn PreInvocation must recreate .agy-reminder.json.'

    # When Stop emits decision=continue (open item), reminder stays until Stop actually allows finish (continuationActive=true).
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sAgTurn -Id 'open-turn' -Title 'Finish edits' -Status 'open'
    $turn3Pre1 = Invoke-LedgerHook -InputText $agTurnPre -LedgerRoot $tempRoot
    Assert-True ($turn3Pre1.Contains('[open-turn] Finish edits (open)')) 'PreInvocation must emit updated reminder for open item.'
    $turn3StopContinue = Invoke-LedgerHook -InputText $agTurnStopFinish -LedgerRoot $tempRoot
    Assert-True (($turn3StopContinue | ConvertFrom-Json).decision -ceq 'continue') 'Stop with open item must emit decision=continue.'
    Assert-True ([IO.File]::Exists($agTurnReminderFile)) 'Stop returning decision=continue must preserve .agy-reminder.json during the continued turn.'
    Assert-True ((Invoke-LedgerHook -InputText $agTurnPre -LedgerRoot $tempRoot) -eq '') 'Continued-turn PreInvocation with unchanged ledger must remain silent.'
    Assert-True ((Invoke-LedgerHook -InputText $agTurnStopContActive -LedgerRoot $tempRoot) -eq '') 'Stop with continuationActive=true must allow turn finish.'
    Assert-True (-not [IO.File]::Exists($agTurnReminderFile)) 'Stop with continuationActive=true allowing turn finish must delete .agy-reminder.json.'
    $turn4Pre1 = Invoke-LedgerHook -InputText $agTurnPre -LedgerRoot $tempRoot
    Assert-True ($turn4Pre1.Contains('[open-turn] Finish edits (open)')) 'Next turn after continuationActive=true Stop must re-anchor.'

    # Overlapping concurrent PreInvocation processes: EXACTLY ONE emits the reminder (no duplicate).
    $sAgConcurrent = 'ag-concurrent-preinvocation'
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sAgConcurrent -Id 'c1' -Title 'Concurrent guard' -Status 'open'
    $concurrentPrePayload = ([ordered]@{ hookEventName = 'PreInvocation'; conversationId = $sAgConcurrent } | ConvertTo-Json -Compress)
    $preProcs = [Collections.Generic.List[Diagnostics.Process]]::new()
    for ($pIdx = 0; $pIdx -lt 3; $pIdx++) {
        $psi = [Diagnostics.ProcessStartInfo]::new($pwsh)
        $psi.UseShellExecute = $false
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.Environment['SESSION_LEDGER_ROOT'] = $tempRoot
        foreach ($arg in @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $hookPath, '-ManagedHookId', 'session-ledger-pre-invocation')) {
            $psi.ArgumentList.Add($arg)
        }
        $proc = [Diagnostics.Process]::Start($psi)
        $preProcs.Add($proc)
    }
    foreach ($proc in $preProcs) {
        $proc.StandardInput.Write($concurrentPrePayload)
        $proc.StandardInput.Close()
    }
    $emittedOutputs = [Collections.Generic.List[string]]::new()
    foreach ($proc in $preProcs) {
        $exited = $proc.WaitForExit(15000)
        $stdout = $proc.StandardOutput.ReadToEnd().Trim()
        $stderr = $proc.StandardError.ReadToEnd().Trim()
        Assert-True $exited 'Concurrent PreInvocation process timed out.'
        Assert-True ($proc.ExitCode -eq 0) "Concurrent PreInvocation failed (exit $($proc.ExitCode)): $stderr"
        if (-not [string]::IsNullOrWhiteSpace($stdout)) {
            $emittedOutputs.Add($stdout)
        }
        $proc.Dispose()
    }
    Assert-True ($emittedOutputs.Count -eq 1) "Exactly ONE concurrent PreInvocation process must emit a reminder; got $($emittedOutputs.Count)."
    Assert-True ($emittedOutputs[0].Contains('[c1] Concurrent guard (open)')) "Concurrent PreInvocation output mismatch: $($emittedOutputs[0])"

    # Prune racing a fresh marker refresh stays consistent under the lock.
    $raceRoot = Join-Path $tempRoot 'agy-prune-race'
    $null = [IO.Directory]::CreateDirectory($raceRoot)
    $sRace = 'ag-prune-vs-refresh'
    Invoke-LedgerSet -LedgerRoot $raceRoot -SessionId $sRace -Id 'r1' -Title 'Race item' -Status 'open'
    $raceReminderPath = Get-AgyReminderPathForSession -LedgerRoot $raceRoot -SessionId $sRace
    $racePrePayload = ([ordered]@{ hookEventName = 'PreInvocation'; conversationId = $sRace } | ConvertTo-Json -Compress)
    $raceOtherStop = ([ordered]@{ hook_event_name = 'Stop'; session_id = 'other-pruner'; stop_hook_active = $false } | ConvertTo-Json -Compress)

    for ($trial = 1; $trial -le 3; $trial++) {
        # Seed an expired stale-fingerprint .agy-reminder.json so PreInvocation refreshes it while Stop tries to prune it.
        [IO.File]::WriteAllText($raceReminderPath, (@{ fingerprint = "stale-$trial"; updatedAtUtc = $veryOldTs } | ConvertTo-Json -Compress), $utf8)
        [IO.File]::SetLastWriteTimeUtc($raceReminderPath, $veryOldDt)

        $psiPre = [Diagnostics.ProcessStartInfo]::new($pwsh)
        $psiPre.UseShellExecute = $false
        $psiPre.RedirectStandardInput = $true
        $psiPre.RedirectStandardOutput = $true
        $psiPre.RedirectStandardError = $true
        $psiPre.Environment['SESSION_LEDGER_ROOT'] = $raceRoot
        $psiPre.Environment['SESSION_LEDGER_TTL_DAYS'] = '14'
        foreach ($arg in @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $hookPath, '-ManagedHookId', 'session-ledger-pre-invocation')) {
            $psiPre.ArgumentList.Add($arg)
        }

        $psiPrune = [Diagnostics.ProcessStartInfo]::new($pwsh)
        $psiPrune.UseShellExecute = $false
        $psiPrune.RedirectStandardInput = $true
        $psiPrune.RedirectStandardOutput = $true
        $psiPrune.RedirectStandardError = $true
        $psiPrune.Environment['SESSION_LEDGER_ROOT'] = $raceRoot
        $psiPrune.Environment['SESSION_LEDGER_TTL_DAYS'] = '14'
        foreach ($arg in @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $hookPath, '-ManagedHookId', 'session-ledger-stop')) {
            $psiPrune.ArgumentList.Add($arg)
        }

        $pPre = [Diagnostics.Process]::Start($psiPre)
        $pPrune = [Diagnostics.Process]::Start($psiPrune)
        $pPre.StandardInput.Write($racePrePayload)
        $pPre.StandardInput.Close()
        $pPrune.StandardInput.Write($raceOtherStop)
        $pPrune.StandardInput.Close()

        Assert-True ($pPre.WaitForExit(15000)) "Race trial $trial PreInvocation timed out."
        Assert-True ($pPrune.WaitForExit(15000)) "Race trial $trial Stop pruner timed out."
        $preStdOut = $pPre.StandardOutput.ReadToEnd().Trim()
        Assert-True ($pPre.ExitCode -eq 0 -and $pPrune.ExitCode -eq 0) "Race trial $trial exited non-zero."
        $pPre.Dispose()
        $pPrune.Dispose()

        Assert-True ($preStdOut.Contains('[r1] Race item (open)')) "Race trial $trial PreInvocation did not emit reminder: $preStdOut"
        Assert-True ([IO.File]::Exists($raceReminderPath)) "Race trial $trial lost refreshed .agy-reminder.json to concurrent TTL pruner."
        $refreshedDoc = [IO.File]::ReadAllText($raceReminderPath, $utf8) | ConvertFrom-Json
        Assert-True ($refreshedDoc.fingerprint -cne "stale-$trial") "Race trial $trial left stale fingerprint in .agy-reminder.json."
    }

    # 13. Sol-R3-1: Stop guard evaluates last committed ledger snapshot even when session lock times out,
    # and a new Antigravity turn (lastUserInput change) still re-anchors even if a prior Stop timed out on lock.
    $lockContentionRoot = Join-Path $tempRoot 'lock-contention'
    $null = [IO.Directory]::CreateDirectory($lockContentionRoot)
    $contendCodexSess = 'contend-codex-stop'
    $contendCodexHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes($contendCodexSess))).ToLowerInvariant()
    $contendCodexLedger = Join-Path $lockContentionRoot "$contendCodexHash.ledger.json"
    $contendCodexLock = Join-Path $lockContentionRoot "$contendCodexHash.ledger.lock"
    $nowIso = [DateTime]::UtcNow.ToString('o')
    [IO.File]::WriteAllText($contendCodexLedger, (@{ schemaVersion = 1; updatedAtUtc = $nowIso; items = @(@{ id = 'open-1'; title = 'Must still block'; status = 'open'; detail = ''; link = ''; updatedAtUtc = $nowIso }) } | ConvertTo-Json -Depth 4 -Compress), $utf8)

    $heldCodexLock = [IO.File]::Open($contendCodexLock, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    try {
        $contendStopOut = Invoke-LedgerHook -InputText (@{ hook_event_name = 'Stop'; session_id = $contendCodexSess; stop_hook_active = $false } | ConvertTo-Json -Compress) -LedgerRoot $lockContentionRoot -ExtraEnv @{ SESSION_LEDGER_LOCK_TIMEOUT_MS = '100' }
        Assert-True (-not [string]::IsNullOrWhiteSpace($contendStopOut)) "Codex Stop bypassed guard under lock contention: $contendStopOut"
        $contendStopObj = $contendStopOut | ConvertFrom-Json
        Assert-True ($contendStopObj.decision -ceq 'block' -and $contendStopObj.reason.Contains('[open-1] Must still block')) "Codex Stop snapshot fallback returned unexpected payload: $contendStopOut"
    } finally {
        $heldCodexLock.Dispose()
        if ([IO.File]::Exists($contendCodexLock)) { [IO.File]::Delete($contendCodexLock) }
    }

    $contendAgySess = 'contend-agy-stop'
    $contendAgyHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes($contendAgySess))).ToLowerInvariant()
    $contendAgyLedger = Join-Path $lockContentionRoot "$contendAgyHash.ledger.json"
    $contendAgyLock = Join-Path $lockContentionRoot "$contendAgyHash.ledger.lock"
    $contendAgyReminder = Join-Path $lockContentionRoot "$contendAgyHash.agy-reminder.json"
    [IO.File]::WriteAllText($contendAgyLedger, (@{ schemaVersion = 1; updatedAtUtc = $nowIso; items = @(@{ id = 'ag-1'; title = 'Active work'; status = 'open'; detail = ''; link = ''; updatedAtUtc = $nowIso }) } | ConvertTo-Json -Depth 4 -Compress), $utf8)

    $turn1Pre = Invoke-LedgerHook -InputText (@{ hookEventName = 'PreInvocation'; conversationId = $contendAgySess; lastUserInput = 'Turn one prompt' } | ConvertTo-Json -Compress) -LedgerRoot $lockContentionRoot
    Assert-True ($turn1Pre.Contains('[ag-1] Active work (open)')) 'Turn 1 PreInvocation did not inject reminder.'
    $turn1PreDup = Invoke-LedgerHook -InputText (@{ hookEventName = 'PreInvocation'; conversationId = $contendAgySess; lastUserInput = 'Turn one prompt' } | ConvertTo-Json -Compress) -LedgerRoot $lockContentionRoot
    Assert-True ([string]::IsNullOrWhiteSpace($turn1PreDup)) 'Repeated PreInvocation in Turn 1 should stay deduplicated.'

    $heldAgyLock = [IO.File]::Open($contendAgyLock, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    try {
        $contendAgyStop = Invoke-LedgerHook -InputText (@{ hookEventName = 'Stop'; conversationId = $contendAgySess; continuationActive = $false; terminationReason = 'NO_TOOL_CALL' } | ConvertTo-Json -Compress) -LedgerRoot $lockContentionRoot -ExtraEnv @{ SESSION_LEDGER_LOCK_TIMEOUT_MS = '100' }
        Assert-True (-not [string]::IsNullOrWhiteSpace($contendAgyStop)) 'Antigravity Stop bypassed continue guard under lock contention.'
        $contendAgyStopObj = $contendAgyStop | ConvertFrom-Json
        Assert-True ($contendAgyStopObj.decision -ceq 'continue') "Antigravity Stop snapshot fallback returned unexpected decision: $contendAgyStop"
        Assert-True ([IO.File]::Exists($contendAgyReminder)) 'Antigravity Stop must not delete reminder marker outside the lock.'
    } finally {
        $heldAgyLock.Dispose()
        if ([IO.File]::Exists($contendAgyLock)) { [IO.File]::Delete($contendAgyLock) }
    }

    # Even though reminder marker stayed on disk after locked Stop, a new turn (new lastUserInput) re-anchors cleanly.
    $turn2Pre = Invoke-LedgerHook -InputText (@{ hookEventName = 'PreInvocation'; conversationId = $contendAgySess; lastUserInput = 'Turn two prompt' } | ConvertTo-Json -Compress) -LedgerRoot $lockContentionRoot
    Assert-True ($turn2Pre.Contains('[ag-1] Active work (open)')) 'Turn 2 PreInvocation failed to recover and re-anchor after missed Stop marker reset.'
} finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

[pscustomobject]@{ result = 'passed'; assertions = $assertionCount } | ConvertTo-Json
