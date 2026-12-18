[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repositoryRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path

$global = Get-Content -LiteralPath (Join-Path $repositoryRoot 'global\shared.md') -Raw
$controller = Get-Content -LiteralPath (Join-Path $repositoryRoot 'skills\orchestrate-work-campaigns\SKILL.md') -Raw
$standingCoordinator = Get-Content -LiteralPath (Join-Path $repositoryRoot 'skills\orchestrate-work-campaigns\agents\claude-references\claude-code.md') -Raw
$controllerTemplate = Get-Content -LiteralPath (Join-Path $repositoryRoot 'skills\orchestrate-work-campaigns\references\controller-template.md') -Raw
$audit = Get-Content -LiteralPath (Join-Path $repositoryRoot 'skills\orchestrate-work-campaigns\references\handoff-audit-checklist.md') -Raw
$worker = Get-Content -LiteralPath (Join-Path $repositoryRoot 'skills\execute-campaign-work-item\SKILL.md') -Raw
$workerRecovery = Get-Content -LiteralPath (Join-Path $repositoryRoot 'skills\execute-campaign-work-item\references\exceptional-recovery.md') -Raw
$fixtureRoot = Join-Path $PSScriptRoot 'fixtures'
$forwardCaseFiles = @(Get-ChildItem -LiteralPath $fixtureRoot -Filter '*.md' -File -Recurse | Sort-Object FullName)
if ($forwardCaseFiles.Count -eq 0) {
    throw 'Forward-test fixtures must contain at least one Markdown file.'
}
$forwardCases = ($forwardCaseFiles | ForEach-Object {
    Get-Content -LiteralPath $_.FullName -Raw
}) -join [Environment]::NewLine

function Assert-PolicyMatch {
    param(
        [Parameter(Mandatory)][string]$Case,
        [Parameter(Mandatory)][string]$Content,
        [Parameter(Mandatory)][string]$Pattern
    )

    $normalizedContent = [regex]::Replace($Content, '\s+', ' ')
    if ($normalizedContent -notmatch $Pattern) {
        throw "Campaign policy regression in '$Case': required behavior was not found. Pattern: $Pattern"
    }
}

Assert-PolicyMatch -Case 'no publication authority stops before hidden fan-out' `
    -Content $controller `
    -Pattern '(?s)publication or review authority is absent.*finish the bounded inventory and stop.*Do not fan out implementation or accumulate hidden local commits'

Assert-PolicyMatch -Case 'short campaign trigger defaults to Ready and honors requested rollout' `
    -Content $global `
    -Pattern '(?s)Start delivery campaign <tracker>.*remote branch pushes.*draft\s+pull or merge requests.*CI monitoring.*opposite-agent review.*default endpoint is Ready\. Include merge or deployment when requested'
Assert-PolicyMatch -Case 'lead the full scope and catch omissions without reminders' `
    -Content $global `
    -Pattern 'Never substitute a mockup, pilot or prototype for the requested work.*next authorized step without waiting.*prior decisions, dependencies and actual results.*Complete missing work within scope'
Assert-PolicyMatch -Case 'clarifying scope leaves the requested work in force' `
    -Content $global `
    -Pattern 'may ask whether the user wants the full implementation, a mockup, a pilot or a prototype.*Asking leaves the original request in force.*Recommend, build or run a smaller alternative only when the user requests or chooses it'

foreach ($policy in @($controller, $controllerTemplate)) {
    if ($policy -match 'Deliver one representative pilot|After the pilot gate passes|Do not fan out before the pilot passes') {
        throw 'Campaign instructions reintroduced a default pilot gate.'
    }
    Assert-PolicyMatch -Case 'schedule independent work without an invented pilot gate' `
        -Content $policy `
        -Pattern 'launch independent delivery units.*pilot requires an explicit user request or repository rule'
    Assert-PolicyMatch -Case 'keep delivery checks for each unit' `
        -Content $policy `
        -Pattern '(For each delivery unit|Track each delivery)[^.]*draft PR/MR[^.]*\bCI\b[^.]*opposite-agent[^.]*final-head'
    Assert-PolicyMatch -Case 'resume eligible work after handoffs' `
        -Content $policy `
        -Pattern 'after each handoff.*(start|launch) newly eligible units'
    Assert-PolicyMatch -Case 'limit shared failures to affected work' `
        -Content $policy `
        -Pattern 'shared prerequisite fails.*pause further launches that depend on it until recovery is verified.*Keep blocked units visible and continue unaffected work'
}

Assert-PolicyMatch -Case 'controller accepts direct child steering' `
    -Content $controller `
    -Pattern '(?s)direct user\s+instruction.*contract delta.*supersedes stale\s+controller decisions'
Assert-PolicyMatch -Case 'worker notifies on direct steering' `
    -Content $worker `
    -Pattern '(?s)direct user instruction.*contract delta.*supersedes stale controller decisions.*Notify the controller'
Assert-PolicyMatch -Case 'audit invalidates stale controller decisions' `
    -Content $audit `
    -Pattern '(?s)later steering.*contract delta.*controller decisions.*stale'
Assert-PolicyMatch -Case 'recovery preserves direct user corrections' `
    -Content $workerRecovery `
    -Pattern '(?s)Direct user correction after audit or deferral.*Notify the controller.*invalidates'
Assert-PolicyMatch -Case 'controller audit cannot veto user product decisions' `
    -Content $controller `
    -Pattern '(?s)Audit establishes evidence and state.*does not veto or reinterpret user\s+product or architecture decisions'
Assert-PolicyMatch -Case 'audit checklist cannot veto user product decisions' `
    -Content $audit `
    -Pattern '(?s)does not veto or reinterpret.*direct user product or architecture decision'

Assert-PolicyMatch -Case 'controller never decides in the user''s name' `
    -Content $controller `
    -Pattern '(?s)Never issue a ruling, hold, or skip in the user''s name.*exact words'
Assert-PolicyMatch -Case 'controller verifies worker requests before raising them' `
    -Content $controller `
    -Pattern '(?s)request for the user is also a claim.*do not raise an answered request again'
Assert-PolicyMatch -Case 'standing coordinator relays decisions verbatim' `
    -Content $standingCoordinator `
    -Pattern '(?s)Do not decide what belongs to the user, and never present your own call as theirs.*Pass the user''s decisions to the owning session in their exact words'
Assert-PolicyMatch -Case 'standing coordinator classifies instruction scope' `
    -Content $standingCoordinator `
    -Pattern '(?s)Classify each user instruction by scope.*how you coordinate.*stays with you.*every session goes to each owning session.*single workstream goes only to its owner'
Assert-PolicyMatch -Case 'standing coordinator raises questions without blocking' `
    -Content $standingCoordinator `
    -Pattern '(?s)Raise each open question to the user in chat.*Do not block on the answer or tell the session what to do meanwhile'
Assert-PolicyMatch -Case 'standing coordinator verifies before reporting' `
    -Content $standingCoordinator `
    -Pattern '(?s)Before telling the user anything, verify it against live state.*do not raise it again'
Assert-PolicyMatch -Case 'standing coordinator files done only on confirmation' `
    -Content $standingCoordinator `
    -Pattern '(?s)File a session as done only when the user or its own latest report says it is finished'

Assert-PolicyMatch -Case 'cross-repository exact-ref reads preserve single-repository writes' `
    -Content $worker `
    -Pattern '(?s)Limit writes to the owned repository and paths.*verified exact ref or artifact from another repository.*without taking write ownership'

Assert-PolicyMatch -Case 'controller reconciles the applicable denominator' `
    -Content $controller `
    -Pattern '(?s)Reconcile applicable delivery units.*delivered.*blocked.*deferred.*omitted.*omitted\s*=\s*0'
Assert-PolicyMatch -Case 'audit reconciles every applicable delivery unit' `
    -Content $audit `
    -Pattern '(?s)every applicable delivery unit.*delivered, blocked, deferred, or omitted.*omitted\s*=\s*0'

Assert-PolicyMatch -Case 'controller blocks local-only commits at publication' `
    -Content $controller `
    -Pattern '(?s)local-only commits as blocked at\s+publication'
Assert-PolicyMatch -Case 'audit rejects local commits as delivery' `
    -Content $audit `
    -Pattern '(?s)local-only commit.*not a delivered campaign result'
Assert-PolicyMatch -Case 'worker cannot claim local-only delivery' `
    -Content $worker `
    -Pattern '(?s)local-only commit is\s+not delivered or complete delivery'

$caseCount = ([regex]::Matches($forwardCases, '(?m)^## Case \d+\b')).Count
if ($caseCount -lt 6) {
    throw "Forward-test fixture must retain at least six input-only cases; found $caseCount."
}
$answerLeakPattern = '(?im)^\s*(?:(?:#{1,6}|>|[-*+]|\d+\.)\s+)*(?:\*\*|__)?\s*(?:Expected(?:\s+(?:outcome|answer|behavior|result))?|Correct\s+behavior|Answer|Rubric|Solution)\b'
foreach ($leakSample in @(
    'Expected outcome: stop',
    '**Expected:** continue',
    '- Answer — defer',
    '### Expected outcome',
    '> **Expected:** continue',
    '1. Answer — defer'
)) {
    if ($leakSample -notmatch $answerLeakPattern) {
        throw "Forward-test answer-leak guard missed sample: $leakSample"
    }
}
if ($forwardCases -match $answerLeakPattern) {
    throw 'Forward-test fixture must not reveal expected decisions or a scoring rubric.'
}

Write-Host 'Campaign customization policy tests: OK'
exit 0
