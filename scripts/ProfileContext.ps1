# Render one-line descriptions as plain YAML strings in clients that
# otherwise treat a colon in a command example as a nested mapping.
function Get-ContextSkillText([string]$Text) {
    $frontmatter = Get-SkillFrontmatterFromText $Text
    if ($frontmatter.description -notmatch ':\s|\s#') { return $Text }
    $pattern = [regex]'(?m)^description:[^\r\n]*'
    $quoted = "description: '" + $frontmatter.description.Replace("'", "''") + "'"
    $pattern.Replace($Text, [Text.RegularExpressions.MatchEvaluator]{ param($match) $quoted }, 1)
}

function Get-ProfileContext($Config, $spec) {
    if ($spec.schema -ne 1) { throw 'Unsupported profile catalog.' }
    $known = @($spec.groups.PSObject.Properties | ForEach-Object { $_.Value })
    $requested = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $pending = [Collections.Generic.Queue[string]]::new()
    foreach ($skill in @($spec.always) + $IncludeSkill) { $pending.Enqueue($skill) }
    # Copilot references the runner by name in its client instructions.
    if ($Config.homeEnvironmentVariable -eq 'COPILOT_HOME') { $pending.Enqueue('claude-runner') }
    foreach ($group in $spec.contexts.$Context) {
        foreach ($skill in $spec.groups.$group) { $pending.Enqueue($skill) }
    }
    while ($pending.Count) {
        $key = $pending.Dequeue()
        if ($key -cnotin $known) { throw "Unknown skill in selection: $key" }
        if (!$requested.Add($key)) { continue }
        $links = $spec.requires.PSObject.Properties[$key]
        if ($links) {
            foreach ($support in $links.Value) { $pending.Enqueue($support) }
        }
    }

    $visible = @($Config.skills | Where-Object { $requested.Contains($_) })
    $sizes = [ordered]@{ mapped = 0; visible = 0 }
    foreach ($skill in $Config.skills) {
        $fields = Get-SkillFrontmatter (Join-Path $root "skills/$skill/SKILL.md")
        $length = [Text.Encoding]::UTF8.GetByteCount("$($fields.name): $($fields.description)`n")
        $sizes.mapped += $length
        if ($requested.Contains($skill)) { $sizes.visible += $length }
    }
    $helpers = [ordered]@{}
    foreach ($adapter in $spec.adapters.PSObject.Properties) {
        if ($adapter.Name -cin $Config.skills -and !$requested.Contains($adapter.Name)) {
            $helpers[$adapter.Name] = $adapter.Value
        }
    }
    [pscustomobject]@{
        Visible = $visible
        SummaryBytes = $sizes
        Helpers = $helpers
        Unavailable = @($requested | Where-Object { $_ -cnotin $Config.skills } | Sort-Object)
        Campaign = 'orchestrate-work-campaigns' -cin $visible
    }
}

# The verified base and the owner of the current tracker can change during
# a session. Retain the original dynamic clauses in every personal selection.
function Get-ContextInstructions([string]$Text, $Selection) {
    if (!$Selection.Campaign) {
        $Text = Remove-ProfileSpan $Text '(?m)^`Start delivery campaign <tracker>`[^\n]*\n\n'
    }
    $clause = ' `compare-code`, `compare-screenshots` and `review-by-change` for interactive comparisons,'
    if ([regex]::Matches($Text, [regex]::Escape($clause)).Count -ne 1) {
        throw 'Expected one comparison clause in the compiled instructions.'
    }
    $names = @('compare-code', 'compare-screenshots', 'review-by-change' |
        Where-Object { $_ -cin $Selection.Visible } | ForEach-Object { '`' + $_ + '`' })
    if (!$names.Count) {
        $Text = $Text.Replace($clause, '')
    } elseif ($names.Count -lt 3) {
        $Text = $Text.Replace($clause, ' ' + ($names -join ' and ') + ' for interactive comparisons,')
    }
    $Text
}
