[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$scriptPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/Invoke-SessionLedger.ps1'
$pwsh = (Get-Command pwsh -ErrorAction Stop).Source
$utf8 = [Text.UTF8Encoding]::new($false)
$assertionCount = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "Assertion failed: $Message" }
    $script:assertionCount++
}

function Invoke-LedgerCli {
    param(
        [string[]]$Arguments,
        [hashtable]$EnvironmentOverrides = @{}
    )

    $saved = @{}
    $managedVars = @('SESSION_LEDGER_ROOT', 'CODEX_THREAD_ID', 'CLAUDE_CODE_SESSION_ID', 'ANTIGRAVITY_CONVERSATION_ID')
    foreach ($var in $managedVars) {
        $saved[$var] = [Environment]::GetEnvironmentVariable($var)
        if ($EnvironmentOverrides.ContainsKey($var)) {
            [Environment]::SetEnvironmentVariable($var, $EnvironmentOverrides[$var])
        } elseif ($var -ne 'SESSION_LEDGER_ROOT') {
            [Environment]::SetEnvironmentVariable($var, $null)
        }
    }
    try {
        $output = (& $pwsh -NoProfile -ExecutionPolicy Bypass -File $scriptPath @Arguments 2>&1 | Out-String).Trim()
        return [pscustomobject]@{
            ExitCode = $LASTEXITCODE
            Output   = $output
        }
    } finally {
        foreach ($var in $managedVars) {
            [Environment]::SetEnvironmentVariable($var, $saved[$var])
        }
    }
}

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("session-ledger-tests-" + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($tempRoot)

try {
    $envBase = @{ SESSION_LEDGER_ROOT = $tempRoot }

    # 1. Missing session ID fails with non-zero exit and clear message.
    $missing = Invoke-LedgerCli -Arguments @('show') -EnvironmentOverrides $envBase
    Assert-True ($missing.ExitCode -ne 0) 'Missing session ID must exit non-zero.'
    Assert-True ($missing.Output -match 'Session ID is required') "Missing session ID message unclear: $($missing.Output)"

    # 2. Absent ledger show and show -Compact.
    $emptyShow = Invoke-LedgerCli -Arguments @('show', '-SessionId', 'sess-alpha') -EnvironmentOverrides $envBase
    Assert-True ($emptyShow.ExitCode -eq 0) "show on absent ledger must exit 0: $($emptyShow.Output)"
    $emptyParsed = $emptyShow.Output | ConvertFrom-Json -NoEnumerate
    Assert-True ($emptyParsed.schemaVersion -eq 1) 'Empty ledger schemaVersion must be 1.'
    Assert-True (@($emptyParsed.items).Count -eq 0) 'Empty ledger items must be empty.'

    $emptyCompact = Invoke-LedgerCli -Arguments @('show', '-SessionId', 'sess-alpha', '-Compact') -EnvironmentOverrides $envBase
    Assert-True ($emptyCompact.ExitCode -eq 0) 'show -Compact on absent ledger must exit 0.'
    Assert-True ($emptyCompact.Output -ceq 'nothing') "show -Compact on absent ledger must print 'nothing': $($emptyCompact.Output)"

    # 3. Path traversal safety + exact SHA-256 hex filename + UTF-8 no BOM + no stray .tmp files.
    $trickySession = '../../evil/..\session-id'
    $expectedHex = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes($trickySession))).ToLowerInvariant()
    $expectedPath = Join-Path $tempRoot "$expectedHex.ledger.json"

    $set1 = Invoke-LedgerCli -Arguments @(
        'set', '-SessionId', $trickySession,
        '-Id', 'item-1', '-Title', 'First task', '-Status', 'open',
        '-Detail', 'Initial detail', '-Link', 'https://example.com/pr/1'
    ) -EnvironmentOverrides $envBase
    Assert-True ($set1.ExitCode -eq 0) "set item-1 failed: $($set1.Output)"
    Assert-True ([IO.File]::Exists($expectedPath)) "Ledger file must be at hashed path inside root: $expectedPath"

    $rawBytes = [IO.File]::ReadAllBytes($expectedPath)
    Assert-True (-not ($rawBytes.Length -ge 3 -and $rawBytes[0] -eq 0xEF -and $rawBytes[1] -eq 0xBB -and $rawBytes[2] -eq 0xBF)) 'Ledger file must be UTF-8 without BOM.'
    $tmpFiles = @(Get-ChildItem -LiteralPath $tempRoot -Filter '*.tmp')
    Assert-True ($tmpFiles.Count -eq 0) 'Atomic write must leave no temporary files behind.'

    $rawText = [IO.File]::ReadAllText($expectedPath, $utf8)
    Assert-True ($rawText -match '"items"\s*:\s*\[') 'items must serialize as a JSON array even for a single item.'
    $parsed1 = $set1.Output | ConvertFrom-Json -NoEnumerate
    Assert-True ($parsed1.schemaVersion -eq 1) 'schemaVersion must be 1.'
    Assert-True (-not [string]::IsNullOrWhiteSpace($parsed1.updatedAtUtc)) 'Ledger updatedAtUtc must be populated.'
    Assert-True ($parsed1.items.Count -eq 1) 'Ledger must contain 1 item.'
    Assert-True ($parsed1.items[0].id -ceq 'item-1') 'Item id mismatch.'
    Assert-True ($parsed1.items[0].title -ceq 'First task') 'Item title mismatch.'
    Assert-True ($parsed1.items[0].status -ceq 'open') 'Item status mismatch.'
    Assert-True ($parsed1.items[0].detail -ceq 'Initial detail') 'Item detail mismatch.'
    Assert-True ($parsed1.items[0].link -ceq 'https://example.com/pr/1') 'Item link mismatch.'

    # 4. Upsert preserves order, preserves omitted detail/link, and allows explicit overwrite/clear.
    $null = Invoke-LedgerCli -Arguments @('set', '-SessionId', $trickySession, '-Id', 'item-2', '-Title', 'Second task', '-Status', 'waiting_external', '-Detail', 'CI running') -EnvironmentOverrides $envBase
    $null = Invoke-LedgerCli -Arguments @('set', '-SessionId', $trickySession, '-Id', 'item-3', '-Title', 'Third task', '-Status', 'blocked_on_user') -EnvironmentOverrides $envBase
    $upsert = Invoke-LedgerCli -Arguments @('set', '-SessionId', $trickySession, '-Id', 'item-1', '-Title', 'First task updated', '-Status', 'parked') -EnvironmentOverrides $envBase
    Assert-True ($upsert.ExitCode -eq 0) "Upsert failed: $($upsert.Output)"
    $parsedUpsert = $upsert.Output | ConvertFrom-Json -NoEnumerate
    Assert-True (($parsedUpsert.items | ForEach-Object { $_.id }) -join ',' -ceq 'item-1,item-2,item-3') 'Upsert must preserve existing item order.'
    Assert-True ($parsedUpsert.items[0].title -ceq 'First task updated') 'Upsert must update title.'
    Assert-True ($parsedUpsert.items[0].status -ceq 'parked') 'Upsert must update status.'
    Assert-True ($parsedUpsert.items[0].detail -ceq 'Initial detail') 'Upsert without -Detail must preserve existing detail.'
    Assert-True ($parsedUpsert.items[0].link -ceq 'https://example.com/pr/1') 'Upsert without -Link must preserve existing link.'

    $clearDetail = Invoke-LedgerCli -Arguments @('set', '-SessionId', $trickySession, '-Id', 'item-1', '-Title', 'First task updated', '-Status', 'done', '-Detail', '', '-Link', '') -EnvironmentOverrides $envBase
    $parsedClearDetail = $clearDetail.Output | ConvertFrom-Json -NoEnumerate
    Assert-True ($parsedClearDetail.items[0].detail -ceq '') 'Explicit empty -Detail must clear detail.'
    Assert-True ($parsedClearDetail.items[0].link -ceq '') 'Explicit empty -Link must clear link.'

    # 5. show -Compact excludes done items and formats remaining items cleanly.
    $compact = Invoke-LedgerCli -Arguments @('show', '-SessionId', $trickySession, '-Compact') -EnvironmentOverrides $envBase
    Assert-True ($compact.ExitCode -eq 0) 'show -Compact must exit 0.'
    Assert-True ($compact.Output -ceq '[item-2] Second task (waiting_external); [item-3] Third task (blocked_on_user)') "Unexpected compact output: $($compact.Output)"

    # When all items are done, show -Compact prints 'nothing'.
    $null = Invoke-LedgerCli -Arguments @('set', '-SessionId', $trickySession, '-Id', 'item-2', '-Title', 'Second task', '-Status', 'done') -EnvironmentOverrides $envBase
    $null = Invoke-LedgerCli -Arguments @('set', '-SessionId', $trickySession, '-Id', 'item-3', '-Title', 'Third task', '-Status', 'done') -EnvironmentOverrides $envBase
    $allDoneCompact = Invoke-LedgerCli -Arguments @('show', '-SessionId', $trickySession, '-Compact') -EnvironmentOverrides $envBase
    Assert-True ($allDoneCompact.Output -ceq 'nothing') "All-done show -Compact must print 'nothing': $($allDoneCompact.Output)"

    # 6. remove deletes matching item, keeps file while items remain, deletes file when empty.
    $remUnknown = Invoke-LedgerCli -Arguments @('remove', '-SessionId', $trickySession, '-Id', 'does-not-exist') -EnvironmentOverrides $envBase
    Assert-True ($remUnknown.ExitCode -eq 0) 'Removing unknown id should succeed idempotently.'
    Assert-True (($remUnknown.Output | ConvertFrom-Json -NoEnumerate).items.Count -eq 3) 'Removing unknown id must keep existing items.'

    $rem1 = Invoke-LedgerCli -Arguments @('remove', '-SessionId', $trickySession, '-Id', 'item-2') -EnvironmentOverrides $envBase
    Assert-True ($rem1.ExitCode -eq 0) 'remove item-2 failed.'
    Assert-True (($rem1.Output | ConvertFrom-Json -NoEnumerate).items.Count -eq 2) 'Should have 2 items remaining.'
    Assert-True ([IO.File]::Exists($expectedPath)) 'Ledger file must remain while items exist.'

    $null = Invoke-LedgerCli -Arguments @('remove', '-SessionId', $trickySession, '-Id', 'item-1') -EnvironmentOverrides $envBase
    $remLast = Invoke-LedgerCli -Arguments @('remove', '-SessionId', $trickySession, '-Id', 'item-3') -EnvironmentOverrides $envBase
    Assert-True ($remLast.ExitCode -eq 0) 'remove last item failed.'
    Assert-True ((@($remLast.Output | ConvertFrom-Json -NoEnumerate).items).Count -eq 0) 'Removing last item must return empty items array.'
    Assert-True (-not [IO.File]::Exists($expectedPath)) 'Removing last item must delete ledger file.'

    # 7. clear deletes ledger file and prints {"cleared":true} even when already absent.
    $null = Invoke-LedgerCli -Arguments @('set', '-SessionId', 'sess-clear', '-Id', 'a', '-Title', 'Temp item', '-Status', 'open') -EnvironmentOverrides $envBase
    $clear1 = Invoke-LedgerCli -Arguments @('clear', '-SessionId', 'sess-clear') -EnvironmentOverrides $envBase
    Assert-True ($clear1.ExitCode -eq 0) 'clear must exit 0.'
    Assert-True ($clear1.Output -ceq '{"cleared":true}') "clear output mismatch: $($clear1.Output)"
    $clear2 = Invoke-LedgerCli -Arguments @('clear', '-SessionId', 'sess-clear') -EnvironmentOverrides $envBase
    Assert-True ($clear2.ExitCode -eq 0 -and $clear2.Output -ceq '{"cleared":true}') 'clear on absent ledger must still succeed.'

    # 8. Session ID auto-detection from env vars + explicit -SessionId override.
    foreach ($varName in @('CODEX_THREAD_ID', 'CLAUDE_CODE_SESSION_ID', 'ANTIGRAVITY_CONVERSATION_ID')) {
        $envWithVar = @{ SESSION_LEDGER_ROOT = $tempRoot; $varName = "auto-$varName" }
        $rSet = Invoke-LedgerCli -Arguments @('set', '-Id', 'env-item', '-Title', "From $varName", '-Status', 'open') -EnvironmentOverrides $envWithVar
        Assert-True ($rSet.ExitCode -eq 0) "Auto-detection failed for ${varName}: $($rSet.Output)"
        $rShow = Invoke-LedgerCli -Arguments @('show', '-Compact') -EnvironmentOverrides $envWithVar
        Assert-True ($rShow.Output -ceq "[env-item] From $varName (open)") "Compact show failed for ${varName}: $($rShow.Output)"
    }
    $envOverride = @{ SESSION_LEDGER_ROOT = $tempRoot; CODEX_THREAD_ID = 'auto-CODEX_THREAD_ID' }
    $rOverride = Invoke-LedgerCli -Arguments @('show', '-SessionId', 'explicit-other', '-Compact') -EnvironmentOverrides $envOverride
    Assert-True ($rOverride.Output -ceq 'nothing') 'Explicit -SessionId must override environment variables.'

    # 9. Input validation errors.
    $invalidCases = @(
        @('set', '-SessionId', 'val', '-Id', '-bad-start', '-Title', 'X', '-Status', 'open'),
        @('set', '-SessionId', 'val', '-Id', 'bad/slash', '-Title', 'X', '-Status', 'open'),
        @('set', '-SessionId', 'val', '-Id', ('a' * 65), '-Title', 'X', '-Status', 'open'),
        @('set', '-SessionId', 'val', '-Id', 'ok-id', '-Title', '   ', '-Status', 'open'),
        @('set', '-SessionId', 'val', '-Id', 'ok-id', '-Title', 'Valid title'),
        @('set', '-SessionId', 'val', '-Id', 'ok-id', '-Title', 'Valid title', '-Status', 'unknown_status'),
        @('remove', '-SessionId', 'val', '-Id', '../bad'),
        @('clear', '-SessionId', 'val', '-Compact')
    )
    foreach ($argsCase in $invalidCases) {
        $res = Invoke-LedgerCli -Arguments $argsCase -EnvironmentOverrides $envBase
        Assert-True ($res.ExitCode -ne 0) "Invalid invocation must fail: $($argsCase -join ' ')"
    }

    # 10. Corrupt ledger file fails cleanly on show and resets cleanly on clear.
    $corruptHex = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes('sess-corrupt'))).ToLowerInvariant()
    $corruptPath = Join-Path $tempRoot "$corruptHex.ledger.json"
    [IO.File]::WriteAllText($corruptPath, '{not-valid-json', $utf8)
    $corruptShow = Invoke-LedgerCli -Arguments @('show', '-SessionId', 'sess-corrupt') -EnvironmentOverrides $envBase
    Assert-True ($corruptShow.ExitCode -ne 0) 'show on corrupt ledger must exit non-zero.'
    $corruptClear = Invoke-LedgerCli -Arguments @('clear', '-SessionId', 'sess-corrupt') -EnvironmentOverrides $envBase
    Assert-True ($corruptClear.ExitCode -eq 0 -and -not [IO.File]::Exists($corruptPath)) 'clear must remove corrupt ledger file.'
} finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

[pscustomobject]@{ result = 'passed'; assertions = $assertionCount } | ConvertTo-Json
