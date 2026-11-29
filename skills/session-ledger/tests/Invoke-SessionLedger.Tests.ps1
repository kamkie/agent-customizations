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
        [hashtable]$EnvironmentOverrides = @{},
        [string]$TargetScriptPath = $scriptPath
    )

    $saved = @{}
    $managedVars = @(
        'SESSION_LEDGER_ROOT',
        'SESSION_LEDGER_TTL_DAYS',
        'CODEX_THREAD_ID',
        'CLAUDE_CODE_SESSION_ID',
        'ANTIGRAVITY_CONVERSATION_ID',
        'CODEX_HOME',
        'CLAUDE_CONFIG_DIR',
        'ANTIGRAVITY_CONFIG_DIR'
    )
    foreach ($var in $managedVars) {
        $saved[$var] = [Environment]::GetEnvironmentVariable($var)
        if ($EnvironmentOverrides.ContainsKey($var)) {
            [Environment]::SetEnvironmentVariable($var, $EnvironmentOverrides[$var])
        } elseif ($var -ne 'SESSION_LEDGER_ROOT') {
            [Environment]::SetEnvironmentVariable($var, $null)
        }
    }
    try {
        $output = (& $pwsh -NoProfile -ExecutionPolicy Bypass -File $TargetScriptPath @Arguments 2>&1 | Out-String).Trim()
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

    # 3. Path traversal safety + exact SHA-256 hex filename + UTF-8 no BOM + no stray .tmp/.lock files.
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
    $lockFiles = @(Get-ChildItem -LiteralPath $tempRoot -Filter '*.ledger.lock')
    Assert-True ($lockFiles.Count -eq 0) 'Session lock must be cleaned up after write.'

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

    # 5. show -Compact prints ONLY active items (open, waiting_external, blocked_on_user); -IncludeParked includes parked.
    $compactWithoutParked = Invoke-LedgerCli -Arguments @('show', '-SessionId', $trickySession, '-Compact') -EnvironmentOverrides $envBase
    Assert-True ($compactWithoutParked.ExitCode -eq 0) 'show -Compact must exit 0.'
    Assert-True ($compactWithoutParked.Output -ceq '[item-2] Second task (waiting_external); [item-3] Third task (blocked_on_user)') "show -Compact must exclude parked items: $($compactWithoutParked.Output)"

    $compactWithParked = Invoke-LedgerCli -Arguments @('show', '-SessionId', $trickySession, '-Compact', '-IncludeParked') -EnvironmentOverrides $envBase
    Assert-True ($compactWithParked.ExitCode -eq 0) 'show -Compact -IncludeParked must exit 0.'
    Assert-True ($compactWithParked.Output -ceq '[item-1] First task updated (parked); [item-2] Second task (waiting_external); [item-3] Third task (blocked_on_user)') "show -Compact -IncludeParked must include parked items: $($compactWithParked.Output)"

    # Explicit empty detail/link clearing + done status.
    $null = Invoke-LedgerCli -Arguments @('set', '-SessionId', $trickySession, '-Id', 'item-2', '-Title', 'Second task', '-Status', 'done') -EnvironmentOverrides $envBase
    $null = Invoke-LedgerCli -Arguments @('set', '-SessionId', $trickySession, '-Id', 'item-3', '-Title', 'Third task', '-Status', 'done') -EnvironmentOverrides $envBase

    # When only parked/done items remain: show -Compact prints 'nothing', while -IncludeParked shows parked.
    $onlyParkedCompact = Invoke-LedgerCli -Arguments @('show', '-SessionId', $trickySession, '-Compact') -EnvironmentOverrides $envBase
    Assert-True ($onlyParkedCompact.Output -ceq 'nothing') "Only parked/done show -Compact must print 'nothing': $($onlyParkedCompact.Output)"
    $onlyParkedIncluded = Invoke-LedgerCli -Arguments @('show', '-SessionId', $trickySession, '-Compact', '-IncludeParked') -EnvironmentOverrides $envBase
    Assert-True ($onlyParkedIncluded.Output -ceq '[item-1] First task updated (parked)') "Only parked/done show -Compact -IncludeParked must show parked item: $($onlyParkedIncluded.Output)"

    $clearDetail = Invoke-LedgerCli -Arguments @('set', '-SessionId', $trickySession, '-Id', 'item-1', '-Title', 'First task updated', '-Status', 'done', '-Detail', '', '-Link', '') -EnvironmentOverrides $envBase
    $parsedClearDetail = $clearDetail.Output | ConvertFrom-Json -NoEnumerate
    Assert-True ($parsedClearDetail.items[0].detail -ceq '') 'Explicit empty -Detail must clear detail.'
    Assert-True ($parsedClearDetail.items[0].link -ceq '') 'Explicit empty -Link must clear link.'

    $allDoneCompact = Invoke-LedgerCli -Arguments @('show', '-SessionId', $trickySession, '-Compact') -EnvironmentOverrides $envBase
    Assert-True ($allDoneCompact.Output -ceq 'nothing') "All-done show -Compact must print 'nothing': $($allDoneCompact.Output)"
    $allDoneWithParked = Invoke-LedgerCli -Arguments @('show', '-SessionId', $trickySession, '-Compact', '-IncludeParked') -EnvironmentOverrides $envBase
    Assert-True ($allDoneWithParked.Output -ceq 'nothing') "All-done show -Compact -IncludeParked must print 'nothing': $($allDoneWithParked.Output)"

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

    # 8. Session ID auto-detection: single env var outside installed home, ambiguity failure, and installed-home isolation (Opus-1).
    foreach ($varName in @('CODEX_THREAD_ID', 'CLAUDE_CODE_SESSION_ID', 'ANTIGRAVITY_CONVERSATION_ID')) {
        $envWithVar = @{ SESSION_LEDGER_ROOT = $tempRoot; $varName = "auto-$varName" }
        $rSet = Invoke-LedgerCli -Arguments @('set', '-Id', 'env-item', '-Title', "From $varName", '-Status', 'open') -EnvironmentOverrides $envWithVar
        Assert-True ($rSet.ExitCode -eq 0) "Auto-detection failed for ${varName}: $($rSet.Output)"
        $rShow = Invoke-LedgerCli -Arguments @('show', '-Compact') -EnvironmentOverrides $envWithVar
        Assert-True ($rShow.Output -ceq "[env-item] From $varName (open)") "Compact show failed for ${varName}: $($rShow.Output)"
    }

    # Explicit -SessionId overrides environment variables even when multiple are set.
    $envBoth = @{
        SESSION_LEDGER_ROOT    = $tempRoot
        CODEX_THREAD_ID        = 'codex-parent-ambiguous'
        CLAUDE_CODE_SESSION_ID = 'claude-child-ambiguous'
    }
    $rOverride = Invoke-LedgerCli -Arguments @('show', '-SessionId', 'explicit-other', '-Compact') -EnvironmentOverrides $envBoth
    Assert-True ($rOverride.ExitCode -eq 0 -and $rOverride.Output -ceq 'nothing') 'Explicit -SessionId must override multiple environment variables.'

    # Outside an installed home, having 2+ session env vars set MUST fail requiring explicit -SessionId.
    $rAmbiguous = Invoke-LedgerCli -Arguments @('set', '-Id', 'amb', '-Title', 'Ambiguous', '-Status', 'open') -EnvironmentOverrides $envBoth
    Assert-True ($rAmbiguous.ExitCode -ne 0) 'Running from non-installed checkout with both CODEX_THREAD_ID and CLAUDE_CODE_SESSION_ID must fail.'
    Assert-True ($rAmbiguous.Output -match '-SessionId') "Ambiguous env error must require explicit -SessionId: $($rAmbiguous.Output)"

    # Inside a fake installed Claude home, BOTH CODEX_THREAD_ID and CLAUDE_CODE_SESSION_ID set must pick ONLY CLAUDE_CODE_SESSION_ID.
    $fakeClaudeHome = Join-Path $tempRoot 'fake-claude-home'
    $fakeClaudeScriptDir = Join-Path $fakeClaudeHome 'skills/session-ledger/scripts'
    $null = [IO.Directory]::CreateDirectory($fakeClaudeScriptDir)
    $fakeClaudeScript = Join-Path $fakeClaudeScriptDir 'Invoke-SessionLedger.ps1'
    Copy-Item -LiteralPath $scriptPath -Destination $fakeClaudeScript

    $envNestedClaude = @{
        SESSION_LEDGER_ROOT    = $tempRoot
        CLAUDE_CONFIG_DIR      = $fakeClaudeHome
        CODEX_THREAD_ID        = 'codex-parent-nested'
        CLAUDE_CODE_SESSION_ID = 'claude-child-nested'
    }
    $rNestedSet = Invoke-LedgerCli -TargetScriptPath $fakeClaudeScript -Arguments @(
        'set', '-Id', 'nested-item', '-Title', 'Owned by Claude child', '-Status', 'open'
    ) -EnvironmentOverrides $envNestedClaude
    Assert-True ($rNestedSet.ExitCode -eq 0) "Nested Claude home set failed: $($rNestedSet.Output)"

    $codexParentHex = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes('codex-parent-nested'))).ToLowerInvariant()
    $claudeChildHex = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes('claude-child-nested'))).ToLowerInvariant()
    Assert-True ([IO.File]::Exists((Join-Path $tempRoot "$claudeChildHex.ledger.json"))) 'Nested Claude run must write to CLAUDE_CODE_SESSION_ID ledger.'
    Assert-True (-not [IO.File]::Exists((Join-Path $tempRoot "$codexParentHex.ledger.json"))) 'Nested Claude run must NEVER write to CODEX_THREAD_ID ledger.'

    # Inside fake Claude home without CLAUDE_CODE_SESSION_ID, must fail rather than falling back to CODEX_THREAD_ID.
    $envClaudeMissingOwn = @{
        SESSION_LEDGER_ROOT = $tempRoot
        CLAUDE_CONFIG_DIR   = $fakeClaudeHome
        CODEX_THREAD_ID     = 'codex-parent-nested'
    }
    $rClaudeFallback = Invoke-LedgerCli -TargetScriptPath $fakeClaudeScript -Arguments @('show') -EnvironmentOverrides $envClaudeMissingOwn
    Assert-True ($rClaudeFallback.ExitCode -ne 0) 'Installed Claude home must fail if CLAUDE_CODE_SESSION_ID is unset even when CODEX_THREAD_ID is set.'
    Assert-True ($rClaudeFallback.Output -match 'CLAUDE_CODE_SESSION_ID') "Installed Claude home error should name CLAUDE_CODE_SESSION_ID: $($rClaudeFallback.Output)"

    # Sol-R2-3: A nested copy inside CLAUDE_CONFIG_DIR (not the exact canonical Claude script path)
    # must NEVER silently select Claude when both CODEX_THREAD_ID and CLAUDE_CODE_SESSION_ID are set.
    $nestedCopyDir = Join-Path $fakeClaudeHome 'nested-codex/skills/session-ledger/scripts'
    $null = [IO.Directory]::CreateDirectory($nestedCopyDir)
    $nestedCopyScript = Join-Path $nestedCopyDir 'Invoke-SessionLedger.ps1'
    Copy-Item -LiteralPath $scriptPath -Destination $nestedCopyScript
    $rNestedCopyAmbiguous = Invoke-LedgerCli -TargetScriptPath $nestedCopyScript -Arguments @(
        'set', '-Id', 'nc-1', '-Title', 'Should refuse', '-Status', 'open'
    ) -EnvironmentOverrides @{
        SESSION_LEDGER_ROOT    = $tempRoot
        CLAUDE_CONFIG_DIR      = $fakeClaudeHome
        CODEX_THREAD_ID        = 'codex-nested-copy'
        CLAUDE_CODE_SESSION_ID = 'claude-nested-copy'
    }
    Assert-True ($rNestedCopyAmbiguous.ExitCode -ne 0) 'Nested copy inside CLAUDE_CONFIG_DIR must not match Claude by directory prefix when both env vars are set.'
    Assert-True ($rNestedCopyAmbiguous.Output -match '-SessionId') "Nested copy ambiguity error must require -SessionId: $($rNestedCopyAmbiguous.Output)"
    $codexNestedCopyHex = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes('codex-nested-copy'))).ToLowerInvariant()
    $claudeNestedCopyHex = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes('claude-nested-copy'))).ToLowerInvariant()
    Assert-True (-not [IO.File]::Exists((Join-Path $tempRoot "$codexNestedCopyHex.ledger.json"))) 'Refused nested copy must not write Codex ledger.'
    Assert-True (-not [IO.File]::Exists((Join-Path $tempRoot "$claudeNestedCopyHex.ledger.json"))) 'Refused nested copy must not write Claude ledger.'

    # Inside fake Codex and Antigravity homes, each reads ONLY its own variable.
    $fakeCodexHome = Join-Path $tempRoot 'fake-codex-home'
    $fakeCodexScriptDir = Join-Path $fakeCodexHome 'skills/session-ledger/scripts'
    $null = [IO.Directory]::CreateDirectory($fakeCodexScriptDir)
    $fakeCodexScript = Join-Path $fakeCodexScriptDir 'Invoke-SessionLedger.ps1'
    Copy-Item -LiteralPath $scriptPath -Destination $fakeCodexScript
    $rCodexOnly = Invoke-LedgerCli -TargetScriptPath $fakeCodexScript -Arguments @(
        'set', '-Id', 'cx-1', '-Title', 'Codex task', '-Status', 'open'
    ) -EnvironmentOverrides @{
        SESSION_LEDGER_ROOT    = $tempRoot
        CODEX_HOME             = $fakeCodexHome
        CODEX_THREAD_ID        = 'codex-isolated'
        CLAUDE_CODE_SESSION_ID = 'claude-other'
    }
    Assert-True ($rCodexOnly.ExitCode -eq 0) "Fake Codex home set failed: $($rCodexOnly.Output)"
    $codexIsoHex = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes('codex-isolated'))).ToLowerInvariant()
    $claudeOtherHex = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes('claude-other'))).ToLowerInvariant()
    Assert-True ([IO.File]::Exists((Join-Path $tempRoot "$codexIsoHex.ledger.json"))) 'Fake Codex home must write to CODEX_THREAD_ID ledger.'
    Assert-True (-not [IO.File]::Exists((Join-Path $tempRoot "$claudeOtherHex.ledger.json"))) 'Fake Codex home must not write to CLAUDE_CODE_SESSION_ID ledger.'

    $fakeAgHome = Join-Path $tempRoot 'fake-ag-home'
    $fakeAgScriptDir = Join-Path $fakeAgHome 'plugins/agent-customizations/skills/session-ledger/scripts'
    $null = [IO.Directory]::CreateDirectory($fakeAgScriptDir)
    $fakeAgScript = Join-Path $fakeAgScriptDir 'Invoke-SessionLedger.ps1'
    Copy-Item -LiteralPath $scriptPath -Destination $fakeAgScript
    $rAgOnly = Invoke-LedgerCli -TargetScriptPath $fakeAgScript -Arguments @(
        'set', '-Id', 'ag-1', '-Title', 'Antigravity task', '-Status', 'open'
    ) -EnvironmentOverrides @{
        SESSION_LEDGER_ROOT        = $tempRoot
        ANTIGRAVITY_CONFIG_DIR     = $fakeAgHome
        CODEX_THREAD_ID            = 'codex-other-ag'
        ANTIGRAVITY_CONVERSATION_ID = 'ag-isolated'
    }
    Assert-True ($rAgOnly.ExitCode -eq 0) "Fake Antigravity home set failed: $($rAgOnly.Output)"
    $agIsoHex = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes('ag-isolated'))).ToLowerInvariant()
    $codexOtherAgHex = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes('codex-other-ag'))).ToLowerInvariant()
    Assert-True ([IO.File]::Exists((Join-Path $tempRoot "$agIsoHex.ledger.json"))) 'Fake Antigravity home must write to ANTIGRAVITY_CONVERSATION_ID ledger.'
    Assert-True (-not [IO.File]::Exists((Join-Path $tempRoot "$codexOtherAgHex.ledger.json"))) 'Fake Antigravity home must not write to CODEX_THREAD_ID ledger.'

    # 9. Input validation errors.
    $invalidCases = @(
        @('set', '-SessionId', 'val', '-Id', '-bad-start', '-Title', 'X', '-Status', 'open'),
        @('set', '-SessionId', 'val', '-Id', 'bad/slash', '-Title', 'X', '-Status', 'open'),
        @('set', '-SessionId', 'val', '-Id', ('a' * 65), '-Title', 'X', '-Status', 'open'),
        @('set', '-SessionId', 'val', '-Id', 'ok-id', '-Title', '   ', '-Status', 'open'),
        @('set', '-SessionId', 'val', '-Id', 'ok-id', '-Title', 'Valid title'),
        @('set', '-SessionId', 'val', '-Id', 'ok-id', '-Title', 'Valid title', '-Status', 'unknown_status'),
        @('remove', '-SessionId', 'val', '-Id', '../bad'),
        @('clear', '-SessionId', 'val', '-Compact'),
        @('show', '-SessionId', 'val', '-IncludeParked'),
        @('clear', '-SessionId', 'val', '-IncludeParked')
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

    # 11. Overlapping multi-process concurrent writers on the same session preserve ALL items (Opus-5 + Sol-3).
    $concurrentSess = 'sess-concurrent-lock-test'
    $concurrentIds = @('a', 'b')
    $procs = [Collections.Generic.List[Diagnostics.Process]]::new()
    foreach ($cid in $concurrentIds) {
        $psi = [Diagnostics.ProcessStartInfo]::new($pwsh)
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.Environment['SESSION_LEDGER_ROOT'] = $tempRoot
        foreach ($arg in @(
                '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $scriptPath,
                'set', '-SessionId', $concurrentSess, '-Id', $cid, '-Title', "Concurrent item $cid", '-Status', 'open'
            )) {
            $psi.ArgumentList.Add($arg)
        }
        $procs.Add([Diagnostics.Process]::Start($psi))
    }
    foreach ($p in $procs) {
        $exited = $p.WaitForExit(15000)
        $stdout = $p.StandardOutput.ReadToEnd()
        $stderr = $p.StandardError.ReadToEnd()
        Assert-True $exited "Concurrent writer process timed out."
        Assert-True ($p.ExitCode -eq 0) "Concurrent writer failed (exit $($p.ExitCode)): $stdout $stderr"
        $p.Dispose()
    }
    $concurrentShow = Invoke-LedgerCli -Arguments @('show', '-SessionId', $concurrentSess) -EnvironmentOverrides $envBase
    Assert-True ($concurrentShow.ExitCode -eq 0) "show after concurrent writes failed: $($concurrentShow.Output)"
    $concurrentParsed = $concurrentShow.Output | ConvertFrom-Json -NoEnumerate
    $foundIds = @($concurrentParsed.items | ForEach-Object { $_.id })
    Assert-True ($foundIds -contains 'a') "Concurrent write lost item 'a': $($foundIds -join ',')"
    Assert-True ($foundIds -contains 'b') "Concurrent write lost item 'b': $($foundIds -join ',')"
    $concurrentHex = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes($concurrentSess))).ToLowerInvariant()
    Assert-True (-not [IO.File]::Exists((Join-Path $tempRoot "$concurrentHex.ledger.lock"))) 'Lock file must not linger after concurrent writes.'

    # 12. TTL pruning on CLI mutation prunes expired .ledger.json and .agy-reminder.json while skipping fresh, touched, and locked files (Opus-7, Sol-R2-2).
    $ttlRoot = Join-Path $tempRoot 'ttl-prune-cli'
    $null = [IO.Directory]::CreateDirectory($ttlRoot)
    $oldDt = [DateTime]::UtcNow.AddDays(-20)
    $oldTs = [DateTimeOffset]::UtcNow.AddDays(-20).ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [Globalization.CultureInfo]::InvariantCulture)
    $veryOldDt = [DateTime]::UtcNow.AddDays(-30)
    $veryOldTs = [DateTimeOffset]::UtcNow.AddDays(-30).ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [Globalization.CultureInfo]::InvariantCulture)
    $freshTs = [DateTimeOffset]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [Globalization.CultureInfo]::InvariantCulture)

    $expiredLedgerPath = Join-Path $ttlRoot 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.ledger.json'
    $expiredAgyPath = Join-Path $ttlRoot 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.agy-reminder.json'
    $freshLedgerPath = Join-Path $ttlRoot 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc.ledger.json'
    $lockedHash = 'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd'
    $lockedLedgerPath = Join-Path $ttlRoot "$lockedHash.ledger.json"
    $lockedLockPath = Join-Path $ttlRoot "$lockedHash.ledger.lock"
    $touchedSess = 'ttl-touched-by-show'
    $touchedHex = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes($touchedSess))).ToLowerInvariant()
    $touchedLedgerPath = Join-Path $ttlRoot "$touchedHex.ledger.json"
    $lastSeenLedgerPath = Join-Path $ttlRoot 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee.ledger.json'

    [IO.File]::WriteAllText($expiredLedgerPath, (@{ schemaVersion = 1; updatedAtUtc = $oldTs; items = @() } | ConvertTo-Json -Compress), $utf8)
    [IO.File]::SetLastWriteTimeUtc($expiredLedgerPath, $oldDt)
    [IO.File]::WriteAllText($expiredAgyPath, (@{ fingerprint = 'old'; updatedAtUtc = $oldTs } | ConvertTo-Json -Compress), $utf8)
    [IO.File]::SetLastWriteTimeUtc($expiredAgyPath, $oldDt)
    [IO.File]::WriteAllText($freshLedgerPath, (@{ schemaVersion = 1; updatedAtUtc = $freshTs; items = @() } | ConvertTo-Json -Compress), $utf8)
    [IO.File]::WriteAllText($lockedLedgerPath, (@{ schemaVersion = 1; updatedAtUtc = $oldTs; items = @() } | ConvertTo-Json -Compress), $utf8)
    [IO.File]::SetLastWriteTimeUtc($lockedLedgerPath, $oldDt)

    # Ledger with updatedAtUtc & mtime 30 days ago, refreshed by CLI show.
    [IO.File]::WriteAllText($touchedLedgerPath, (@{ schemaVersion = 1; updatedAtUtc = $veryOldTs; items = @(@{ id = 'k'; title = 'Keep'; status = 'open'; detail = ''; link = ''; updatedAtUtc = $veryOldTs }) } | ConvertTo-Json -Depth 4 -Compress), $utf8)
    [IO.File]::SetLastWriteTimeUtc($touchedLedgerPath, $veryOldDt)
    $showTouch = Invoke-LedgerCli -Arguments @('show', '-SessionId', $touchedSess, '-Compact') -EnvironmentOverrides @{ SESSION_LEDGER_ROOT = $ttlRoot }
    Assert-True ($showTouch.ExitCode -eq 0 -and $showTouch.Output -ceq '[k] Keep (open)') "CLI show on aged ledger failed: $($showTouch.Output)"

    # Ledger with old updatedAtUtc & old mtime, but fresh lastSeenAtUtc.
    [IO.File]::WriteAllText($lastSeenLedgerPath, (@{ schemaVersion = 1; updatedAtUtc = $veryOldTs; lastSeenAtUtc = $freshTs; items = @() } | ConvertTo-Json -Compress), $utf8)
    [IO.File]::SetLastWriteTimeUtc($lastSeenLedgerPath, $veryOldDt)

    $heldLock = [IO.File]::Open($lockedLockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    try {
        $ttlTrigger = Invoke-LedgerCli -Arguments @(
            'set', '-SessionId', 'ttl-active', '-Id', 't1', '-Title', 'Trigger prune', '-Status', 'open'
        ) -EnvironmentOverrides @{ SESSION_LEDGER_ROOT = $ttlRoot; SESSION_LEDGER_TTL_DAYS = '14' }
        Assert-True ($ttlTrigger.ExitCode -eq 0) "CLI set with TTL pruning failed: $($ttlTrigger.Output)"
    } finally {
        $heldLock.Dispose()
        if ([IO.File]::Exists($lockedLockPath)) { [IO.File]::Delete($lockedLockPath) }
    }

    Assert-True (-not [IO.File]::Exists($expiredLedgerPath)) 'Expired .ledger.json must be pruned during CLI mutation.'
    Assert-True (-not [IO.File]::Exists($expiredAgyPath)) 'Expired .agy-reminder.json must be pruned during CLI mutation.'
    Assert-True ([IO.File]::Exists($freshLedgerPath)) 'Fresh .ledger.json within TTL must be preserved.'
    Assert-True ([IO.File]::Exists($lockedLedgerPath)) 'Locked expired .ledger.json must be skipped safely during pruning.'
    Assert-True ([IO.File]::Exists($touchedLedgerPath)) 'Aged ledger refreshed by CLI show must not be pruned.'
    Assert-True ([IO.File]::Exists($lastSeenLedgerPath)) 'Ledger with fresh lastSeenAtUtc must not be pruned.'

    # 13. Sol-R3-2: stale invalid/unmapped drive in an unrelated agent home env var must not abort session resolution.
    $staleHomeRoot = Join-Path $tempRoot 'stale-home-root'
    $staleHomeRes = Invoke-LedgerCli -Arguments @(
        'set', '-Id', 's1', '-Title', 'Stale other home', '-Status', 'open'
    ) -EnvironmentOverrides @{
        SESSION_LEDGER_ROOT = $staleHomeRoot
        CODEX_THREAD_ID     = 'codex-valid-stale-other'
        CLAUDE_CONFIG_DIR   = 'Q:\nonexistent-unmapped-drive\invalid<>path'
    }
    Assert-True ($staleHomeRes.ExitCode -eq 0) "Stale invalid CLAUDE_CONFIG_DIR aborted valid CODEX_THREAD_ID resolution: $($staleHomeRes.Output)"
} finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

[pscustomobject]@{ result = 'passed'; assertions = $assertionCount } | ConvertTo-Json
