[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../scripts/AgentCustomization.Common.ps1')
$repositoryRoot = Get-CustomizationRepositoryRoot
$temporaryRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
$sandbox = Join-Path $temporaryRoot ('markdown-links-test-' + [guid]::NewGuid().ToString('N'))
$assertions = 0
function Assert-True($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
    $script:assertions++
}

try {
    Write-Host 'Markdown links: testing file link resolution and code examples'
    $document = Join-Path $sandbox 'nested/source.md'
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $document)
    $null = New-Item -ItemType Directory -Path (Join-Path (Split-Path -Parent $document) 'references')
    foreach ($name in @('existing.md', 'reference notes.md', 'hash#name.md', 'amp&name.md')) {
        [IO.File]::WriteAllText((Join-Path (Split-Path -Parent $document) $name), "# Fixture`n`n## Section`n")
    }
    [IO.File]::WriteAllText((Join-Path $sandbox 'parent.md'), '# Parent')
    $content = @'
[valid](existing.md)
[parent](../parent.md)
[directory](references/)
[spaces](<reference notes.md>)
[encoded](reference%20notes.md)
[fragment](existing.md#not-a-real-heading)
[hash filename](hash%23name.md#section)
[HTML entity](amp&name.md)
<a href='existing.md'>single-quoted valid HTML</a>
[external](https://example.invalid/not-requested)
[protocol-relative](//example.invalid/not-requested)
[custom scheme](app://example)
[heading](#not-a-real-heading)
`[inline example](missing-inline.md)`
```markdown
[fenced example](missing-fenced.md)
```
~~~markdown
[tilde-fenced example](missing-tilde.md)
~~~
'@
    [IO.File]::WriteAllText($document, $content)
    Assert-True (@(Get-MissingMarkdownFileLink -Path $document).Count -eq 0) 'Valid links or code examples produced missing-file findings.'
    [IO.File]::AppendAllText($document, "`n[missing](missing.md#section)`n[missing reference][ref]`n<a href='agents/claude-references/claude-code.md'>single-quoted missing</a>`n`n[ref]: missing-reference.md`n")
    $missing = @(Get-MissingMarkdownFileLink -Path $document)
    Assert-True ($missing.Count -eq 3) 'Missing inline, reference-style, and single-quoted HTML links were not all detected.'
    Assert-True ($missing[0].Source -eq $document -and $missing[0].Target -eq 'missing.md') 'Missing-link finding did not identify its source and file target.'
    Assert-True ($missing[1].Target -eq 'missing-reference.md') 'Reference-style target was not resolved.'
    Assert-True ($missing[2].Target -eq 'agents/claude-references/claude-code.md') 'Single-quoted HTML href target was not detected.'

    Write-Host 'Markdown links: testing anchor link resolution'
    $anchorDoc = Join-Path $sandbox 'nested/anchors.md'
    $anchorContent = @'
# Anchor Source

## 1. First Step

## Alpha & Beta

## Repeated

## Repeated

[self numbered](#1-first-step)
[self gfm ampersand](#alpha--beta)
[self markdig ampersand](#alpha-beta)
[self duplicate](#repeated-1)
[cross-file](existing.md#section)
<a href='#1-first-step'>single-quoted valid self</a>
<a href='existing.md#section'>single-quoted valid cross</a>
[encoded hash file](hash%23name.md#section)
[external anchor](https://example.invalid/page#missing)
`[inline anchor](#missing-inline)`
```markdown
[fenced anchor](#missing-fenced)
```
'@
    [IO.File]::WriteAllText($anchorDoc, $anchorContent)
    Assert-True (@(Get-MissingMarkdownAnchorLink -Path $anchorDoc).Count -eq 0) 'Valid anchor links produced missing-anchor findings.'
    [IO.File]::AppendAllText($anchorDoc, "`n[broken self](#no-such-heading)`n[broken cross](existing.md#no-such-section)`n<a href='#no-such-single-heading'>single self</a>`n<a href='existing.md#no-such-single-section'>single cross</a>`n")
    $missingAnchors = @(Get-MissingMarkdownAnchorLink -Path $anchorDoc)
    Assert-True ($missingAnchors.Count -eq 4) 'Missing self, cross-file, and single-quoted HTML anchors were not all detected.'
    Assert-True ($missingAnchors[0].Anchor -eq 'no-such-heading' -and $missingAnchors[0].Target -eq '#no-such-heading') 'Broken self anchor was not reported accurately.'
    Assert-True ($missingAnchors[1].Anchor -eq 'no-such-section' -and $missingAnchors[1].Target -eq 'existing.md#no-such-section') 'Broken cross-file anchor was not reported accurately.'
    Assert-True ($missingAnchors[2].Anchor -eq 'no-such-single-heading' -and $missingAnchors[2].Target -eq '#no-such-single-heading') 'Broken single-quoted HTML self anchor was not reported accurately.'
    Assert-True ($missingAnchors[3].Anchor -eq 'no-such-single-section' -and $missingAnchors[3].Target -eq 'existing.md#no-such-single-section') 'Broken single-quoted HTML cross-file anchor was not reported accurately.'

    Write-Host 'Markdown links: testing verifier integration with shipped sources'
    $fixture = Join-Path $sandbox 'repository'
    $null = New-Item -ItemType Directory -Path $fixture, (Join-Path $fixture 'scripts'), (Join-Path $fixture '.github')
    foreach ($directory in @('config', 'docs', 'external-references', 'global', 'skills', 'plugins', 'hooks', 'tests')) {
        Copy-Item -LiteralPath (Join-Path $repositoryRoot $directory) -Destination $fixture -Recurse
    }
    foreach ($file in @('AGENTS.md', 'CLAUDE.md', 'README.md', 'LICENSE', 'SECURITY.md', '.github/CODEOWNERS', 'scripts/verify.ps1', 'scripts/test.ps1', 'scripts/AgentCustomization.Common.ps1')) {
        Copy-Item -LiteralPath (Join-Path $repositoryRoot $file) -Destination (Join-Path $fixture $file)
    }
    # An unscoped Markdown document outside verified roots must not widen the verifier's link scope.
    $unscopedPath = Join-Path $fixture 'scratch/unmanaged.md'
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $unscopedPath) -Force
    [IO.File]::WriteAllText($unscopedPath, '[unmanaged](missing-unmanaged.md)')
    Copy-Item -LiteralPath (Join-Path $repositoryRoot 'packages') -Destination $fixture -Recurse
    $verifier = Join-Path $fixture 'scripts/verify.ps1'
    $output = @(& pwsh -NoProfile -File $verifier 2>&1)
    Assert-True ($LASTEXITCODE -eq 0) ('Shipped sources failed verification: ' + ($output -join ' '))

    $manifest = Get-CustomizationManifest
    $codex = $manifest.targets.codex
    $sources = @($codex.instructions.sources[0], $codex.instructions.sources[-1],
        'docs/deployment.md',
        'external-references/batches.md',
        ('skills/' + $codex.skills[0] + '/references/link-fixture.md'))
    foreach ($source in $sources) {
        Write-Host "Markdown links: injecting a missing link into $source"
        $path = Join-Path $fixture $source
        $existed = Test-Path -LiteralPath $path
        $original = if ($existed) { [IO.File]::ReadAllText($path) } else { '' }
        [IO.File]::WriteAllText($path, "[missing fixture](missing-fixture.md)`n`n" + $original)
        $output = @(& pwsh -NoProfile -File $verifier 2>&1)
        Assert-True ($LASTEXITCODE -eq 1) "Verifier accepted a missing link in $source."
        Assert-True (($output -join ' ') -like "*Missing local Markdown link: $source -> missing-fixture.md*") "Verifier did not identify the source and target in $source."
        if ($existed) { [IO.File]::WriteAllText($path, $original) } else { Remove-Item -LiteralPath $path -Force }
    }

    Write-Host 'Markdown links: injecting a missing anchor into AGENTS.md'
    $agentsPath = Join-Path $fixture 'AGENTS.md'
    $originalAgents = [IO.File]::ReadAllText($agentsPath)
    [IO.File]::WriteAllText($agentsPath, $originalAgents + "`n[broken anchor](#missing-anchor-fixture)`n")
    $output = @(& pwsh -NoProfile -File $verifier 2>&1)
    Assert-True ($LASTEXITCODE -eq 1) 'Verifier accepted a missing anchor in AGENTS.md.'
    Assert-True (($output -join ' ') -like '*Missing local Markdown anchor: AGENTS.md -> #missing-anchor-fixture*') 'Verifier did not report the missing anchor in AGENTS.md.'
    [IO.File]::WriteAllText($agentsPath, $originalAgents)

    Write-Host 'Packages: catch a broken anchor and a machine-local path'
    $portable = Join-Path $fixture 'packages/technologies/discovery.md'
    $original = [IO.File]::ReadAllText($portable)
    $localPath = 'C:' + '/Users/' + 'personal-host/example'
    [IO.File]::WriteAllText($portable, $original + "`n[absent](#missing-portable-section)`n$localPath`n")
    $output = @(& pwsh -NoProfile -File $verifier 2>&1)
    Assert-True ($LASTEXITCODE -eq 1) 'Verifier accepted a damaged package.'
    $messages = ($output -join ' ') -replace '\x1b\[[0-9;]*m', '' -replace '\s*\|\s*', ' ' -replace '\s+', ' '
    Assert-True ($messages -like '*Missing local Markdown anchor: packages/technologies/discovery.md -> #missing-portable-section*') "Missing anchor diagnostic in $messages"
    Assert-True ($messages -like '*Possible credential or personal absolute path in:*discovery.md*') "Missing scan diagnostic in $messages"
    [IO.File]::WriteAllText($portable, $original)

    Write-Host 'Markdown links: injecting a single-quoted HTML link to a target-specific skill reference'
    $campaignSkillPath = Join-Path $fixture 'skills/orchestrate-work-campaigns/SKILL.md'
    $originalCampaignSkill = [IO.File]::ReadAllText($campaignSkillPath)
    [IO.File]::WriteAllText($campaignSkillPath, $originalCampaignSkill + "`n<a href='agents/claude-references/claude-code.md'>single-quoted disallowed</a>`n")
    $output = @(& pwsh -NoProfile -File $verifier 2>&1)
    Assert-True ($LASTEXITCODE -eq 1) 'Verifier accepted a single-quoted HTML link to agents/claude-references/claude-code.md.'
    $reported = ($output -join ' ') -replace '\x1b\[[0-9;]*m', '' -replace '\s*\|\s*', ' ' -replace '\s+', ' '
    Assert-True ($reported -like '*Disallowed link to target-specific skill reference: skills/orchestrate-work-campaigns/SKILL.md -> agents/claude-references/claude-code.md*') "Verifier did not report the single-quoted HTML disallowed skill reference link: $reported"
    [IO.File]::WriteAllText($campaignSkillPath, $originalCampaignSkill + "`n<a href=`"agents/claude-references/claude-code.md`" data-href='README.md'>shadowed</a>`n")
    $output = @(& pwsh -NoProfile -File $verifier 2>&1)
    Assert-True ($LASTEXITCODE -eq 1) 'Verifier let a later single-quoted data-href hide a disallowed double-quoted href.'
    $reported = ($output -join ' ') -replace '\x1b\[[0-9;]*m', '' -replace '\s*\|\s*', ' ' -replace '\s+', ' '
    Assert-True ($reported -like '*Disallowed link to target-specific skill reference: skills/orchestrate-work-campaigns/SKILL.md -> agents/claude-references/claude-code.md*') "Verifier missed href shadowed by data-href: $reported"
    [IO.File]::WriteAllText($campaignSkillPath, $originalCampaignSkill)

    $dataHrefDoc = Join-Path $sandbox 'data-href-test.md'
    [IO.File]::WriteAllText($dataHrefDoc, "<a href=`"missing-target.md`" data-href='present.md'>broken</a>`n")
    $dataHrefMissing = @(Get-MissingMarkdownFileLink -Path $dataHrefDoc)
    Assert-True ($dataHrefMissing.Count -eq 1 -and $dataHrefMissing[0].Target -eq 'missing-target.md') 'Get-MissingMarkdownFileLink allowed data-href to shadow href.'

    Write-Host "Markdown link and anchor tests: $assertions assertions passed"
} finally {
    if (Test-Path -LiteralPath $sandbox) {
        $resolved = (Resolve-Path -LiteralPath $sandbox).Path
        if (-not $resolved.StartsWith($temporaryRoot, [StringComparison]::OrdinalIgnoreCase)) { throw "Unexpected test cleanup target: $resolved" }
        Remove-Item -LiteralPath $resolved -Recurse
    }
}
