param([string]$ManagedHookId)

# Shared lifecycle hook for session-ledger across Codex, Claude Code, and Antigravity.
# Reads UTF-8 JSON on stdin and fails open (exit 0, no stdout) on any parse error,
# missing field, or unexpected exception so it can never trap a session.
$ErrorActionPreference = 'Stop'
$utf8 = [Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $utf8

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

    if ($format -ceq 'codex-claude' -and $eventName -ceq 'SessionEnd') {
        if ([IO.File]::Exists($ledgerPath)) {
            [IO.File]::Delete($ledgerPath)
        }
        exit 0
    }

    $isPromptReminder = ($format -ceq 'codex-claude' -and $eventName -ceq 'UserPromptSubmit') -or
        ($format -ceq 'antigravity' -and $eventName -ceq 'PreInvocation')
    $isStop = ($eventName -ceq 'Stop')

    if (-not $isPromptReminder -and -not $isStop) { exit 0 }
    if (-not [IO.File]::Exists($ledgerPath)) { exit 0 }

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
    }

    $ledger = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($ledgerPath, $utf8)) -NoEnumerate
    if ($ledger -isnot [Management.Automation.PSCustomObject] -or $null -eq $ledger.PSObject.Properties['items']) {
        exit 0
    }

    $allItems = @($ledger.items | Where-Object { $_ -is [Management.Automation.PSCustomObject] -and $null -ne $_.PSObject.Properties['status'] -and $_.status -is [string] })

    if ($isPromptReminder) {
        $activeStatuses = @('open', 'waiting_external', 'blocked_on_user')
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

        if ($format -ceq 'codex-claude') {
            [ordered]@{
                hookSpecificOutput = [ordered]@{
                    hookEventName     = 'UserPromptSubmit'
                    additionalContext = $reminder
                }
            } | ConvertTo-Json -Depth 4 -Compress
        } else {
            [ordered]@{
                injectSteps = @(
                    [ordered]@{
                        systemMessage = [ordered]@{
                            systemMessage = $reminder
                        }
                    }
                )
            } | ConvertTo-Json -Depth 5 -Compress
        }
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
