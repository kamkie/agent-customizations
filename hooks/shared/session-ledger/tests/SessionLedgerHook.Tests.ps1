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
        [Parameter(Mandatory)][string]$LedgerRoot
    )

    $savedRoot = $env:SESSION_LEDGER_ROOT
    $env:SESSION_LEDGER_ROOT = $LedgerRoot
    try {
        $output = ($InputText | & $pwsh -NoProfile -ExecutionPolicy Bypass -File $hookPath -ManagedHookId session-ledger-test 2>&1 | Out-String).Trim()
        Assert-True ($LASTEXITCODE -eq 0) "Hook must always exit 0: $InputText"
        return $output
    } finally {
        $env:SESSION_LEDGER_ROOT = $savedRoot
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

function Get-LedgerPathForSession {
    param([string]$LedgerRoot, [string]$SessionId)
    $hex = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes($SessionId))).ToLowerInvariant()
    Join-Path $LedgerRoot "$hex.ledger.json"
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

    # 3. Antigravity PreInvocation reminder format.
    $sAg = 'ag-conv-101'
    $preInvPayload = ([ordered]@{ hookEventName = 'PreInvocation'; conversationId = $sAg } | ConvertTo-Json -Compress)
    Assert-True ((Invoke-LedgerHook -InputText $preInvPayload -LedgerRoot $tempRoot) -eq '') 'Absent ledger must emit nothing on PreInvocation.'

    Invoke-LedgerSet -LedgerRoot $tempRoot -SessionId $sAg -Id 'ag-open' -Title 'Verify schema' -Status 'open'
    $preOut = Invoke-LedgerHook -InputText $preInvPayload -LedgerRoot $tempRoot
    Assert-True (-not [string]::IsNullOrWhiteSpace($preOut)) 'Active items must emit reminder on PreInvocation.'
    $preJson = $preOut | ConvertFrom-Json
    Assert-True (@($preJson.injectSteps).Count -eq 1) 'Antigravity PreInvocation must emit 1 injectSteps entry.'
    $agMsg = [string]$preJson.injectSteps[0].systemMessage.systemMessage
    Assert-True ($agMsg.Contains('[ag-open] Verify schema (open)')) "Antigravity reminder missing item: $agMsg"
    Assert-True (@($agMsg -split "`n").Count -eq 2) "Antigravity reminder should be 2 lines: $agMsg"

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

    # 6. Codex/Claude SessionEnd deletes ledger file silently.
    $codexFile = Get-LedgerPathForSession -LedgerRoot $tempRoot -SessionId $sCodex
    Assert-True ([IO.File]::Exists($codexFile)) 'Codex ledger file should exist before SessionEnd.'
    $sessionEnd = ([ordered]@{ hook_event_name = 'SessionEnd'; session_id = $sCodex } | ConvertTo-Json -Compress)
    $endOut = Invoke-LedgerHook -InputText $sessionEnd -LedgerRoot $tempRoot
    Assert-True ($endOut -eq '') 'SessionEnd must emit empty stdout.'
    Assert-True (-not [IO.File]::Exists($codexFile)) 'SessionEnd must delete the session ledger file.'
    Assert-True ((Invoke-LedgerHook -InputText $sessionEnd -LedgerRoot $tempRoot) -eq '') 'SessionEnd on already-absent ledger must succeed silently.'
} finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

[pscustomobject]@{ result = 'passed'; assertions = $assertionCount } | ConvertTo-Json
