param([string]$ManagedHookId)

# Stop hook for Claude Code and Codex. It blocks the end of a turn once when the
# last 500 characters of the final message dictate a reply phrase or offer a
# check instead of running it, or when the fence-stripped message ends with a
# contradictory closing footer (**Not done:** non-nothing paired with an
# affirmative archive claim immediately preceding **Done:** or **Next:** no
# further action required); the global guidance forbids these. It reads only the
# hook's JSON input. Every other case, and every error, exits 0 without output,
# so a broken hook can never hold a session.
$ErrorActionPreference = 'Stop'

$ask = 'dictates a reply phrase. Ask the decision in plain words; a plain yes or go is the answer'
$run = 'offers a check instead of running it. Run the check now and report it, or name what only the user can provide for it'

# The whole rule set: case-insensitive regex -> what is wrong and what to do.
# Keep it short and narrow. Change it only with match counts from real endings.
$patterns = [ordered]@{
    # say "go", reply `merge 131`, say **ship it** (not: "tickets still say ...", reply "ready")
    '(?<!\b(still|can|not|they)\s)\b(say|reply)\s+(with\s+)?["''`*\p{Pi}]{1,3}(?!(ready|done)\b)[^"''`*\p{Pf}\r\n]{1,40}["''`*\p{Pf}]' = $ask
    # say go, type approve <hash>, reply merge 131, say the word (not: "when you say go")
    '(?<!\byou\s)\b(say|reply|type)\s+["''`*\p{Pi}]{0,3}(go|yes|ok|okay|approve|merge|proceed|the word)\b' = $ask
    # if you want, I can check ...
    '\bif you(.d| would)? (want|like|prefer)[^.\r\n]{0,25}\bI( can| could| will|.ll) (also )?(check|verify|investigate|inspect|look|reproduce|diagnose|confirm|dig|test|run|watch)\b' = $run
    # say if you want me to look ..., would you like me to verify ... (not: "what would you like me to inspect")
    '(?<!\bwhat\s)\b(if|do|would) you(.d| would)? (want|like) me to (check|verify|investigate|inspect|look|reproduce|diagnose|confirm|dig|test|watch)\b' = $run
    # your call on diagnosing ...
    '\byour call (on|whether)\b[^.\r\n]{0,30}\b(diagnos|investigat|check|verif|reproduc|inspect)\w*' = $run
    # I can check live if you want
    '\bI can (also )?(check|verify|investigate|inspect|look|reproduce|diagnose|confirm|dig|test|watch)\b[^.\r\n]{0,80}\bif you(.d)? (want|like|prefer)\b' = $run
}

function Remove-FencedCodeBlocks {
    param([string]$Text)

    $lines = $Text -split "`r?`n"
    $out = [Collections.Generic.List[string]]::new($lines.Count)
    $inFence = $false
    $fenceChar = ''
    $fenceLen = 0

    foreach ($line in $lines) {
        if (-not $inFence) {
            if ($line -match '^[ ]{0,3}(`{3,})[^`]*$' -or $line -match '^[ ]{0,3}(~{3,})') {
                $fence = $Matches[1]
                $fenceChar = [string]$fence[0]
                $fenceLen = $fence.Length
                $inFence = $true
                continue
            }
            $out.Add($line)
        } else {
            if ($line -match ("^[ ]{0,3}" + [regex]::Escape($fenceChar) + "{$fenceLen,}[ \t]*$")) {
                $inFence = $false
            }
        }
    }
    return ($out -join "`n")
}

function Test-AffirmativeArchiveClaim {
    param([string]$Line)

    if ([string]::IsNullOrWhiteSpace($Line)) {
        return $false
    }
    $trimmed = $Line.Trim()
    # Ignore markdown blockquotes.
    if ($trimmed.StartsWith('>')) {
        return $false
    }

    $archiveRegex = '(?i)\b(?:this|the)\s+session\s+is\s+finished\s+and\s+can\s+be\s+archived\b'
    $matches = [regex]::Matches($trimmed, $archiveRegex, 'IgnoreCase', [timespan]::FromSeconds(1))
    if ($matches.Count -eq 0) {
        return $false
    }

    foreach ($match in $matches) {
        # Guard against unmatched opening quotes or inline code spanning into the matched phrase.
        $prefix = $trimmed.Substring(0, $match.Index)
        $doubleQuotes = ([regex]::Matches($prefix, '"')).Count
        if (($doubleQuotes % 2) -ne 0) {
            continue
        }
        $backticks = ([regex]::Matches($prefix, '`')).Count
        if (($backticks % 2) -ne 0) {
            continue
        }
        $openCurly = ([regex]::Matches($prefix, [string][char]0x201C)).Count
        $closeCurly = ([regex]::Matches($prefix, [string][char]0x201D)).Count
        if ($openCurly -gt $closeCurly) {
            continue
        }

        # Ignore conditional sentences (e.g., if/when/once/until/unless) containing the phrase.
        $sentencePrefix = $prefix
        $priorBreaks = [regex]::Matches($prefix, '[.!?]\s+', 'None', [timespan]::FromSeconds(1))
        if ($priorBreaks.Count -gt 0) {
            $lastBreak = $priorBreaks[$priorBreaks.Count - 1]
            $sentencePrefix = $prefix.Substring($lastBreak.Index + $lastBreak.Length)
        }
        $afterMatch = $trimmed.Substring($match.Index + $match.Length)
        $nextBreak = [regex]::Match($afterMatch, '[.!?]', 'None', [timespan]::FromSeconds(1))
        $sentenceSuffix = if ($nextBreak.Success) { $afterMatch.Substring(0, $nextBreak.Index) } else { $afterMatch }

        if ([regex]::IsMatch($sentencePrefix, '\b(?:if|when|once|until|unless)\b', 'IgnoreCase', [timespan]::FromSeconds(1)) -or
            [regex]::IsMatch($sentenceSuffix, '\b(?:if|when|once|until|unless)\b', 'IgnoreCase', [timespan]::FromSeconds(1)) -or
            [regex]::IsMatch($sentencePrefix, '^[\s\-*(_]*(?:assuming|supposing|provided\s+(?:that|you|we|they))\b', 'IgnoreCase', [timespan]::FromSeconds(1)) -or
            [regex]::IsMatch($sentencePrefix, '^[\s\-*(_]*without\s+(?:it|that|this|those|them)\b[^,]{0,40},', 'IgnoreCase', [timespan]::FromSeconds(1)) -or
            [regex]::IsMatch($sentencePrefix, '^[\s\-*(_]*with\s+(?:it|that|this|those|them)\b[^,]{0,40}\b(?:dropped|skipped|parked|deferred|cancell?ed|omitted|excluded|out\s+of\s+scope)\b[^,]{0,20},', 'IgnoreCase', [timespan]::FromSeconds(1))) {
            continue
        }
        # Ignore negated statements preceding the archive phrase in the same sentence.
        if ([regex]::IsMatch($sentencePrefix, "\b(?:not|never|cannot|can['\u2019]t|won['\u2019]t|don['\u2019]t|doesn['\u2019]t|isn['\u2019]t|aren['\u2019]t|haven['\u2019]t|hasn['\u2019]t|unable|no\s+longer|hardly)\b", 'IgnoreCase', [timespan]::FromSeconds(1))) {
            continue
        }

        return $true
    }

    return $false
}

try {
    # Read stdin as UTF-8 bytes: the console code page would garble curly quotes.
    $reader = [IO.StreamReader]::new([Console]::OpenStandardInput(), [Text.UTF8Encoding]::new($false))
    $payload = ConvertFrom-Json -InputObject $reader.ReadToEnd() -NoEnumerate

    # Block at most once per stop: only a JSON object for a first Stop with an explicit false flag.
    if ($payload -isnot [Management.Automation.PSCustomObject] -or $payload.hook_event_name -isnot [string] -or
        $payload.hook_event_name -cne 'Stop' -or $payload.stop_hook_active -isnot [bool] -or $payload.stop_hook_active) { exit 0 }
    $message = $payload.last_assistant_message
    if ($message -isnot [string] -or -not $message.Trim()) { exit 0 }
    $ending = $message.Substring([Math]::Max(0, $message.Length - 500))

    foreach ($pattern in $patterns.Keys) {
        $match = [regex]::Match($ending, $pattern, 'IgnoreCase', [timespan]::FromSeconds(1))
        if (-not $match.Success) { continue }
        $found = $match.Value -replace '\s+', ' '
        [ordered]@{
            decision = 'block'
            reason = "Your ending contains '$found', which $($patterns[$pattern]). The user already saw your previous message; reply briefly with only the corrected ending instead of repeating the full message. If the text only quotes someone else's words, confirm briefly without repeating it."
        } | ConvertTo-Json -Compress -EscapeHandling EscapeNonAscii
        exit 0
    }

    $stripped = Remove-FencedCodeBlocks -Text $message
    $lines = @($stripped -split "`n")

    $lastNonBlank = $lines.Count - 1
    while ($lastNonBlank -ge 0 -and [string]::IsNullOrWhiteSpace($lines[$lastNonBlank])) {
        $lastNonBlank--
    }
    if ($lastNonBlank -lt 2) { exit 0 }

    $donePattern = '^\s*(?:[-*]\s+)?\*\*Done(?::\*\*|\*\*:)[ \t]*(.*)$'
    $notDonePattern = '^\s*(?:[-*]\s+)?\*\*Not done(?::\*\*|\*\*:)[ \t]*(.*)$'
    $nextPattern = '^\s*(?:[-*]\s+)?\*\*Next(?::\*\*|\*\*:)[ \t]*(.*)$'

    # Locate the terminal **Next:** line (must be at the end with no blank-line-separated trailing prose).
    $nextIdx = -1
    $nextFirstLine = ''
    for ($i = $lastNonBlank; $i -ge 0; $i--) {
        $m = [regex]::Match($lines[$i], $nextPattern, 'IgnoreCase', [timespan]::FromSeconds(1))
        if ($m.Success) {
            $nextIdx = $i
            $nextFirstLine = $m.Groups[1].Value
            break
        }
        if ([string]::IsNullOrWhiteSpace($lines[$i])) {
            break
        }
    }
    if ($nextIdx -lt 0) { exit 0 }

    # Locate **Not done:** immediately preceding **Next:** (allowing multiline bullets/continuations).
    $notDoneIdx = -1
    $notDoneFirstLine = ''
    for ($i = $nextIdx - 1; $i -ge 0; $i--) {
        $m = [regex]::Match($lines[$i], $notDonePattern, 'IgnoreCase', [timespan]::FromSeconds(1))
        if ($m.Success) {
            $notDoneIdx = $i
            $notDoneFirstLine = $m.Groups[1].Value
            break
        }
        if ([regex]::IsMatch($lines[$i], $donePattern, 'IgnoreCase', [timespan]::FromSeconds(1)) -or
            [regex]::IsMatch($lines[$i], $nextPattern, 'IgnoreCase', [timespan]::FromSeconds(1))) {
            break
        }
    }
    if ($notDoneIdx -lt 0) { exit 0 }

    # Locate **Done:** preceding **Not done:**.
    $doneIdx = -1
    for ($i = $notDoneIdx - 1; $i -ge 0; $i--) {
        if ([regex]::IsMatch($lines[$i], $donePattern, 'IgnoreCase', [timespan]::FromSeconds(1))) {
            $doneIdx = $i
            break
        }
        if ([regex]::IsMatch($lines[$i], $notDonePattern, 'IgnoreCase', [timespan]::FromSeconds(1)) -or
            [regex]::IsMatch($lines[$i], $nextPattern, 'IgnoreCase', [timespan]::FromSeconds(1))) {
            break
        }
    }
    if ($doneIdx -lt 0) { exit 0 }

    # Capture **Not done:** value including any bullet/continuation lines up to **Next:**.
    $notDoneParts = [Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrWhiteSpace($notDoneFirstLine)) {
        $notDoneParts.Add($notDoneFirstLine.Trim())
    }
    for ($i = $notDoneIdx + 1; $i -lt $nextIdx; $i++) {
        $lineTrimmed = $lines[$i].Trim()
        if (-not [string]::IsNullOrWhiteSpace($lineTrimmed)) {
            $notDoneParts.Add($lineTrimmed)
        }
    }
    $notDoneValue = ($notDoneParts -join ' ').Trim()
    $hasOpenNotDone = (-not [string]::IsNullOrWhiteSpace($notDoneValue)) -and
        ($notDoneValue -notmatch '^(?i)nothing\.?$')

    if ($hasOpenNotDone) {
        $notDoneSummary = $notDoneValue -replace '\s+', ' '
        if ($notDoneSummary.Length -gt 120) {
            $notDoneSummary = $notDoneSummary.Substring(0, 117) + '...'
        }

        # Check archive claim ONLY on the single non-blank prose line immediately preceding **Done:**.
        $prevIdx = $doneIdx - 1
        while ($prevIdx -ge 0 -and [string]::IsNullOrWhiteSpace($lines[$prevIdx])) {
            $prevIdx--
        }
        if ($prevIdx -ge 0 -and (Test-AffirmativeArchiveClaim -Line $lines[$prevIdx])) {
            [ordered]@{
                decision = 'block'
                reason = "Your ending lists open work under **Not done:** ('$notDoneSummary') while also claiming the session is finished and can be archived. Reconcile the contradiction: finish the remaining work and set **Not done:** to 'nothing', or clarify that the session is not ready to archive yet. The user already saw your previous message; reply briefly with only the correction and updated closing lines instead of repeating the full message."
            } | ConvertTo-Json -Compress -EscapeHandling EscapeNonAscii
            exit 0
        }

        $nextParts = [Collections.Generic.List[string]]::new()
        if (-not [string]::IsNullOrWhiteSpace($nextFirstLine)) {
            $nextParts.Add($nextFirstLine.Trim())
        }
        for ($i = $nextIdx + 1; $i -le $lastNonBlank; $i++) {
            $lineTrimmed = $lines[$i].Trim()
            if (-not [string]::IsNullOrWhiteSpace($lineTrimmed)) {
                $nextParts.Add($lineTrimmed)
            }
        }
        $nextValue = ($nextParts -join ' ').Trim()
        if ($nextValue -match '^(?i)no further action required\.?$') {
            [ordered]@{
                decision = 'block'
                reason = "Your ending lists open work under **Not done:** ('$notDoneSummary') while **Next:** says 'no further action required'. Either finish the open work now or name what is needed or waited on in **Next:**. The user already saw your previous message; reply briefly with only the corrected closing lines instead of repeating the full message."
            } | ConvertTo-Json -Compress -EscapeHandling EscapeNonAscii
            exit 0
        }
    }
} catch {
    # Missing fields, bad JSON or a regex timeout must never block a stop.
}
exit 0
