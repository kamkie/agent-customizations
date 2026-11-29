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
        [Parameter(Mandatory)][string]$Status
    )

    $savedRoot = $env:SESSION_LEDGER_ROOT
    $env:SESSION_LEDGER_ROOT = $LedgerRoot
    try {
        $null = & $pwsh -NoProfile -ExecutionPolicy Bypass -File $cliPath set -SessionId $SessionId -Id $Id -Title $Title -Status $Status
        Assert-True ($LASTEXITCODE -eq 0) "CLI set failed for $SessionId/$Id"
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

    # 6. Codex/Claude SessionEnd: retains active items across resume, deletes only when all done/parked or reason=='clear' (Opus-2 + Sol-1).
    foreach ($activeStatus in @('open', 'waiting_external', 'blocked_on_user')) {
        $sessKeep = "sess-retain-$activeStatus"
        Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sessKeep -Id 'k1' -Title "Active $activeStatus" -Status $activeStatus
        $keepFile = Get-LedgerPathForSession -LedgerRoot $tempRoot -SessionId $sessKeep
        $endKeep = ([ordered]@{ hook_event_name = 'SessionEnd'; session_id = $sessKeep; reason = 'prompt_input_exit' } | ConvertTo-Json -Compress)
        Assert-True ((Invoke-LedgerHook -InputText $endKeep -LedgerRoot $tempRoot) -eq '') "SessionEnd must emit empty stdout for $activeStatus."
        Assert-True ([IO.File]::Exists($keepFile)) "SessionEnd must RETAIN ledger with $activeStatus item so resume keeps it."
    }

    # SessionEnd deletes ledger when all items are done or parked.
    $sessDoneParked = 'sess-all-done-parked'
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sessDoneParked -Id 'd1' -Title 'Done task' -Status 'done'
    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sessDoneParked -Id 'p1' -Title 'Parked task' -Status 'parked'
    $doneParkedFile = Get-LedgerPathForSession -LedgerRoot $tempRoot -SessionId $sessDoneParked
    Assert-True ([IO.File]::Exists($doneParkedFile)) 'Done/parked ledger should exist before SessionEnd.'
    $endDoneParked = ([ordered]@{ hook_event_name = 'SessionEnd'; session_id = $sessDoneParked } | ConvertTo-Json -Compress)
    Assert-True ((Invoke-LedgerHook -InputText $endDoneParked -LedgerRoot $tempRoot) -eq '') 'SessionEnd must emit empty stdout.'
    Assert-True (-not [IO.File]::Exists($doneParkedFile)) 'SessionEnd must DELETE ledger when only done/parked items remain.'

    # SessionEnd with reason=='clear' deletes ledger EVEN WHEN open items exist.
    $codexFile = Get-LedgerPathForSession -LedgerRoot $tempRoot -SessionId $sCodex
    Assert-True ([IO.File]::Exists($codexFile)) 'Codex active ledger should exist before SessionEnd clear.'
    $endClear = ([ordered]@{ hook_event_name = 'SessionEnd'; session_id = $sCodex; reason = 'clear' } | ConvertTo-Json -Compress)
    Assert-True ((Invoke-LedgerHook -InputText $endClear -LedgerRoot $tempRoot) -eq '') 'SessionEnd clear must emit empty stdout.'
    Assert-True (-not [IO.File]::Exists($codexFile)) 'SessionEnd with reason=clear must delete ledger even with active items.'
    Assert-True ((Invoke-LedgerHook -InputText $endClear -LedgerRoot $tempRoot) -eq '') 'SessionEnd on already-absent ledger must succeed silently.'

    # 7. TTL expiry pruning during SessionEnd and Stop (Opus-7).
    $ttlRoot = Join-Path $tempRoot 'ttl-hook-prune'
    $null = [IO.Directory]::CreateDirectory($ttlRoot)
    $oldTs = [DateTimeOffset]::UtcNow.AddDays(-20).ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [Globalization.CultureInfo]::InvariantCulture)
    $freshTs = [DateTimeOffset]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [Globalization.CultureInfo]::InvariantCulture)

    $staleByJson = Join-Path $ttlRoot '1111111111111111111111111111111111111111111111111111111111111111.ledger.json'
    $staleByMtime = Join-Path $ttlRoot '2222222222222222222222222222222222222222222222222222222222222222.ledger.json'
    $staleAgy = Join-Path $ttlRoot '3333333333333333333333333333333333333333333333333333333333333333.agy-reminder.json'
    $freshLedger = Join-Path $ttlRoot '4444444444444444444444444444444444444444444444444444444444444444.ledger.json'
    $lockedHash = '5555555555555555555555555555555555555555555555555555555555555555'
    $lockedStale = Join-Path $ttlRoot "$lockedHash.ledger.json"
    $lockedStaleLock = Join-Path $ttlRoot "$lockedHash.ledger.lock"

    [IO.File]::WriteAllText($staleByJson, (@{ schemaVersion = 1; updatedAtUtc = $oldTs; items = @() } | ConvertTo-Json -Compress), $utf8)
    [IO.File]::WriteAllText($staleByMtime, '{corrupt-no-timestamp', $utf8)
    [IO.File]::SetLastWriteTimeUtc($staleByMtime, [DateTime]::UtcNow.AddDays(-20))
    [IO.File]::WriteAllText($staleAgy, (@{ fingerprint = 'stale'; updatedAtUtc = $oldTs } | ConvertTo-Json -Compress), $utf8)
    [IO.File]::WriteAllText($freshLedger, (@{ schemaVersion = 1; updatedAtUtc = $freshTs; items = @() } | ConvertTo-Json -Compress), $utf8)
    [IO.File]::WriteAllText($lockedStale, (@{ schemaVersion = 1; updatedAtUtc = $oldTs; items = @() } | ConvertTo-Json -Compress), $utf8)

    $heldLock = [IO.File]::Open($lockedStaleLock, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    try {
        $endPrunePayload = ([ordered]@{ hook_event_name = 'SessionEnd'; session_id = 'prune-trigger' } | ConvertTo-Json -Compress)
        $pruneOut = Invoke-LedgerHook -InputText $endPrunePayload -LedgerRoot $ttlRoot -ExtraEnv @{ SESSION_LEDGER_TTL_DAYS = '14' }
        Assert-True ($pruneOut -eq '') 'SessionEnd with TTL pruning must emit empty stdout.'
    } finally {
        $heldLock.Dispose()
        if ([IO.File]::Exists($lockedStaleLock)) { [IO.File]::Delete($lockedStaleLock) }
    }

    Assert-True (-not [IO.File]::Exists($staleByJson)) 'SessionEnd must prune expired .ledger.json (updatedAtUtc).'
    Assert-True (-not [IO.File]::Exists($staleByMtime)) 'SessionEnd must prune expired .ledger.json (LastWriteTimeUtc fallback).'
    Assert-True (-not [IO.File]::Exists($staleAgy)) 'SessionEnd must prune expired .agy-reminder.json.'
    Assert-True ([IO.File]::Exists($freshLedger)) 'SessionEnd must keep fresh .ledger.json within TTL.'
    Assert-True ([IO.File]::Exists($lockedStale)) 'SessionEnd must skip locked expired .ledger.json safely.'

    # Stop hook also runs TTL pruning (now that lock is released, $lockedStale is pruned on Stop).
    $stopPrunePayload = ([ordered]@{ hook_event_name = 'Stop'; session_id = 'stop-prune-trigger'; stop_hook_active = $false } | ConvertTo-Json -Compress)
    Assert-True ((Invoke-LedgerHook -InputText $stopPrunePayload -LedgerRoot $ttlRoot -ExtraEnv @{ SESSION_LEDGER_TTL_DAYS = '14' }) -eq '') 'Stop pruning must pass silently when no open items exist.'
    Assert-True (-not [IO.File]::Exists($lockedStale)) 'Stop hook must prune expired stale ledger once unlocked.'
    Assert-True ([IO.File]::Exists($freshLedger)) 'Stop hook must preserve fresh ledger within TTL.'
} finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

[pscustomobject]@{ result = 'passed'; assertions = $assertionCount } | ConvertTo-Json
