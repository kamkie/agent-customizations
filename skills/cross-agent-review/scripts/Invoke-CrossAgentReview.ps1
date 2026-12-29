#Requires -Version 7
<#
.SYNOPSIS
Run one cross-agent review round against a committed range.

.DESCRIPTION
Resolves and pins the review range, invokes the opposite engine's reviewer, and
fails the round rather than reporting a review that did not happen.

For to-claude, every round runs a prompt-driven, read-only review over
base..HEAD so the reviewer always receives the focus file, goal-fit criteria,
and vote request. An omitted base or -FullChange reviews the full committed
change; an explicit base without -FullChange scopes the prompt to an
incremental repair range.

The reviewer's own output goes to stderr; stdout carries exactly one JSON object
describing the round, so a caller can parse the range that was actually
reviewed. Judgment - triage, fixes, and the round decision - stays with the
calling agent.

Exit codes: 0 reviewed, 1 round failed, 2 invalid invocation.

Arguments are parsed by hand rather than through a param() block. PowerShell's
parameter binder runs before any script code, so with binding enabled `-?`
printed syntax help to stdout and exited 0 - claiming a completed review that
never ran and breaking the machine-readable stdout contract. Binding also
accepted an unlabelled trailing SHA into -Base, reviewing a range the caller
never asked for. The Bash entrypoint delegates here to keep one parser and one
review-routing implementation.

Both long and PowerShell-style spellings are accepted: -Direction and
--direction are equivalent.
#>

$ErrorActionPreference = 'Stop'

function Show-Usage {
    @'
Usage: Invoke-CrossAgentReview.ps1 -Direction <to-codex|to-claude> -FocusFile <path>
                                   [-Base <ref>] [-FullChange] [-NoPr] [-ModelAlias <alias>]
                                   [-ExactModel <id>] [-Effort <level>]
'@ | ForEach-Object { [Console]::Error.WriteLine($_) }
}

function Exit-Invalid { param([string]$Message) Write-Error $Message -ErrorAction Continue; Show-Usage; exit 2 }
function Exit-Failed { param([string]$Message) Write-Error $Message -ErrorAction Continue; exit 1 }

function Assert-Dependency {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Purpose)
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        Exit-Failed "Missing dependency '$Name', required for $Purpose."
    }
}

function Invoke-CheckedGit {
    param([Parameter(Mandatory)][string[]]$GitArguments, [Parameter(Mandatory)][string]$FailureMessage)
    $value = & git @GitArguments
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($value)) { Exit-Failed $FailureMessage }
    return ($value | Select-Object -First 1).Trim()
}

function Assert-PullRequestHead {
    param([Parameter(Mandatory)][int]$Number, [Parameter(Mandatory)][string]$ExpectedHead)
    $prHead = & gh pr view $Number --json headRefOid --jq .headRefOid
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($prHead)) { Exit-Failed 'Cannot read the pull request head.' }
    $prHead = $prHead.Trim()
    if ($prHead -ne $ExpectedHead) {
        Exit-Failed "Pull request head is $prHead, not the reviewed head $ExpectedHead. Push the reviewed head, or rerun against the pull request's head."
    }
}

function New-ClaudeReviewPrompt {
    param(
        [Parameter(Mandatory)][string]$ReviewBase,
        [Parameter(Mandatory)][string]$ReviewHead,
        [Parameter(Mandatory)][string]$Focus,
        [switch]$FullChange
    )

    $promptPath = Join-Path ([IO.Path]::GetTempPath()) (
        'cross-agent-review-{0}-{1}.md' -f $PID, [guid]::NewGuid().ToString('N')
    )
    if ($FullChange) {
        $prompt = @"
You are performing an adversarial review of a committed change.

Review: $ReviewBase..$ReviewHead

Intent, goal, and carried findings:
$Focus

Scope rules:
- Start with ``git diff --find-renames --unified=80 $ReviewBase..$ReviewHead``.
- Read unchanged code as context to verify callers, preserved behavior, and goal fit.
- Check both code defects and goal fit against the stated intent: omitted or silently deferred requirements, hardcoded examples or narrow heuristics that fail on paraphrases or unseen realistic inputs, scope cuts that leave the workflow unusable, and unintended changes to existing behavior.
- Report a finding only when this change introduces the defect or fails to meet the stated intent.
- If the reported file:line is unchanged, name the exact changed line or omission that puts it in scope.
- Do not report unrelated pre-existing behavior, formatting, style, or speculative wording interpretations without a concrete behavioral failure.
- If the change introduces no defensible defect or goal-fit failure, report no findings.
- Recommend another round only for concrete defects, goal-fit gaps, or meaningful risk introduced by this change.

You are review-only. Do not modify files.

For each finding give:
1. file:line
2. severity: critical, high, medium, or low
3. confidence: 0.0 to 1.0
4. one sentence stating the defect
5. a concrete failure scenario
6. the changed line, omission, or carried finding that puts it in scope
7. a concrete recommendation

Finish with one line:
ANOTHER ROUND: yes or no, and one sentence of justification.
"@
    } else {
        $prompt = @"
You are performing an adversarial review of one committed repair range.

Review only: $ReviewBase..$ReviewHead

Intent and carried findings:
$Focus

Scope rules:
- Start with ``git diff --find-renames --unified=80 $ReviewBase..$ReviewHead``.
- Read unchanged code only as context for the changed range.
- Verify that each repair fixes the underlying defect class rather than only the cited example, without introducing regressions or dropping requirements.
- Report a new finding only when the defect is introduced by this range.
- If the reported file:line is unchanged, name the exact changed line that causes the defect.
- You may discuss an older finding only when it is explicitly carried above.
- Do not re-review the pull request, earlier commits, or unrelated pre-existing behavior.
- If the range introduces no defensible defect, report no findings.
- Do not report formatting, style, or speculative wording interpretations without a concrete behavioral failure.
- Recommend another round only for behavior changes or meaningful risk introduced by repairs.

You are review-only. Do not modify files.

For each finding give:
1. file:line
2. severity: critical, high, medium, or low
3. confidence: 0.0 to 1.0
4. one sentence stating the defect
5. a concrete failure scenario
6. the changed line or carried finding that puts it in scope
7. a concrete recommendation

Finish with one line:
ANOTHER ROUND: yes or no, and one sentence of justification.
"@
    }
    [IO.File]::WriteAllText($promptPath, $prompt, [Text.UTF8Encoding]::new($false))
    return $promptPath
}

# --- invocation validation (exit 2) ------------------------------------------
$Direction = ''
$FocusFile = ''
$Base = ''
$ModelAlias = 'opus'
$Effort = 'medium'
$ExactModel = ''
$FullChange = $false
$NoPr = $false
$verdict = $null

# Only these exact spellings are options. An earlier version normalised tokens
# by deleting every internal hyphen, which made undocumented spellings such as
# --b-a-s-e equivalent to --base: PowerShell then ran the review against a range
# the caller never named while the shell rejected the same token. Match
# literally; a hashtable lookup is case-insensitive, nothing else is tolerated.
$optionNames = @{
    '-Direction'   = 'direction'; '--direction'   = 'direction'
    '-FocusFile'   = 'focusfile'; '--focus-file'  = 'focusfile'
    '-Base'        = 'base';      '--base'        = 'base'
    '-ModelAlias'  = 'modelalias'; '--model-alias' = 'modelalias'
    '-Effort'      = 'effort';    '--effort'      = 'effort'
    '-ExactModel'  = 'exactmodel'; '--exact-model' = 'exactmodel'
}
$switchNames = @{
    '-FullChange' = 'fullchange'; '--full-change' = 'fullchange'
    '-NoPr' = 'nopr'; '--no-pr' = 'nopr'
}

$index = 0
while ($index -lt $args.Count) {
    $token = [string]$args[$index]

    if ($token -in @('-?', '-h', '--help')) { Show-Usage; exit 2 }
    if ($switchNames.ContainsKey($token)) {
        switch ($switchNames[$token]) {
            'fullchange' { $FullChange = $true }
            'nopr'       { $NoPr = $true }
        }
        $index += 1
        continue
    }
    if (-not $optionNames.ContainsKey($token)) { Exit-Invalid "Unknown argument: $token" }
    # Validate arity before consuming the value, so a trailing option reports
    # usage instead of silently binding nothing.
    if ($index + 1 -ge $args.Count) { Exit-Invalid "Option $token requires a value." }

    $value = [string]$args[$index + 1]
    switch ($optionNames[$token]) {
        'direction'  { $Direction = $value }
        'focusfile'  { $FocusFile = $value }
        'base'       { $Base = $value }
        'modelalias' { $ModelAlias = $value }
        'effort'     { $Effort = $value }
        'exactmodel' { $ExactModel = $value }
    }
    $index += 2
}

$Direction = $Direction.ToLowerInvariant()
if ($Direction -notin @('to-codex', 'to-claude')) { Exit-Invalid 'Direction must be to-codex or to-claude.' }
if ([string]::IsNullOrWhiteSpace($FocusFile)) { Exit-Invalid 'A focus file is required.' }
if (-not (Test-Path -LiteralPath $FocusFile -PathType Leaf)) { Exit-Invalid "Focus file not found: $FocusFile" }
$focus = (Get-Content -LiteralPath $FocusFile -Raw).Trim()
if ([string]::IsNullOrWhiteSpace($focus)) { Exit-Invalid 'The focus file is empty. State the change intent at minimum.' }
$baseWasSupplied = -not [string]::IsNullOrWhiteSpace($Base)

# --- preflight, in the same order as the shell implementation ----------------
Assert-Dependency -Name 'git' -Purpose 'range resolution'
if ($Direction -eq 'to-codex') {
    Assert-Dependency -Name 'node' -Purpose 'the Codex review script'
} elseif (-not $NoPr) {
    Assert-Dependency -Name 'gh' -Purpose 'pull-request head verification'
}

$repo = Invoke-CheckedGit @('rev-parse', '--show-toplevel') 'Not inside a Git repository. Run from the target repository.'

$dirty = & git status --porcelain
if ($LASTEXITCODE -ne 0) { Exit-Failed 'Cannot read the working tree state; refusing to assume it is clean.' }
if (-not [string]::IsNullOrWhiteSpace($dirty)) {
    Exit-Failed 'Uncommitted changes present. Review runs on committed state; commit first.'
}

$reviewHead = Invoke-CheckedGit @('rev-parse', 'HEAD') 'Cannot resolve HEAD.'
$pullRequest = 0
$prBaseRef = ''
$runner = ''

if ($Direction -eq 'to-claude') {
    $installedSkillsRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $installedHome = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath((Split-Path -Parent $installedSkillsRoot)))
    $codexHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
    $copilotHome = if ($env:COPILOT_HOME) { $env:COPILOT_HOME } else { Join-Path $HOME '.copilot' }
    $antigravityConfigDir = if ($env:ANTIGRAVITY_CONFIG_DIR) { $env:ANTIGRAVITY_CONFIG_DIR } else { Join-Path $HOME '.gemini/config' }
    $antigravityPluginHome = Join-Path $antigravityConfigDir 'plugins/agent-customizations'
    $normalizedAgentHomes = @($codexHome, $copilotHome, $antigravityPluginHome, $antigravityConfigDir) | ForEach-Object {
        [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($_))
    }
    $runnerCandidates = @(
        if ((Split-Path -Leaf $installedSkillsRoot) -eq 'skills' -and
            @($normalizedAgentHomes | Where-Object { $installedHome.Equals($_, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0) {
            Join-Path $installedSkillsRoot 'claude-runner/scripts/Invoke-ClaudeRunner.ps1'
        }
        if ($env:CODEX_HOME) { Join-Path $env:CODEX_HOME 'skills/claude-runner/scripts/Invoke-ClaudeRunner.ps1' }
        if ($env:COPILOT_HOME) { Join-Path $env:COPILOT_HOME 'skills/claude-runner/scripts/Invoke-ClaudeRunner.ps1' }
        if ($env:ANTIGRAVITY_CONFIG_DIR) {
            Join-Path $env:ANTIGRAVITY_CONFIG_DIR 'plugins/agent-customizations/skills/claude-runner/scripts/Invoke-ClaudeRunner.ps1'
            Join-Path $env:ANTIGRAVITY_CONFIG_DIR 'skills/claude-runner/scripts/Invoke-ClaudeRunner.ps1'
        }
        Join-Path $codexHome 'skills/claude-runner/scripts/Invoke-ClaudeRunner.ps1'
        Join-Path $copilotHome 'skills/claude-runner/scripts/Invoke-ClaudeRunner.ps1'
        Join-Path $antigravityPluginHome 'skills/claude-runner/scripts/Invoke-ClaudeRunner.ps1'
    )
    $runner = $runnerCandidates | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1
    if (-not $runner) {
        Exit-Failed 'Install the claude-runner skill before a cross-agent review.'
    }

    if (-not $NoPr) {
        $prInfoRaw = & gh pr view --json 'number,baseRefName'
        if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($prInfoRaw)) {
            Exit-Failed 'Cannot find an open pull request for this branch; open the PR for head verification or pass -NoPr for a bare branch.'
        }
        $prInfo = $prInfoRaw | ConvertFrom-Json
        if (-not $prInfo.number) {
            Exit-Failed 'Cannot read the pull request number; open the PR for head verification or pass -NoPr for a bare branch.'
        }
        $pullRequest = [int]$prInfo.number
        $prBaseRef = [string]$prInfo.baseRefName

        # The reviewer reads the pull request's remote head, so a local HEAD check
        # alone would miss unpushed repairs or another actor's push.
        Assert-PullRequestHead -Number $pullRequest -ExpectedHead $reviewHead
    }
}

if ([string]::IsNullOrWhiteSpace($Base)) {
    if (-not [string]::IsNullOrWhiteSpace($prBaseRef)) {
        $null = Invoke-CheckedGit @('rev-parse', '--verify', "refs/remotes/origin/$prBaseRef") `
            "Fetch origin/$prBaseRef or pass -Base explicitly."
        $reviewBase = Invoke-CheckedGit @('merge-base', "refs/remotes/origin/$prBaseRef", 'HEAD') `
            "No merge base between origin/$prBaseRef and HEAD."
    } else {
        $defaultRef = Invoke-CheckedGit @('symbolic-ref', '--quiet', '--short', 'refs/remotes/origin/HEAD') `
            'Cannot resolve the default branch. Pass -Base explicitly instead of guessing a name.'
        $defaultBranch = $defaultRef -replace '^origin/', ''
        $reviewBase = Invoke-CheckedGit @('merge-base', "origin/$defaultBranch", 'HEAD') `
            "No merge base between origin/$defaultBranch and HEAD."
    }
} else {
    $reviewBase = Invoke-CheckedGit @('rev-parse', '--verify', "$Base^{commit}") "Cannot resolve base ref: $Base"
}

if ($reviewBase -eq $reviewHead) { Exit-Failed 'Nothing committed to review in this range.' }

$reviewScope = 'range'

if ($Direction -eq 'to-codex') {
    # Prefer a sibling installed in the same agent home. A repository checkout
    # is not trusted to supply the reviewer that judges it.
    $claudeHome = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME '.claude' }
    $copilotHome = if ($env:COPILOT_HOME) { $env:COPILOT_HOME } else { Join-Path $HOME '.copilot' }
    $antigravityConfigDir = if ($env:ANTIGRAVITY_CONFIG_DIR) { $env:ANTIGRAVITY_CONFIG_DIR } else { Join-Path $HOME '.gemini/config' }
    $skillRoots = @($claudeHome, $copilotHome, (Join-Path $antigravityConfigDir 'plugins/agent-customizations'), $antigravityConfigDir) |
        ForEach-Object { [IO.Path]::GetFullPath((Join-Path $_ 'skills')) }
    $ownRoot = [IO.Path]::GetFullPath((Split-Path -Parent (Split-Path -Parent $PSScriptRoot)))
    $reviewScript = @($skillRoots | Where-Object { $_ -eq $ownRoot }) + $skillRoots |
        ForEach-Object { Join-Path $_ 'codex-app-review/scripts/codex-app-review.mjs' } |
        Where-Object {
            if (-not (Test-Path -LiteralPath $_ -PathType Leaf)) { return $false }
            # An agent home, or a link in one, can lead into the checkout.
            $real = & node -p 'const f=require("node:fs"),p=require("node:path"),[r,s]=process.argv.slice(1).map(x=>f.realpathSync.native(x)),d=p.relative(r,s);p.isAbsolute(d)||d.split(p.sep)[0]===".."' $repo $_
            $real -eq 'true'
        } | Select-Object -First 1
    if (-not $reviewScript) { Exit-Failed 'Install the codex-app-review skill outside the reviewed checkout before reviewing with Codex.' }

    $reviewArguments = @($reviewScript, '--cwd', $repo, '--base', $reviewBase,
        '--focus-file', (Resolve-Path -LiteralPath $FocusFile).ProviderPath, '--client-name', 'cross-agent-review', '--json')
    if ($ExactModel) { $reviewArguments += @('--model', $ExactModel) }
    # Keep progress live on stderr and parse the final report separately.
    $diagnostics = [Collections.Generic.List[string]]::new()
    $reply = & node @reviewArguments 2>&1 |
        ForEach-Object {
            if ($_ -is [Management.Automation.ErrorRecord]) {
                $line = [string]$_
                [Console]::Error.WriteLine($line)
                $diagnostics.Add($line)
            } else { $_ }
        }
    $reviewerExit = $LASTEXITCODE
    if ($reviewerExit -eq 0) {
        try { $report = $reply | Out-String | ConvertFrom-Json } catch { Exit-Failed 'Codex returned no valid review report.' }
        $verdict = [string]$report.reviewText
        if ($report.status -ne 'completed' -or [string]::IsNullOrWhiteSpace($verdict)) {
            Exit-Failed 'Codex returned no valid review verdict.'
        }
        if ($report.base -ne $reviewBase -or $report.head -ne $reviewHead) {
            Exit-Failed 'Codex reviewed a different range. Discard this round.'
        }
        [Console]::Error.WriteLine($verdict)
    } else {
        # codex-app-review ends every failed run with its complete cause.
        $log = $diagnostics -join "`n"
        $cause = if ($log -match '(?ms)^\[codex-app-review\] Failed: (.+)\z') { $Matches[1] }
            else { ($diagnostics | Where-Object { $_ -notmatch '^\[codex-app-review\] ' }) -join "`n" }
        @{transportError = $cause.Trim()} | ConvertTo-Json -Compress
    }
} else {
    $modelOptions = if ($ExactModel) { @{ ExactModel = $ExactModel } } else { @{ ModelAlias = $ModelAlias } }
    $isFullChange = $FullChange -or (-not $baseWasSupplied)
    $reviewScope = if ($isFullChange) { 'full-change' } else { 'range' }
    $reviewPrompt = New-ClaudeReviewPrompt -ReviewBase $reviewBase -ReviewHead $reviewHead -Focus $focus -FullChange:$isFullChange
    $reviewAllowedTools = @(
        'Read', 'Glob', 'Grep',
        'Bash(git diff *)', 'Bash(git log *)', 'Bash(git rev-parse *)', 'Bash(git show *)', 'Bash(git status *)',
        'PowerShell(git diff *)', 'PowerShell(git log *)', 'PowerShell(git rev-parse *)',
        'PowerShell(git show *)', 'PowerShell(git status *)'
    )
    if (-not $NoPr) {
        $reviewAllowedTools += @(
            'Bash(gh pr view *)', 'Bash(gh pr diff *)',
            'PowerShell(gh pr view *)', 'PowerShell(gh pr diff *)'
        )
    }
    $sessionName = if ($pullRequest -gt 0) {
        if ($isFullChange) { "review-pr-$pullRequest" } else { "review-pr-$pullRequest-range" }
    } elseif ($isFullChange) {
        'review-full'
    } else {
        'review-range'
    }
    # Claude Desktop hides transcripts marked with the `claude -p` default,
    # sdk-cli. Name the real origin so the review appears in its session list.
    $previousEntrypoint = $env:CLAUDE_CODE_ENTRYPOINT
    try {
        $env:CLAUDE_CODE_ENTRYPOINT = 'cross-agent-review'
        & $runner -WorkingDirectory $repo -PromptFile $reviewPrompt @modelOptions -Effort $Effort `
            -PermissionMode dontAsk -AllowedTools $reviewAllowedTools -Name $sessionName *>&1 |
            ForEach-Object { [Console]::Error.WriteLine([string]$_) }
        $reviewerExit = $LASTEXITCODE
    } finally {
        if ($null -eq $previousEntrypoint) {
            Remove-Item Env:CLAUDE_CODE_ENTRYPOINT -ErrorAction SilentlyContinue
        } else {
            $env:CLAUDE_CODE_ENTRYPOINT = $previousEntrypoint
        }
        Remove-Item -LiteralPath $reviewPrompt -Force -ErrorAction SilentlyContinue
    }
}

# Check the reviewer's status before any other command runs: a later failure
# would otherwise report the wrong cause and hide a timeout, crash, or auth
# failure. A called script returning nonzero does not stop its caller.
if ($reviewerExit -ne 0) {
    Exit-Failed "The reviewer exited with $reviewerExit. No review was produced; this round does not count."
}

if ($Direction -eq 'to-claude' -and -not $NoPr) { Assert-PullRequestHead -Number $pullRequest -ExpectedHead $reviewHead }

$currentHead = Invoke-CheckedGit @('rev-parse', 'HEAD') 'Cannot resolve HEAD.'
if ($currentHead -ne $reviewHead) {
    Exit-Failed 'HEAD moved during the review. Discard this round and rerun it against the new head.'
}

[pscustomobject]@{
    direction    = $Direction
    repository   = $repo
    base         = $reviewBase
    head         = $reviewHead
    scope        = $reviewScope
    pullRequest  = $pullRequest
    reviewerExit = $reviewerExit
    verdict      = $verdict
    result       = 'reviewed'
} | ConvertTo-Json -Depth 3 -Compress:$false
