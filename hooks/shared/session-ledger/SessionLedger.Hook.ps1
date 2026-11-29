param([string]$ManagedHookId)

# Shared lifecycle hook for session-ledger across Codex, Claude Code, and Antigravity.
# Reads UTF-8 JSON on stdin and fails open (exit 0, no stdout) on any parse error,
# missing field, or unexpected exception so it can never trap a session.
$ErrorActionPreference = 'Stop'
$utf8 = [Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $utf8

function Get-UtcTimestamp {
    [DateTimeOffset]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [Globalization.CultureInfo]::InvariantCulture)
}

function Format-LedgerItemSummary {
    param(
        [Parameter(Mandatory)][object[]]$Items,
        [switch]$IncludeStatus,
        [int]$Cap = 10
    )

    $shown = [Collections.Generic.List[string]]::new()
    $limit = [Math]::Min($Items.Count, $Cap)
    for ($i = 0; $i -lt $limit; $i++) {
        $item = $Items[$i]
        $id = if ($null -ne $item.PSObject.Properties['id']) { [string]$item.id } else { '' }
        $title = if ($null -ne $item.PSObject.Properties['title']) { ([string]$item.title -replace '\s+', ' ').Trim() } else { '' }
        if ($IncludeStatus) {
            $status = if ($null -ne $item.PSObject.Properties['status']) { [string]$item.status } else { '' }
            $shown.Add("[$id] $title ($status)")
        } else {
            $shown.Add("[$id] $title")
        }
    }
    if ($Items.Count -gt $Cap) {
        $shown.Add("... (+$($Items.Count - $Cap) more)")
    }
    return ($shown -join '; ')
}

function Get-ActiveItemsFingerprint {
    param([Parameter(Mandatory)][object[]]$Items)

    $lines = [Collections.Generic.List[string]]::new($Items.Count)
    foreach ($item in $Items) {
        $id = if ($null -ne $item.PSObject.Properties['id']) { [string]$item.id } else { '' }
        $status = if ($null -ne $item.PSObject.Properties['status']) { [string]$item.status } else { '' }
        $title = if ($null -ne $item.PSObject.Properties['title']) { ([string]$item.title -replace '\s+', ' ').Trim() } else { '' }
        $lines.Add("$id|$status|$title")
    }
    $lines.Sort([StringComparer]::Ordinal)
    $joined = $lines -join "`n"
    return [Convert]::ToHexString(
        [Security.Cryptography.SHA256]::HashData($utf8.GetBytes($joined))
    ).ToLowerInvariant()
}

function Read-AgyReminderFingerprint {
    param([Parameter(Mandatory)][string]$Path)

    if (-not [IO.File]::Exists($Path)) {
        return $null
    }
    try {
        $doc = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($Path, $utf8)) -NoEnumerate
        if ($doc -is [Management.Automation.PSCustomObject] -and
            $null -ne $doc.PSObject.Properties['fingerprint'] -and
            $doc.fingerprint -is [string] -and
            -not [string]::IsNullOrWhiteSpace($doc.fingerprint)) {
            return $doc.fingerprint
        }
    } catch {
        # Treat corrupt reminder state as absent.
    }
    return $null
}

function Write-JsonAtomic {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$HashPrefix,
        [Parameter(Mandatory)][Collections.IDictionary]$Payload
    )

    $parent = Split-Path -Parent $Path
    $null = [IO.Directory]::CreateDirectory($parent)
    $json = $Payload | ConvertTo-Json -Depth 4 -Compress
    $tmpPath = Join-Path $parent ("$HashPrefix.$([guid]::NewGuid().ToString('N')).tmp")
    try {
        [IO.File]::WriteAllText($tmpPath, ($json + "`n"), $utf8)
        [IO.File]::Move($tmpPath, $Path, $true)
    } finally {
        if ([IO.File]::Exists($tmpPath)) {
            [IO.File]::Delete($tmpPath)
        }
    }
}

function Invoke-WithSessionLock {
    param(
        [Parameter(Mandatory)][string]$LockPath,
        [Parameter(Mandatory)][scriptblock]$Body,
        [int]$TimeoutMs = 2000,
        [int]$RetryDelayMs = 25
    )

    $parent = Split-Path -Parent $LockPath
    $null = [IO.Directory]::CreateDirectory($parent)
    $lockStream = $null
    $deadline = [Diagnostics.Stopwatch]::StartNew()

    try {
        while ($null -eq $lockStream) {
            try {
                $lockStream = [IO.File]::Open(
                    $LockPath,
                    [IO.FileMode]::OpenOrCreate,
                    [IO.FileAccess]::ReadWrite,
                    [IO.FileShare]::None
                )
            } catch [IO.IOException], [UnauthorizedAccessException] {
                if ($deadline.ElapsedMilliseconds -ge $TimeoutMs) {
                    return
                }
                [Threading.Thread]::Sleep($RetryDelayMs)
            }
        }
        & $Body
    } finally {
        if ($null -ne $lockStream) {
            $lockStream.Dispose()
            try {
                if ([IO.File]::Exists($LockPath)) {
                    [IO.File]::Delete($LockPath)
                }
            } catch {
                # Another waiter may have already opened the lock file.
            }
        }
    }
}

function Get-LedgerTtlDays {
    $defaultDays = 14.0
    if (-not [string]::IsNullOrWhiteSpace($env:SESSION_LEDGER_TTL_DAYS)) {
        [double]$parsed = 0
        if ([double]::TryParse(
                $env:SESSION_LEDGER_TTL_DAYS.Trim(),
                [Globalization.NumberStyles]::Float,
                [Globalization.CultureInfo]::InvariantCulture,
                [ref]$parsed
            ) -and -not [double]::IsNaN($parsed) -and -not [double]::IsInfinity($parsed) -and $parsed -gt 0) {
            return $parsed
        }
    }
    return $defaultDays
}

function Get-FileTimestampUtc {
    param([Parameter(Mandatory)][IO.FileInfo]$File)

    try {
        $raw = [IO.File]::ReadAllText($File.FullName, $utf8)
        $doc = ConvertFrom-Json -InputObject $raw -NoEnumerate
        if ($doc -is [Management.Automation.PSCustomObject] -and
            $null -ne $doc.PSObject.Properties['updatedAtUtc']) {
            $val = $doc.updatedAtUtc
            if ($val -is [DateTimeOffset]) {
                return $val.ToUniversalTime()
            }
            if ($val -is [DateTime]) {
                $utcDt = if ($val.Kind -eq [DateTimeKind]::Unspecified) {
                    [DateTime]::SpecifyKind($val, [DateTimeKind]::Utc)
                } else {
                    $val.ToUniversalTime()
                }
                return [DateTimeOffset]::new($utcDt)
            }
            if ($val -is [string] -and -not [string]::IsNullOrWhiteSpace($val)) {
                [DateTimeOffset]$dto = [DateTimeOffset]::MinValue
                if ([DateTimeOffset]::TryParse(
                        $val,
                        [Globalization.CultureInfo]::InvariantCulture,
                        ([Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal),
                        [ref]$dto
                    )) {
                    return $dto
                }
            }
        }
    } catch {
        # Fall back to filesystem LastWriteTimeUtc.
    }
    return [DateTimeOffset]::new($File.LastWriteTimeUtc)
}

function Invoke-PruneExpiredLedgers {
    param([Parameter(Mandatory)][string]$Root)

    if (-not [IO.Directory]::Exists($Root)) {
        return
    }
    try {
        $ttlDays = Get-LedgerTtlDays
        $cutoffUtc = [DateTimeOffset]::UtcNow.AddDays(-$ttlDays)
        $dir = [IO.DirectoryInfo]::new($Root)
        $candidates = [Collections.Generic.List[IO.FileInfo]]::new()
        foreach ($pattern in @('*.ledger.json', '*.agy-reminder.json')) {
            foreach ($f in $dir.EnumerateFiles($pattern)) {
                $candidates.Add($f)
            }
        }
        foreach ($file in $candidates) {
            try {
                $ts = Get-FileTimestampUtc -File $file
                if ($ts -ge $cutoffUtc) {
                    continue
                }

                $baseHash = if ($file.Name.EndsWith('.ledger.json', [StringComparison]::OrdinalIgnoreCase)) {
                    $file.Name.Substring(0, $file.Name.Length - '.ledger.json'.Length)
                } elseif ($file.Name.EndsWith('.agy-reminder.json', [StringComparison]::OrdinalIgnoreCase)) {
                    $file.Name.Substring(0, $file.Name.Length - '.agy-reminder.json'.Length)
                } else {
                    continue
                }
                $candidateLockPath = Join-Path $Root "$baseHash.ledger.lock"
                $lockStream = $null
                try {
                    $lockStream = [IO.File]::Open(
                        $candidateLockPath,
                        [IO.FileMode]::OpenOrCreate,
                        [IO.FileAccess]::ReadWrite,
                        [IO.FileShare]::None
                    )
                    if ([IO.File]::Exists($file.FullName)) {
                        $file.Refresh()
                        $recheckedTs = Get-FileTimestampUtc -File $file
                        if ($recheckedTs -lt $cutoffUtc) {
                            [IO.File]::Delete($file.FullName)
                        }
                    }
                } catch {
                    # Skip locked or concurrently modified files safely.
                } finally {
                    if ($null -ne $lockStream) {
                        $lockStream.Dispose()
                        try {
                            if ([IO.File]::Exists($candidateLockPath)) {
                                [IO.File]::Delete($candidateLockPath)
                            }
                        } catch {
                            # Another waiter may have opened the lock file.
                        }
                    }
                }
            } catch {
                # Skip unreadable or already removed files.
            }
        }
    } catch {
        # Opportunistic pruning must never fail the hook.
    }
}

try {
    $reader = [IO.StreamReader]::new([Console]::OpenStandardInput(), $utf8, $true)
    $rawInput = $reader.ReadToEnd()
    if ([string]::IsNullOrWhiteSpace($rawInput)) { exit 0 }

    $payload = ConvertFrom-Json -InputObject $rawInput -NoEnumerate
    if ($payload -isnot [Management.Automation.PSCustomObject]) { exit 0 }

    $format = $null
    $eventName = $null
    $sessionId = $null

    if ($null -ne $payload.PSObject.Properties['hookEventName'] -and $payload.hookEventName -is [string] -and
        -not [string]::IsNullOrWhiteSpace($payload.hookEventName)) {
        $format = 'antigravity'
        $eventName = $payload.hookEventName
        if ($null -ne $payload.PSObject.Properties['conversationId'] -and $payload.conversationId -is [string]) {
            $sessionId = $payload.conversationId
        }
    } elseif ($null -ne $payload.PSObject.Properties['hook_event_name'] -and $payload.hook_event_name -is [string] -and
        -not [string]::IsNullOrWhiteSpace($payload.hook_event_name)) {
        $format = 'codex-claude'
        $eventName = $payload.hook_event_name
        if ($null -ne $payload.PSObject.Properties['session_id'] -and $payload.session_id -is [string]) {
            $sessionId = $payload.session_id
        }
    } else {
        exit 0
    }

    if ([string]::IsNullOrWhiteSpace($sessionId)) { exit 0 }

    $root = if (-not [string]::IsNullOrWhiteSpace($env:SESSION_LEDGER_ROOT)) {
        $env:SESSION_LEDGER_ROOT
    } else {
        Join-Path ([IO.Path]::GetTempPath()) 'agent-session-ledger'
    }
    $sha256Hex = [Convert]::ToHexString(
        [Security.Cryptography.SHA256]::HashData($utf8.GetBytes($sessionId))
    ).ToLowerInvariant()
    $ledgerPath = Join-Path $root "$sha256Hex.ledger.json"
    $lockPath = Join-Path $root "$sha256Hex.ledger.lock"
    $agyReminderPath = Join-Path $root "$sha256Hex.agy-reminder.json"
    $activeStatuses = @('open', 'waiting_external', 'blocked_on_user')

    if ($format -ceq 'codex-claude' -and $eventName -ceq 'SessionEnd') {
        $isClearReason = ($null -ne $payload.PSObject.Properties['reason'] -and
            $payload.reason -is [string] -and $payload.reason -ceq 'clear')

        if ([IO.File]::Exists($ledgerPath)) {
            Invoke-WithSessionLock -LockPath $lockPath -Body {
                if (-not [IO.File]::Exists($ledgerPath)) { return }
                if ($isClearReason) {
                    [IO.File]::Delete($ledgerPath)
                    return
                }
                $endLedger = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($ledgerPath, $utf8)) -NoEnumerate
                if ($endLedger -isnot [Management.Automation.PSCustomObject] -or $null -eq $endLedger.PSObject.Properties['items']) {
                    return
                }
                $endItems = @($endLedger.items | Where-Object {
                    $_ -is [Management.Automation.PSCustomObject] -and
                    $null -ne $_.PSObject.Properties['status'] -and
                    $_.status -is [string]
                })
                $endActive = @($endItems | Where-Object { $_.status -cin $activeStatuses })
                if ($endActive.Count -eq 0) {
                    [IO.File]::Delete($ledgerPath)
                }
            }
        }
        Invoke-PruneExpiredLedgers -Root $root
        exit 0
    }

    $isPromptReminder = ($format -ceq 'codex-claude' -and $eventName -ceq 'UserPromptSubmit') -or
        ($format -ceq 'antigravity' -and $eventName -ceq 'PreInvocation')
    $isStop = ($eventName -ceq 'Stop')

    if (-not $isPromptReminder -and -not $isStop) { exit 0 }

    if ($isStop) {
        if ($format -ceq 'codex-claude') {
            if ($null -eq $payload.PSObject.Properties['stop_hook_active'] -or
                $payload.stop_hook_active -isnot [bool] -or $payload.stop_hook_active) {
                exit 0
            }
        } else {
            $continuationActive = if ($null -ne $payload.PSObject.Properties['continuationActive']) {
                $payload.continuationActive
            } else {
                $false
            }
            if ($continuationActive -eq $true) { exit 0 }

            $terminationReason = if ($null -ne $payload.PSObject.Properties['terminationReason']) {
                $payload.terminationReason
            } else {
                $null
            }
            if ($terminationReason -and ($terminationReason -isnot [string] -or $terminationReason -cne 'NO_TOOL_CALL')) {
                exit 0
            }
        }

        Invoke-PruneExpiredLedgers -Root $root
        if (-not [IO.File]::Exists($ledgerPath)) { exit 0 }
    }

    if ($isPromptReminder -and $format -ceq 'antigravity') {
        $priorFingerprint = Read-AgyReminderFingerprint -Path $agyReminderPath
        $activeItems = @()

        if ([IO.File]::Exists($ledgerPath)) {
            $ledger = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($ledgerPath, $utf8)) -NoEnumerate
            if ($ledger -isnot [Management.Automation.PSCustomObject] -or $null -eq $ledger.PSObject.Properties['items']) {
                exit 0
            }
            $allItems = @($ledger.items | Where-Object {
                $_ -is [Management.Automation.PSCustomObject] -and
                $null -ne $_.PSObject.Properties['status'] -and
                $_.status -is [string]
            })
            $activeItems = @($allItems | Where-Object { $_.status -cin $activeStatuses })
        }

        if ($activeItems.Count -eq 0) {
            if (-not [string]::IsNullOrWhiteSpace($priorFingerprint)) {
                if ([IO.File]::Exists($agyReminderPath)) {
                    [IO.File]::Delete($agyReminderPath)
                }
                [ordered]@{
                    injectSteps = @(
                        [ordered]@{
                            systemMessage = [ordered]@{
                                systemMessage = 'Session ledger: no active items remain.'
                            }
                        }
                    )
                } | ConvertTo-Json -Depth 5 -Compress
            }
            exit 0
        }

        $fingerprint = Get-ActiveItemsFingerprint -Items $activeItems
        if ($null -ne $priorFingerprint -and $priorFingerprint -ceq $fingerprint) {
            exit 0
        }

        $countParts = [Collections.Generic.List[string]]::new()
        foreach ($st in $activeStatuses) {
            $n = @($activeItems | Where-Object { $_.status -ceq $st }).Count
            if ($n -gt 0) {
                $countParts.Add("$n $st")
            }
        }
        $summary = Format-LedgerItemSummary -Items $activeItems -IncludeStatus -Cap 10
        $reminder = "Session ledger ($($activeItems.Count) active: $($countParts -join ', ')) - keep statuses current before stopping:`n$summary"

        Write-JsonAtomic -Path $agyReminderPath -HashPrefix $sha256Hex -Payload ([ordered]@{
            fingerprint  = $fingerprint
            updatedAtUtc = (Get-UtcTimestamp)
        })

        [ordered]@{
            injectSteps = @(
                [ordered]@{
                    systemMessage = [ordered]@{
                        systemMessage = $reminder
                    }
                }
            )
        } | ConvertTo-Json -Depth 5 -Compress
        exit 0
    }

    if (-not [IO.File]::Exists($ledgerPath)) { exit 0 }

    $ledger = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($ledgerPath, $utf8)) -NoEnumerate
    if ($ledger -isnot [Management.Automation.PSCustomObject] -or $null -eq $ledger.PSObject.Properties['items']) {
        exit 0
    }

    $allItems = @($ledger.items | Where-Object {
        $_ -is [Management.Automation.PSCustomObject] -and
        $null -ne $_.PSObject.Properties['status'] -and
        $_.status -is [string]
    })

    if ($isPromptReminder) {
        $activeItems = @($allItems | Where-Object { $_.status -cin $activeStatuses })
        if ($activeItems.Count -eq 0) { exit 0 }

        $countParts = [Collections.Generic.List[string]]::new()
        foreach ($st in $activeStatuses) {
            $n = @($activeItems | Where-Object { $_.status -ceq $st }).Count
            if ($n -gt 0) {
                $countParts.Add("$n $st")
            }
        }
        $summary = Format-LedgerItemSummary -Items $activeItems -IncludeStatus -Cap 10
        $reminder = "Session ledger ($($activeItems.Count) active: $($countParts -join ', ')) - keep statuses current before stopping:`n$summary"

        [ordered]@{
            hookSpecificOutput = [ordered]@{
                hookEventName     = 'UserPromptSubmit'
                additionalContext = $reminder
            }
        } | ConvertTo-Json -Depth 4 -Compress
        exit 0
    }

    if ($isStop) {
        $openItems = @($allItems | Where-Object { $_.status -ceq 'open' })
        if ($openItems.Count -eq 0) { exit 0 }

        $openSummary = Format-LedgerItemSummary -Items $openItems -Cap 10
        $reason = "Open session-ledger items remain: $openSummary. Complete them now or update each item's status in the session ledger (waiting_external, blocked_on_user, parked, or done) with the concrete reason before stopping."

        $decision = if ($format -ceq 'antigravity') { 'continue' } else { 'block' }
        [ordered]@{
            decision = $decision
            reason   = $reason
        } | ConvertTo-Json -Compress -EscapeHandling EscapeNonAscii
        exit 0
    }
} catch {
    # Fail open: bad input, corrupt ledger, or I/O errors must never trap a session.
}
exit 0
