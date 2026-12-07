[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$hook = Join-Path (Split-Path -Parent $PSScriptRoot) 'ClosingPhrase.StopHook.ps1'
$pwsh = (Get-Command pwsh -ErrorAction Stop).Source
$assertionCount = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "Assertion failed: $Message" }
    $script:assertionCount++
}

function Invoke-Hook {
    param([AllowEmptyString()][string]$InputText)
    $output = ($InputText | & $pwsh -NoProfile -ExecutionPolicy Bypass -File $hook -ManagedHookId closing-phrase-stop 2>&1 | Out-String).Trim()
    Assert-True ($LASTEXITCODE -eq 0) "The hook must always exit 0: $InputText"
    $output
}

function New-StopPayload {
    param([string]$Message, [bool]$Active = $false)
    [ordered]@{
        hook_event_name = 'Stop'; session_id = 'test-session'; stop_hook_active = $Active; last_assistant_message = $Message
    } | ConvertTo-Json -Compress
}

# Ending, the text the reason must quote, and the fix the reason must name.
$curly = 'Say ' + [char]0x201C + 'ship it' + [char]0x201D
$blocked = @(
    @('**Next:** Say "go" and I''ll merge it.', 'Say "go"', 'plain words'),
    @('**Next:** reply `merge 131` to continue.', 'reply `merge 131`', 'plain words'),
    @('Type approve 1a2b3c4 to deploy it.', 'Type approve', 'plain words'),
    @('Say the word and I''ll open the pull request.', 'Say the word', 'plain words'),
    @("$curly and I will push.", $curly, 'plain words'),
    @('**Next:** if you want, I can check the logs.', 'if you want, I can check', 'Run the check'),
    @('If you''d like, I''ll verify the rollout.', 'I''ll verify', 'Run the check'),
    @('Say if you want me to look at the failing job.', 'if you want me to look', 'Run the check'),
    @('Would you like me to verify the result?', 'Would you like me to verify', 'Run the check'),
    @('**Next:** your call on diagnosing the upload failure.', 'your call on diagnosing', 'Run the check'),
    @('I can check live if you want.', 'I can check live if you want', 'Run the check')
)
foreach ($case in $blocked) {
    $raw = Invoke-Hook (New-StopPayload $case[0])
    Assert-True ($raw -and $raw -notmatch '[^\x20-\x7E]') "A block must be one line of ASCII JSON: $($case[0])"
    $result = $raw | ConvertFrom-Json
    Assert-True ($result.decision -eq 'block') "This ending should be blocked: $($case[0])"
    Assert-True ($result.reason.Contains($case[1])) "The reason should quote the matched text '$($case[1])': $($result.reason)"
    Assert-True ($result.reason.Contains($case[2])) "The reason should say what to do ('$($case[2])'): $($result.reason)"
    Assert-True ($result.reason.Contains('instead of repeating the full message')) "The reason should tell the agent not to repeat the full message: $($result.reason)"
    Assert-True (@($result.PSObject.Properties.Name).Count -eq 2) 'A block carries only decision and reason.'
}

# Plain decisions, reported speech, offers of other work, and text before the last 500 characters pass.
$allowed = @(
    'Should I merge pull request 131? I recommend yes.',
    'Both tickets still say "Not ready" in the tracker.',
    'When the reviewer answers and you say go, I deliver the change.',
    'Sign in on the opened tab, then reply "ready".',
    '**Next:** your call on whether to restart now; I recommend waiting.',
    'If you want, I can open the pull request.',
    'Tell me if you want me to post the comment.',
    'What would you like me to inspect or change?',
    ('Say "go" and I''ll merge it. ' + ('The rest of this long report follows. ' * 20))
)
foreach ($ending in $allowed) {
    Assert-True ((Invoke-Hook (New-StopPayload $ending)) -eq '') "This ending should pass: $ending"
}

# A stop that a hook already continued, and every malformed input, must pass silently.
$message = '"last_assistant_message":"Say \"go\" and I will merge it."'
$silent = @(
    (New-StopPayload 'Say "go" and I''ll merge it.' -Active $true),
    '',
    'not json',
    '[]',
    '{}',
    '{"hook_event_name":"Stop","stop_hook_active":false}',
    '{"hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":null}',
    '{"hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":{"text":"Say \"go\" now."}}',
    "{`"hook_event_name`":`"Stop`",$message}",
    "{`"hook_event_name`":`"Stop`",`"stop_hook_active`":`"false`",$message}",
    "{`"hook_event_name`":`"SubagentStop`",`"stop_hook_active`":false,$message}",
    "{`"hook_event_name`":[],`"stop_hook_active`":false,$message}",
    "{`"hook_event_name`":[`"Stop`"],`"stop_hook_active`":false,$message}",
    "[{`"hook_event_name`":`"Stop`",`"stop_hook_active`":false,$message}]"
)
Assert-True ((Invoke-Hook "{`"hook_event_name`":`"Stop`",`"stop_hook_active`":false,$message}") -match '"decision":"block"') `
    'The hand-written payload shape should block when nothing is wrong with it.'
foreach ($inputText in $silent) {
    Assert-True ((Invoke-Hook $inputText) -eq '') "This input must not block or print anything: $inputText"
}

# Footer consistency checks (evaluated on the full fence-stripped message).
$archiveContradiction = @"
This session is finished and can be archived.

**Done:** Opened PR #12 with the implementation.
**Not done:** PR #12 CI checks
**Next:** Waiting on: PR #12 CI checks.
"@

$archiveContradictionLong = "This session is finished and can be archived.`n`n" +
    ("**Done:** " + ('Completed step details. ' * 70)) + "`n" +
    "**Not done:** PR #12 CI checks`n" +
    "**Next:** Waiting on: PR #12 CI checks."

$nextContradictionLongDone = ("**Done:** " + ('A' * 1600)) + "`n" +
    "**Not done:** CI`n" +
    "**Next:** no further action required"

$archiveContradictionUnanchored = @"
PR merged, so the session is finished and can be archived.

**Done:** Merged PR #12.
**Not done:** CI
**Next:** Waiting on: CI.
"@

$nextContradiction = @"
**Done:** Opened PR #12 with the implementation.
**Not done:** PR #12 CI checks
**Next:** no further action required
"@

$nextContradictionPunct = @"
**Done:** Opened PR #12 with the implementation.
**Not done:** Verify release notes
**Next:** No further action required.
"@

$multilineNextContradiction = @"
**Done:** Opened PR #12 with the implementation.
**Not done:**
- PR #12 CI
**Next:** no further action required
"@

$multilineArchiveContradiction = @"
This session is finished and can be archived.

**Done:** Opened PR #12 with the implementation.
**Not done:**
- PR #12 CI
**Next:** Waiting on: PR #12 CI
"@

$archiveContradictionWithMerged = @"
With PR #12 merged, this session is finished and can be archived.

**Done:** Merged PR #12.
**Not done:** Verify production deployment
**Next:** Waiting on: production deployment
"@

$archiveContradictionWithoutMidSentence = @"
Merged without waiting for CI, so this session is finished and can be archived.

**Done:** Merged PR #12.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@

$archiveContradictionProvidedVerb = @"
I provided the report, so this session is finished and can be archived.

**Done:** Shared report.
**Not done:** Follow-up cleanup
**Next:** Need from you: confirm cleanup
"@

$archiveContradictionWithDeadCodeRemoved = @"
With the dead code removed, this session is finished and can be archived.

**Done:** Removed dead code.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@

$archiveContradictionWithFlakySkipped = @"
With the flaky test skipped, this session is finished and can be archived.

**Done:** Skipped flaky test.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@

$archiveContradictionWithNothingExcluded = @"
With nothing excluded, this session is finished and can be archived.

**Done:** Checked scope.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@

$archiveContradictionWithoutFurtherChanges = @"
Without further changes needed, this session is finished and can be archived.

**Done:** Reviewed diff.
**Not done:** Verify production deployment
**Next:** Waiting on: production deployment
"@

$archiveContradictionWithoutBlockersLeft = @"
Without any blockers left, this session is finished and can be archived.

**Done:** Cleared blockers.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@

$archiveContradictionProvidedFragment = @"
Provided the report, so this session is finished and can be archived.

**Done:** Shared report.
**Not done:** Follow-up cleanup
**Next:** Need from you: confirm cleanup
"@

$footerBlocked = @(
    @($archiveContradiction, 'PR #12 CI checks', 'Reconcile the contradiction'),
    @($archiveContradictionLong, 'PR #12 CI checks', 'Reconcile the contradiction'),
    @($nextContradictionLongDone, 'CI', 'no further action required'),
    @($archiveContradictionUnanchored, 'CI', 'Reconcile the contradiction'),
    @($nextContradiction, 'PR #12 CI checks', 'no further action required'),
    @($nextContradictionPunct, 'Verify release notes', 'no further action required'),
    @($multilineNextContradiction, 'PR #12 CI', 'no further action required'),
    @($multilineArchiveContradiction, 'PR #12 CI', 'Reconcile the contradiction'),
    @($archiveContradictionWithMerged, 'Verify production deployment', 'Reconcile the contradiction'),
    @($archiveContradictionWithoutMidSentence, 'PR #12 CI', 'Reconcile the contradiction'),
    @($archiveContradictionProvidedVerb, 'Follow-up cleanup', 'Reconcile the contradiction'),
    @($archiveContradictionWithDeadCodeRemoved, 'PR #12 CI', 'Reconcile the contradiction'),
    @($archiveContradictionWithFlakySkipped, 'PR #12 CI', 'Reconcile the contradiction'),
    @($archiveContradictionWithNothingExcluded, 'PR #12 CI', 'Reconcile the contradiction'),
    @($archiveContradictionWithoutFurtherChanges, 'Verify production deployment', 'Reconcile the contradiction'),
    @($archiveContradictionWithoutBlockersLeft, 'PR #12 CI', 'Reconcile the contradiction'),
    @($archiveContradictionProvidedFragment, 'Follow-up cleanup', 'Reconcile the contradiction')
)
foreach ($case in $footerBlocked) {
    $raw = Invoke-Hook (New-StopPayload $case[0])
    Assert-True ($raw -and $raw -notmatch '[^\x20-\x7E]') "Footer contradiction block must be one line of ASCII JSON: $($case[0])"
    $result = $raw | ConvertFrom-Json
    Assert-True ($result.decision -eq 'block') "Footer contradiction should be blocked: $($case[0])"
    Assert-True ($result.reason.Contains($case[1])) "Footer contradiction reason should mention '$($case[1])': $($result.reason)"
    Assert-True ($result.reason.Contains($case[2])) "Footer contradiction reason should mention '$($case[2])': $($result.reason)"
    Assert-True ($result.reason.Contains('instead of repeating the full message')) "Footer contradiction reason should tell the agent not to repeat the full message: $($result.reason)"
    Assert-True (@($result.PSObject.Properties.Name).Count -eq 2) 'A footer contradiction block carries only decision and reason.'
}

$footerAllowed = @(
    @"
The session is finished and can be archived.

**Done:** Merged PR #12 and cleaned up local branches.
**Not done:** nothing
**Next:** no further action required
"@,
    @"
The session is finished and can be archived.

**Done:** Merged PR #12 and cleaned up local branches.
**Not done:** Nothing.
**Next:** No further action required.
"@,
    @"
**Done:** Pushed PR #12.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@,
    @"
Once CI passes, I will say the session is finished and can be archived.

**Done:** Pushed PR #12.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@,
    @"
If CI passes, this session is finished and can be archived.

**Done:** Pushed PR #12.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@,
    @"
When review finishes, the session is finished and can be archived.

**Done:** Pushed PR #12.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@,
    @"
Do not say "the session is finished and can be archived" yet.

**Done:** Pushed PR #12.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@,
    @"
"This session is finished and can be archived."

**Done:** Pushed PR #12.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@,
    @"
``This session is finished and can be archived.``

**Done:** Pushed PR #12.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@,
    @"
``````markdown
This session is finished and can be archived.
``````

**Done:** Pushed PR #12.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@,
    @"
~~~text
This session is finished and can be archived.
~~~

**Done:** Pushed PR #12.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@,
    @"
> This session is finished and can be archived.

**Done:** Pushed PR #12.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@,
    @"
The session is finished and can be archived once CI passes.

**Done:** Pushed PR #12.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@,
    @"
This session is finished and can be archived.

Actually, CI is still running on PR #12.

**Done:** Pushed PR #12.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@,
    @"
I cannot confirm the session is finished and can be archived.

**Done:** Pushed PR #12.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@,
    @"
I can't say the session is finished and can be archived yet.

**Done:** Pushed PR #12.
**Not done:** PR #12 CI
**Next:** Waiting on: PR #12 CI
"@,
    @"
I recommend dropping that check from this session. With it dropped, this session is finished and can be archived.

**Done:** Answered from today's checks.
**Not done:** Remaining scheduled run checks
**Next:** Need from you: whether to drop the remaining checks or keep this session open.
"@,
    @"
With those follow-ups parked for later, the session is finished and can be archived.

**Done:** Delivered the PR.
**Not done:** Follow-up checks
**Next:** Need from you: confirm parking follow-up checks.
"@,
    @"
Without that check, this session is finished and can be archived.

**Done:** Verified merge.
**Not done:** Scheduled run check
**Next:** Need from you: whether to drop the scheduled run check.
"@,
    @"
Assuming you drop that check, this session is finished and can be archived.

**Done:** Verified merge.
**Not done:** Scheduled run check
**Next:** Need from you: whether to drop the scheduled run check.
"@,
    @"
Provided that you drop it, the session is finished and can be archived.

**Done:** Verified merge.
**Not done:** Scheduled run check
**Next:** Need from you: whether to drop the scheduled run check.
"@,
    @"
Provided you drop that check, this session is finished and can be archived.

**Done:** Verified merge.
**Not done:** Scheduled run check
**Next:** Need from you: whether to drop the scheduled run check.
"@,
    @"
- Assuming you drop that check, this session is finished and can be archived.

**Done:** Verified merge.
**Not done:** Scheduled run check
**Next:** Need from you: whether to drop the scheduled run check.
"@,
    @"
**With it dropped**, this session is finished and can be archived.

**Done:** Verified merge.
**Not done:** Scheduled run check
**Next:** Need from you: whether to drop the scheduled run check.
"@
)
foreach ($ending in $footerAllowed) {
    Assert-True ((Invoke-Hook (New-StopPayload $ending)) -eq '') "Consistent footer should pass: $ending"
}

# stop_hook_active: true bypasses both footer contradiction checks.
Assert-True ((Invoke-Hook (New-StopPayload $archiveContradiction -Active $true)) -eq '') 'Archive contradiction must pass when stop_hook_active is true.'
Assert-True ((Invoke-Hook (New-StopPayload $nextContradiction -Active $true)) -eq '') 'Next contradiction must pass when stop_hook_active is true.'

[pscustomobject]@{ result = 'passed'; assertions = $assertionCount } | ConvertTo-Json
