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

    [switch]$Compact
)

$ErrorActionPreference = 'Stop'
$utf8 = [Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $utf8

if ($Compact -and $Action -ne 'show') {
    throw '-Compact is valid only for show.'
}

$resolvedSessionId = @(
    $SessionId,
    $env:CODEX_THREAD_ID,
    $env:CLAUDE_CODE_SESSION_ID,
    $env:ANTIGRAVITY_CONVERSATION_ID
) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 1

if ([string]::IsNullOrWhiteSpace($resolvedSessionId)) {
    throw 'Session ID is required. Pass -SessionId <id> or set CODEX_THREAD_ID, CLAUDE_CODE_SESSION_ID, or ANTIGRAVITY_CONVERSATION_ID.'
}

$root = if (-not [string]::IsNullOrWhiteSpace($env:SESSION_LEDGER_ROOT)) {
    $env:SESSION_LEDGER_ROOT
} else {
    Join-Path ([IO.Path]::GetTempPath()) 'agent-session-ledger'
}

$sha256Hex = [Convert]::ToHexString(
    [Security.Cryptography.SHA256]::HashData($utf8.GetBytes($resolvedSessionId))
).ToLowerInvariant()
$ledgerPath = Join-Path $root "$sha256Hex.ledger.json"
$idPattern = '^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$'

function Get-UtcTimestamp {
    [DateTimeOffset]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [Globalization.CultureInfo]::InvariantCulture)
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
        if ([IO.File]::Exists($ledgerPath)) {
            [IO.File]::Delete($ledgerPath)
        }
        '{"cleared":true}'
    }

    'show' {
        $existing = Read-SessionLedger -Path $ledgerPath
        $items = Get-NormalizedItemList -Existing $existing

        if ($Compact) {
            $active = @($items | Where-Object { $_.status -cne 'done' })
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

        $resolvedDetail = if ($PSBoundParameters.ContainsKey('Detail')) {
            $Detail
        } elseif ($existingIndex -ge 0) {
            [string]$items[$existingIndex].detail
        } else {
            ''
        }

        $resolvedLink = if ($PSBoundParameters.ContainsKey('Link')) {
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

    'remove' {
        if ([string]::IsNullOrWhiteSpace($Id) -or $Id -cnotmatch $idPattern) {
            throw "Invalid -Id '$Id'. Must match $idPattern."
        }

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
}
