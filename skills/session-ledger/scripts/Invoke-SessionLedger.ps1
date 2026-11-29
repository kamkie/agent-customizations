[CmdletBinding()]
param(
    [Parameter(Position = 0, Mandatory)]
    [ValidateSet('set', 'show', 'remove', 'clear')]
    [string]$Action,

    [string]$SessionId,

    [string]$Id,

    [string]$Title,

    [ValidateSet('open', 'waiting_external', 'blocked_on_user', 'parked', 'done')]
    [string]$Status,

    [AllowEmptyString()]
    [string]$Detail,

    [AllowEmptyString()]
    [string]$Link,

    [switch]$Compact,

    [switch]$IncludeParked
)

$ErrorActionPreference = 'Stop'
$utf8 = [Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $utf8

if ($Compact -and $Action -ne 'show') {
    throw '-Compact is valid only for show.'
}
if ($IncludeParked -and ($Action -ne 'show' -or -not $Compact)) {
    throw '-IncludeParked is valid only with show -Compact.'
}

function Get-NormalizedDirectoryPrefix {
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return $null
    }
    try {
        $full = [IO.Path]::GetFullPath($Path)
        return $full.TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    } catch {
        return $null
    }
}

function Resolve-SessionId {
    param(
        [string]$ExplicitSessionId,
        [Parameter(Mandatory)][string]$ScriptDirectory
    )

    if (-not [string]::IsNullOrWhiteSpace($ExplicitSessionId)) {
        return $ExplicitSessionId
    }

    $userHome = [Environment]::GetFolderPath([Environment+SpecialFolder]::UserProfile)
    if ([string]::IsNullOrWhiteSpace($userHome)) {
        $userHome = $HOME
    }

    $targets = @(
        [pscustomobject]@{
            Name    = 'Codex'
            HomeDir = if (-not [string]::IsNullOrWhiteSpace($env:CODEX_HOME)) { $env:CODEX_HOME } elseif (-not [string]::IsNullOrWhiteSpace($userHome)) { [IO.Path]::Combine($userHome, '.codex') } else { $null }
            EnvVar  = 'CODEX_THREAD_ID'
        },
        [pscustomobject]@{
            Name    = 'Claude Code'
            HomeDir = if (-not [string]::IsNullOrWhiteSpace($env:CLAUDE_CONFIG_DIR)) { $env:CLAUDE_CONFIG_DIR } elseif (-not [string]::IsNullOrWhiteSpace($userHome)) { [IO.Path]::Combine($userHome, '.claude') } else { $null }
            EnvVar  = 'CLAUDE_CODE_SESSION_ID'
        },
        [pscustomobject]@{
            Name    = 'Antigravity'
            HomeDir = if (-not [string]::IsNullOrWhiteSpace($env:ANTIGRAVITY_CONFIG_DIR)) { $env:ANTIGRAVITY_CONFIG_DIR } elseif (-not [string]::IsNullOrWhiteSpace($userHome)) { [IO.Path]::Combine($userHome, '.gemini', 'config') } else { $null }
            EnvVar  = 'ANTIGRAVITY_CONVERSATION_ID'
        }
    )

    $pathComparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    $scriptPrefix = Get-NormalizedDirectoryPrefix -Path $ScriptDirectory
    $matchedTarget = $null
    $matchedPrefixLen = -1

    if ($null -ne $scriptPrefix) {
        foreach ($target in $targets) {
            $homePrefix = Get-NormalizedDirectoryPrefix -Path $target.HomeDir
            if ($null -ne $homePrefix -and
                $scriptPrefix.StartsWith($homePrefix, $pathComparison) -and
                $homePrefix.Length -gt $matchedPrefixLen) {
                $matchedTarget = $target
                $matchedPrefixLen = $homePrefix.Length
            }
        }
    }

    if ($null -ne $matchedTarget) {
        $val = [Environment]::GetEnvironmentVariable($matchedTarget.EnvVar)
        if (-not [string]::IsNullOrWhiteSpace($val)) {
            return $val
        }
        throw "Session ID is required: running from installed $($matchedTarget.Name) home, but $($matchedTarget.EnvVar) is not set. Pass -SessionId <id> explicitly."
    }

    $candidates = [Collections.Generic.List[object]]::new()
    foreach ($varName in @('CODEX_THREAD_ID', 'CLAUDE_CODE_SESSION_ID', 'ANTIGRAVITY_CONVERSATION_ID')) {
        $val = [Environment]::GetEnvironmentVariable($varName)
        if (-not [string]::IsNullOrWhiteSpace($val)) {
            $candidates.Add([pscustomobject]@{ Name = $varName; Value = $val })
        }
    }

    if ($candidates.Count -eq 1) {
        return $candidates[0].Value
    }
    if ($candidates.Count -gt 1) {
        $names = ($candidates | ForEach-Object { $_.Name }) -join ', '
        throw "Ambiguous session ID: multiple session environment variables are set ($names) outside an installed agent home. Pass -SessionId <id> explicitly."
    }

    throw 'Session ID is required. Pass -SessionId <id> or set CODEX_THREAD_ID, CLAUDE_CODE_SESSION_ID, or ANTIGRAVITY_CONVERSATION_ID.'
}

$resolvedSessionId = Resolve-SessionId -ExplicitSessionId $SessionId -ScriptDirectory $PSScriptRoot

$root = if (-not [string]::IsNullOrWhiteSpace($env:SESSION_LEDGER_ROOT)) {
    $env:SESSION_LEDGER_ROOT
} else {
    Join-Path ([IO.Path]::GetTempPath()) 'agent-session-ledger'
}

$sha256Hex = [Convert]::ToHexString(
    [Security.Cryptography.SHA256]::HashData($utf8.GetBytes($resolvedSessionId))
).ToLowerInvariant()
$ledgerPath = Join-Path $root "$sha256Hex.ledger.json"
$lockPath = Join-Path $root "$sha256Hex.ledger.lock"
$idPattern = '^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$'

function Get-UtcTimestamp {
    [DateTimeOffset]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [Globalization.CultureInfo]::InvariantCulture)
}

function Invoke-WithSessionLock {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][scriptblock]$Body,
        [int]$TimeoutMs = 5000,
        [int]$RetryDelayMs = 25
    )

    $parent = Split-Path -Parent $Path
    $null = [IO.Directory]::CreateDirectory($parent)
    $lockStream = $null
    $deadline = [Diagnostics.Stopwatch]::StartNew()

    try {
        while ($null -eq $lockStream) {
            try {
                $lockStream = [IO.File]::Open(
                    $Path,
                    [IO.FileMode]::OpenOrCreate,
                    [IO.FileAccess]::ReadWrite,
                    [IO.FileShare]::None
                )
            } catch [IO.IOException], [UnauthorizedAccessException] {
                if ($deadline.ElapsedMilliseconds -ge $TimeoutMs) {
                    throw "Timed out waiting for session ledger lock: $Path"
                }
                [Threading.Thread]::Sleep($RetryDelayMs)
            }
        }
        return & $Body
    } finally {
        if ($null -ne $lockStream) {
            $lockStream.Dispose()
            try {
                if ([IO.File]::Exists($Path)) {
                    [IO.File]::Delete($Path)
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
        # Opportunistic pruning must never fail the caller.
    }
}

function Get-NormalizedItemList {
    param($Existing)

    $list = [Collections.Generic.List[object]]::new()
    if ($null -eq $Existing -or $null -eq $Existing.items) {
        return ,$list
    }
    foreach ($item in @($Existing.items)) {
        if ($item -isnot [Management.Automation.PSCustomObject] -and $item -isnot [Collections.IDictionary]) {
            continue
        }
        $list.Add([ordered]@{
            id           = [string]$item.id
            title        = [string]$item.title
            status       = [string]$item.status
            detail       = if ($null -ne $item.detail) { [string]$item.detail } else { '' }
            link         = if ($null -ne $item.link) { [string]$item.link } else { '' }
            updatedAtUtc = if ($null -ne $item.updatedAtUtc) { [string]$item.updatedAtUtc } else { '' }
        })
    }
    return ,$list
}

function Read-SessionLedger {
    param([Parameter(Mandatory)][string]$Path)

    if (-not [IO.File]::Exists($Path)) {
        return $null
    }
    try {
        $raw = [IO.File]::ReadAllText($Path, $utf8)
        $parsed = ConvertFrom-Json -InputObject $raw -NoEnumerate
    } catch {
        throw "Session ledger file is corrupt and cannot be parsed: $Path. Run 'clear' to reset it."
    }
    if ($parsed -isnot [Management.Automation.PSCustomObject] -or $null -eq $parsed.PSObject.Properties['items']) {
        throw "Session ledger file has an invalid schema: $Path. Run 'clear' to reset it."
    }
    return $parsed
}

function Write-SessionLedgerAtomic {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][Collections.IDictionary]$Ledger
    )

    $parent = Split-Path -Parent $Path
    $null = [IO.Directory]::CreateDirectory($parent)
    $json = $Ledger | ConvertTo-Json -Depth 6
    $tmpPath = Join-Path $parent ("$sha256Hex.$([guid]::NewGuid().ToString('N')).tmp")
    try {
        [IO.File]::WriteAllText($tmpPath, ($json + "`n"), $utf8)
        [IO.File]::Move($tmpPath, $Path, $true)
    } finally {
        if ([IO.File]::Exists($tmpPath)) {
            [IO.File]::Delete($tmpPath)
        }
    }
    return $json
}

switch ($Action) {
    'clear' {
        if ([IO.Directory]::Exists($root)) {
            $null = Invoke-WithSessionLock -Path $lockPath -Body {
                if ([IO.File]::Exists($ledgerPath)) {
                    [IO.File]::Delete($ledgerPath)
                }
            }
            Invoke-PruneExpiredLedgers -Root $root
        }
        '{"cleared":true}'
    }

    'show' {
        $existing = Read-SessionLedger -Path $ledgerPath
        $items = Get-NormalizedItemList -Existing $existing

        if ($Compact) {
            $includedStatuses = if ($IncludeParked) {
                @('open', 'waiting_external', 'blocked_on_user', 'parked')
            } else {
                @('open', 'waiting_external', 'blocked_on_user')
            }
            $active = @($items | Where-Object { $_.status -cin $includedStatuses })
            if ($active.Count -eq 0) {
                'nothing'
            } else {
                ($active | ForEach-Object {
                    $cleanTitle = ($_.title -replace '\s+', ' ').Trim()
                    "[$($_.id)] $cleanTitle ($($_.status))"
                }) -join '; '
            }
            break
        }

        $schemaVersion = if ($null -ne $existing -and $null -ne $existing.PSObject.Properties['schemaVersion']) {
            [int]$existing.schemaVersion
        } else {
            1
        }
        $updatedAt = if ($null -ne $existing -and $null -ne $existing.PSObject.Properties['updatedAtUtc']) {
            $existing.updatedAtUtc
        } else {
            $null
        }
        [ordered]@{
            schemaVersion = $schemaVersion
            updatedAtUtc  = $updatedAt
            items         = $items.ToArray()
        } | ConvertTo-Json -Depth 6
    }

    'set' {
        if ([string]::IsNullOrWhiteSpace($Id) -or $Id -cnotmatch $idPattern) {
            throw "Invalid -Id '$Id'. Must match $idPattern."
        }
        if ([string]::IsNullOrWhiteSpace($Title)) {
            throw '-Title is required and must be non-empty for set.'
        }
        if (-not $PSBoundParameters.ContainsKey('Status') -or [string]::IsNullOrWhiteSpace($Status)) {
            throw '-Status is required for set (open, waiting_external, blocked_on_user, parked, or done).'
        }

        $hasDetail = $PSBoundParameters.ContainsKey('Detail')
        $hasLink = $PSBoundParameters.ContainsKey('Link')

        $resultJson = Invoke-WithSessionLock -Path $lockPath -Body {
            $existing = Read-SessionLedger -Path $ledgerPath
            $items = Get-NormalizedItemList -Existing $existing
            $nowUtc = Get-UtcTimestamp

            $existingIndex = -1
            for ($i = 0; $i -lt $items.Count; $i++) {
                if ($items[$i].id -ceq $Id) {
                    $existingIndex = $i
                    break
                }
            }

            $resolvedDetail = if ($hasDetail) {
                $Detail
            } elseif ($existingIndex -ge 0) {
                [string]$items[$existingIndex].detail
            } else {
                ''
            }

            $resolvedLink = if ($hasLink) {
                $Link
            } elseif ($existingIndex -ge 0) {
                [string]$items[$existingIndex].link
            } else {
                ''
            }

            $record = [ordered]@{
                id           = $Id
                title        = $Title.Trim()
                status       = $Status
                detail       = $resolvedDetail
                link         = $resolvedLink
                updatedAtUtc = $nowUtc
            }

            if ($existingIndex -ge 0) {
                $items[$existingIndex] = $record
            } else {
                $items.Add($record)
            }

            $ledger = [ordered]@{
                schemaVersion = 1
                updatedAtUtc  = $nowUtc
                items         = $items.ToArray()
            }
            Write-SessionLedgerAtomic -Path $ledgerPath -Ledger $ledger
        }

        Invoke-PruneExpiredLedgers -Root $root
        $resultJson
    }

    'remove' {
        if ([string]::IsNullOrWhiteSpace($Id) -or $Id -cnotmatch $idPattern) {
            throw "Invalid -Id '$Id'. Must match $idPattern."
        }

        if (-not [IO.Directory]::Exists($root)) {
            [ordered]@{
                schemaVersion = 1
                updatedAtUtc  = (Get-UtcTimestamp)
                items         = @()
            } | ConvertTo-Json -Depth 6
            break
        }

        $resultJson = Invoke-WithSessionLock -Path $lockPath -Body {
            $existing = Read-SessionLedger -Path $ledgerPath
            $items = Get-NormalizedItemList -Existing $existing
            $remaining = [Collections.Generic.List[object]]::new()
            foreach ($item in $items) {
                if ($item.id -cne $Id) {
                    $remaining.Add($item)
                }
            }

            $nowUtc = Get-UtcTimestamp
            $ledger = [ordered]@{
                schemaVersion = 1
                updatedAtUtc  = $nowUtc
                items         = $remaining.ToArray()
            }

            if ($remaining.Count -eq 0) {
                if ([IO.File]::Exists($ledgerPath)) {
                    [IO.File]::Delete($ledgerPath)
                }
                $ledger | ConvertTo-Json -Depth 6
            } else {
                Write-SessionLedgerAtomic -Path $ledgerPath -Ledger $ledger
            }
        }

        Invoke-PruneExpiredLedgers -Root $root
        $resultJson
    }
}
