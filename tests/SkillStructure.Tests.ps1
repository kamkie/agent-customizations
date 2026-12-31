[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../scripts/AgentCustomization.Common.ps1')
$repositoryRoot = Get-CustomizationRepositoryRoot
$temporaryRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
$sandbox = Join-Path $temporaryRoot ('skill-structure-test-' + [guid]::NewGuid().ToString('N'))
$assertions = 0
function Assert-True($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
    $script:assertions++
}

try {
    $fixture = Join-Path $sandbox 'repository'
    $null = New-Item -ItemType Directory -Path $fixture, (Join-Path $fixture '.github')
    foreach ($directory in @('config', 'docs', 'global', 'skills', 'plugins', 'hooks', 'scripts', 'tests')) {
        Copy-Item -LiteralPath (Join-Path $repositoryRoot $directory) -Destination $fixture -Recurse
    }
    foreach ($file in @('AGENTS.md', 'CLAUDE.md', 'README.md', 'LICENSE', 'SECURITY.md', '.github/CODEOWNERS')) {
        Copy-Item -LiteralPath (Join-Path $repositoryRoot $file) -Destination (Join-Path $fixture $file)
    }
    Copy-Item -LiteralPath (Join-Path $repositoryRoot 'packages') -Destination $fixture -Recurse
    $verifier = Join-Path $fixture 'scripts/verify.ps1'
    $output = @(& pwsh -NoProfile -File $verifier 2>&1)
    Assert-True ($LASTEXITCODE -eq 0) ('Shipped skills failed verification: ' + ($output -join ' '))

    $manifestPath = Join-Path $fixture 'config/manifest.json'
    # A synthetic wrapper is valid on Codex. The negative case also deploys it to Claude.
    $wrapper = Join-Path $fixture 'skills/claude-example'
    $null = New-Item -ItemType Directory -Path $wrapper
    [IO.File]::WriteAllText((Join-Path $wrapper 'SKILL.md'), "---`nname: claude-example`ndescription: Example wrapper.`n---`n")
    $catalog = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    $catalog.targets.codex.skills += 'claude-example'
    [IO.File]::WriteAllText($manifestPath, ($catalog | ConvertTo-Json -Depth 20))
    $skillPath = Join-Path $fixture 'skills/dyslexia-friendly-formatter/SKILL.md'
    $referencePath = Join-Path $fixture 'skills/dyslexia-friendly-formatter/references/long.md'
    $targetReferencePath = Join-Path $fixture 'skills/dyslexia-friendly-formatter/agents/claude-references/long.md'
    $pluginManifestPath = Join-Path $fixture 'plugins/claude/session-cost/.claude-plugin/plugin.json'
    $cases = @(
        @{
            Name = 'multibyte oversized Codex AGENTS source'
            Path = Join-Path $fixture 'AGENTS.md'
            Mutate = { param($text) [string][char]0x754c * 11000 }
            Expected = 'Codex AGENTS source exceeds 32768 UTF-8 bytes: AGENTS.md'
        },
        @{
            Name = 'oversized composed Codex AGENTS'
            Path = Join-Path $fixture 'global/shared.md'
            Mutate = {
                param($text)
                $source = $text.Replace("`r`n", "`n").TrimEnd([char[]]"`r`n")
                $overlay = [IO.File]::ReadAllText((Join-Path $fixture 'global/agents/codex.md')).Replace("`r`n", "`n").TrimEnd([char[]]"`r`n")
                $compiledBytes = [Text.Encoding]::UTF8.GetByteCount($source + "`n`n" + $overlay + "`n")
                $padding = [int][Math]::Ceiling((32769 - $compiledBytes) / 3.0)
                $source + ([string][char]0x754c * $padding)
            }
            Expected = 'Compiled Codex AGENTS.md exceeds 32768 UTF-8 bytes'
        },
        @{
            Name = 'oversized Antigravity instructions'
            Path = Join-Path $fixture 'global/agents/antigravity.md'
            Mutate = {
                param($text)
                $shared = [IO.File]::ReadAllText((Join-Path $fixture 'global/shared.md')).Replace("`r`n", "`n").TrimEnd([char[]]"`r`n")
                $overlay = $text.Replace("`r`n", "`n").TrimEnd([char[]]"`r`n")
                $compiledBytes = [Text.Encoding]::UTF8.GetByteCount($shared + "`n`n" + $overlay + "`n")
                $padding = [Math]::Max(1, 24001 - $compiledBytes)
                $overlay + "`n" + ('a' * $padding)
            }
            Expected = 'Compiled antigravity instructions exceed 24000 UTF-8 bytes'
        },
        @{
            Name = 'missing instruction source'
            Path = $manifestPath
            Mutate = {
                param($text)
                $manifest = $text | ConvertFrom-Json
                $manifest.targets.codex.instructions.sources = @('global/absent.md', 'global/agents/codex.md')
                $manifest | ConvertTo-Json -Depth 20
            }
            Expected = "Target 'codex' instruction source does not exist: global/absent.md"
        },
        @{
            Name = 'missing target overlay in instruction sources'
            Path = $manifestPath
            Mutate = {
                param($text)
                $manifest = $text | ConvertFrom-Json
                $manifest.targets.codex.instructions.sources = @('global/shared.md')
                $manifest | ConvertTo-Json -Depth 20
            }
            Expected = "Target 'codex' instructions must compose at least 'global/shared.md' and 'global/agents/codex.md'"
        },
        @{
            Name = 'truncated final section in target instruction overlay'
            Path = Join-Path $fixture 'global/agents/codex.md'
            Mutate = { param($text) $text.TrimEnd() + "`n`n## Truncated heading`n" }
            Expected = "Target 'codex' instruction overlay 'global/agents/codex.md' appears truncated: final '## ' section has no body text"
        },
        @{
            Name = 'empty instruction source'
            Path = Join-Path $fixture 'global/agents/codex.md'
            Mutate = { param($text) "   `n" }
            Expected = 'Instruction source is empty: global/agents/codex.md'
        },
        @{
            Name = 'invalid instruction maxBytes'
            Path = $manifestPath
            Mutate = {
                param($text)
                $manifest = $text | ConvertFrom-Json
                $manifest.targets.antigravity.instructions.maxBytes = 0
                $manifest | ConvertTo-Json -Depth 20
            }
            Expected = "Target 'antigravity' instructions maxBytes must be a positive integer"
        },
        @{
            Name = 'noncanonical root Claude import'
            Path = Join-Path $fixture 'CLAUDE.md'
            Mutate = { param($text) '@README.md' }
            Expected = 'Root CLAUDE.md must contain only @AGENTS.md so AGENTS.md remains canonical'
        },
        @{
            Name = 'plugin manifest name mismatch'
            Path = $pluginManifestPath
            Mutate = { param($text) $text -replace '"name": "session-cost"', '"name": "other-name"' }
            Expected = "Plugin directory 'claude/session-cost' does not match plugin.json name 'other-name'"
        },
        @{
            Name = 'plugin hooks module that does not exist'
            Path = Join-Path $fixture 'plugins/claude/session-cost/hooks/hooks.json'
            Mutate = { param($text) '{ "modules": ["./missing.tsx"] }' }
            Expected = "Plugin 'claude/session-cost' hooks module does not exist: ./missing.tsx"
        },
        @{
            Name = 'undeclared plugin directory'
            Path = Join-Path $fixture 'plugins/claude/stray-plugin/notes.txt'
            Mutate = { param($text) 'stray' }
            Expected = 'Undeclared plugin directory: plugins/claude/stray-plugin'
        },
        @{
            Name = 'plugin colliding with a skill'
            Path = $manifestPath
            Mutate = {
                param($text)
                $manifest = $text | ConvertFrom-Json
                $manifest.targets.claude.plugins.entries = @('managed-jobs') + @($manifest.targets.claude.plugins.entries)
                $manifest | ConvertTo-Json -Depth 20
            }
            Expected = "Target 'claude' plugin 'managed-jobs' collides with a skill of the same name"
        },
        @{
            Name = 'reserved word in a Claude-deployed skill name'
            Path = $manifestPath
            Mutate = {
                param($text)
                $manifest = $text | ConvertFrom-Json
                $manifest.targets.claude.skills = @('claude-example') + @($manifest.targets.claude.skills)
                $manifest | ConvertTo-Json -Depth 20
            }
            Expected = "Claude-deployed skill 'claude-example' name contains a reserved word"
        },
        @{
            Name = 'retired skill in a composed overlay'
            Path = Join-Path $fixture 'skills/convene-model-panel/agents/antigravity.md'
            Mutate = { param($text) $text + 'Use `session-ledger`.' }
            Expected = "Target 'antigravity' references unavailable skill 'session-ledger' in skills/convene-model-panel/SKILL.md"
        },
        @{
            Name = 'undeployed skill path in compiled instructions'
            Path = Join-Path $fixture 'global/agents/copilot.md'
            Mutate = { param($text) $text + 'Read skills/ux-review/SKILL.md.' }
            Expected = "Target 'copilot' references unavailable skill 'ux-review' in global instructions"
        },
        @{
            Name = 'undeployed skill in a shared entrypoint'
            Path = $skillPath
            Mutate = { param($text) $text + 'Use `$deep-research`.' }
            Expected = "Target 'claude' references unavailable skill 'deep-research'"
        },
        @{
            Name = 'direct Codex app-server launch'
            Path = Join-Path $fixture 'skills/convene-model-panel/scripts/start.mjs'
            Mutate = { param($text) "spawn('codex', [`n  'app-server'])" }
            Expected = 'Duplicate CLI transport in skills/convene-model-panel/scripts/start.mjs'
        },
        @{
            Name = 'direct Claude print invocation'
            Path = Join-Path $fixture 'skills/cross-agent-review/scripts/start.ps1'
            Mutate = { param($text) '& claude -p "review"' }
            Expected = 'Duplicate CLI transport in skills/cross-agent-review/scripts/start.ps1'
        },
        @{
            Name = 'retired transport lookup'
            Path = Join-Path $fixture 'skills/cross-agent-review/scripts/legacy.sh'
            Mutate = { param($text) 'node "$dir/codex-app-review.mjs"' }
            Expected = 'Duplicate CLI transport in skills/cross-agent-review/scripts/legacy.sh'
        },
        @{
            Name = 'oversized description'
            Path = $skillPath
            Mutate = { param($text) $text -replace '(?m)^description: .*$', ('description: ' + ('x' * 1025)) }
            Expected = "Skill 'dyslexia-friendly-formatter' description exceeds 1024 characters"
        },
        @{
            Name = 'XML tag in description'
            Path = $skillPath
            Mutate = { param($text) $text -replace '(?m)^(description: .*)$', '$1 <instructions>' }
            Expected = "Skill 'dyslexia-friendly-formatter' frontmatter contains an XML tag"
        },
        @{
            Name = 'block scalar description'
            Path = $skillPath
            Mutate = { param($text) $text -replace '(?m)^description: .*$', ("description: >`n  " + ('x' * 1100)) }
            Expected = "Skill 'dyslexia-friendly-formatter' frontmatter is unsupported: Block scalar for 'description'"
        },
        @{
            Name = 'unterminated quoted description'
            Path = $skillPath
            Mutate = { param($text) $text -replace '(?m)^description: (.*)$', 'description: "$1' }
            Expected = "Malformed or unsupported double-quoted 'description'"
        },
        @{
            Name = 'unsupported escape in a quoted name'
            Path = $skillPath
            Mutate = { param($text) $text -replace '(?m)^name: .*$', 'name: "\144yslexia-friendly-formatter"' }
            Expected = "Malformed or unsupported double-quoted 'name'"
        },
        @{
            Name = 'frontmatter continuation line'
            Path = $skillPath
            Mutate = { param($text) $text -replace '(?m)^(description: .*)$', "`$1`n  <instructions>continued</instructions>" }
            Expected = 'Unsupported frontmatter line'
        },
        @{
            Name = 'uppercase name'
            Path = $skillPath
            Mutate = { param($text) $text -replace '(?m)^name: .*$', 'name: Dyslexia-Friendly-Formatter' }
            Expected = "does not match frontmatter name 'Dyslexia-Friendly-Formatter'"
        },
        @{
            Name = 'unknown skill target overlay'
            Path = Join-Path $fixture 'skills/dyslexia-friendly-formatter/agents/unknown.md'
            Mutate = { param($text) "## Unknown target`n`nDo not ship.`n" }
            Expected = "Skill 'dyslexia-friendly-formatter' has overlay for unknown target 'unknown': skills/dyslexia-friendly-formatter/agents/unknown.md"
        },
        @{
            Name = 'invalid skill agents subdirectory'
            Path = Join-Path $fixture 'skills/dyslexia-friendly-formatter/agents/unknown-references/note.md'
            Mutate = { param($text) "# Unknown target reference`n" }
            Expected = "Skill 'dyslexia-friendly-formatter' has invalid agents subdirectory: skills/dyslexia-friendly-formatter/agents/unknown-references"
        },
        @{
            Name = 'long reference without contents'
            Path = $referencePath
            Mutate = { param($text) "# Long`n`n## First`n" + (@(1..101 | ForEach-Object { "line $_" }) -join "`n") }
            Expected = "Reference over 100 lines needs '## Contents' as its first section: skills/dyslexia-friendly-formatter/references/long.md"
        },
        @{
            Name = 'long target reference without contents'
            Path = $targetReferencePath
            Mutate = { param($text) "# Long`n`n## First`n" + (@(1..101 | ForEach-Object { "line $_" }) -join "`n") }
            Expected = "Reference over 100 lines needs '## Contents' as its first section: skills/dyslexia-friendly-formatter/agents/claude-references/long.md"
        },
        @{
            Name = 'SKILL.md linking into target-specific agents references'
            Path = Join-Path $fixture 'skills/orchestrate-work-campaigns/SKILL.md'
            Mutate = { param($text) $text.TrimEnd() + "`n`nSee [bad](agents/claude-references/claude-code.md).`n" }
            Expected = 'Disallowed link to target-specific skill reference: skills/orchestrate-work-campaigns/SKILL.md -> agents/claude-references/claude-code.md'
        },
        @{
            Name = 'SKILL.md single-quoted HTML link into target-specific agents references'
            Path = Join-Path $fixture 'skills/orchestrate-work-campaigns/SKILL.md'
            Mutate = { param($text) $text.TrimEnd() + "`n`nSee <a href='agents/claude-references/claude-code.md'>bad</a>.`n" }
            Expected = 'Disallowed link to target-specific skill reference: skills/orchestrate-work-campaigns/SKILL.md -> agents/claude-references/claude-code.md'
        },
        @{
            Name = 'publication hazard in scripts'
            Path = Join-Path $fixture 'scripts/hazard-fixture.ps1'
            Mutate = { param($text) '# ' + 'ghp' + '_' + ('a' * 24) + "`n" }
            Expected = 'Possible credential or personal absolute path in:'
        },
        @{
            Name = 'antigravity hook missing hookName'
            Path = $manifestPath
            Mutate = {
                param($text)
                $manifest = $text | ConvertFrom-Json
                $manifest.targets.antigravity | Add-Member -NotePropertyName hooks -NotePropertyValue ([ordered]@{
                    destination = 'plugins/agent-customizations/hooks.json'
                    handlerFormat = 'antigravity'
                    entries = @(
                        [ordered]@{
                            id = 'synthetic-agy-hook'
                            event = 'PreInvocation'
                            source = 'hooks/shared/closing-phrase/ClosingPhrase.StopHook.ps1'
                            script = 'plugins/agent-customizations/hooks/synthetic/Hook.ps1'
                            timeout = 5
                        }
                    )
                }) -Force
                $manifest | ConvertTo-Json -Depth 20
            }
            Expected = "Target 'antigravity' antigravity hook 'synthetic-agy-hook' has no hookName"
        },
        @{
            Name = 'unsupported hook handlerFormat'
            Path = $manifestPath
            Mutate = {
                param($text)
                $manifest = $text | ConvertFrom-Json
                $manifest.targets.antigravity | Add-Member -NotePropertyName hooks -NotePropertyValue ([ordered]@{
                    destination = 'plugins/agent-customizations/hooks.json'
                    handlerFormat = 'unknown-format'
                    entries = @()
                }) -Force
                $manifest | ConvertTo-Json -Depth 20
            }
            Expected = "Target 'antigravity' hooks have unsupported handlerFormat 'unknown-format'"
        },
        @{
            Name = 'unsupported hook event'
            Path = $manifestPath
            Mutate = {
                param($text)
                $manifest = $text | ConvertFrom-Json
                $manifest.targets.antigravity | Add-Member -NotePropertyName hooks -NotePropertyValue ([ordered]@{
                    destination = 'plugins/agent-customizations/hooks.json'
                    handlerFormat = 'antigravity'
                    entries = @(
                        [ordered]@{
                            id = 'synthetic-agy-hook'
                            hookName = 'synthetic'
                            event = 'BogusEvent'
                            source = 'hooks/shared/closing-phrase/ClosingPhrase.StopHook.ps1'
                            script = 'plugins/agent-customizations/hooks/synthetic/Hook.ps1'
                            timeout = 5
                        }
                    )
                }) -Force
                $manifest | ConvertTo-Json -Depth 20
            }
            Expected = "Target 'antigravity' hook 'synthetic-agy-hook' has unsupported event 'BogusEvent'"
        },
        @{
            Name = 'retired skill overlapping active skill'
            Path = $manifestPath
            Mutate = {
                param($text)
                $manifest = $text | ConvertFrom-Json
                $manifest.targets.codex.retiredSkills = @('managed-jobs')
                $manifest | ConvertTo-Json -Depth 20
            }
            Expected = "Target 'codex' retiredSkills entry 'managed-jobs' is also declared in active skills"
        }
    )
    foreach ($case in $cases) {
        Write-Host "Skill structure: rejecting $($case.Name)"
        $exists = Test-Path -LiteralPath $case.Path
        $parent = Split-Path -Parent $case.Path
        $parentExisted = Test-Path -LiteralPath $parent
        if (-not $parentExisted) { $null = New-Item -ItemType Directory -Path $parent -Force }
        $original = if ($exists) { [IO.File]::ReadAllText($case.Path) } else { '' }
        [IO.File]::WriteAllText($case.Path, (& $case.Mutate $original))
        $output = @(& pwsh -NoProfile -File $verifier 2>&1)
        Assert-True ($LASTEXITCODE -eq 1) "Verifier accepted $($case.Name)."
        # Write-Error colors and wraps long messages with '|' gutters on some
        # hosts, such as CI runners; compare the plain flattened text.
        $reported = ($output -join ' ') -replace '\x1b\[[0-9;]*m', '' -replace '\s*\|\s*', ' ' -replace '\s+', ' '
        Assert-True ($reported -like "*$($case.Expected)*") "Verifier did not report $($case.Name): $reported"
        if ($exists) {
            [IO.File]::WriteAllText($case.Path, $original)
        } elseif (-not $parentExisted) {
            Remove-Item -LiteralPath $parent -Recurse -Force
        } else {
            Remove-Item -LiteralPath $case.Path -Force
        }
    }

    Write-Host 'Skill structure: decoding quoted CRLF frontmatter'
    $original = [IO.File]::ReadAllText($skillPath)
    $quoted = $original.Replace("`r`n", "`n") -replace '(?m)^name: .*$', "name: 'dyslexia-friendly-formatter'" `
        -replace '(?m)^description: .*$', 'description: "Formats text; it''s the \"reader\" view at C:\\docs. Use when asked."'
    # Prose, external names, comments and test doubles are outside the guards.
    [IO.File]::WriteAllText((Join-Path $fixture 'skills/cross-agent-review/tests/double.mjs'), "spawn('claude', ['-p'])")
    [IO.File]::WriteAllText((Join-Path $fixture 'skills/cross-agent-review/scripts/comment.sh'), '# codex app-server')
    $quoted += 'A lavish illustration for `external-example`.'
    [IO.File]::WriteAllText($skillPath, $quoted.Replace("`n", "`r`n"))
    $frontmatter = Get-SkillFrontmatter -Path $skillPath
    Assert-True ($frontmatter.name -ceq 'dyslexia-friendly-formatter') 'Single-quoted CRLF name was not decoded.'
    Assert-True ($frontmatter.description -ceq 'Formats text; it''s the "reader" view at C:\docs. Use when asked.') "Double-quoted description was not decoded: $($frontmatter.description)"
    $output = @(& pwsh -NoProfile -File $verifier 2>&1)
    Assert-True ($LASTEXITCODE -eq 0) ('Verifier rejected quoted CRLF frontmatter: ' + ($output -join ' '))
    [IO.File]::WriteAllText($skillPath, $original)

    Write-Host 'Skill structure: accepting a long reference that opens with contents'
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $referencePath) -Force
    [IO.File]::WriteAllText($referencePath, "# Long`n`nIntro.`n`n## Contents`n`n- First`n`n## First`n" + (@(1..101 | ForEach-Object { "line $_" }) -join "`n"))
    $output = @(& pwsh -NoProfile -File $verifier 2>&1)
    Assert-True ($LASTEXITCODE -eq 0) ('Verifier rejected a long reference with contents: ' + ($output -join ' '))

    Write-Host 'Skill structure: accepting separate Codex AGENTS.md files whose sum exceeds 32768 bytes when each is within 32768'
    $repoAgentsPath = Join-Path $fixture 'AGENTS.md'
    $originalRepoAgents = [IO.File]::ReadAllText($repoAgentsPath)
    $sharedText = [IO.File]::ReadAllText((Join-Path $fixture 'global/shared.md')).Replace("`r`n", "`n").TrimEnd([char[]]"`r`n")
    $codexOverlayText = [IO.File]::ReadAllText((Join-Path $fixture 'global/agents/codex.md')).Replace("`r`n", "`n").TrimEnd([char[]]"`r`n")
    $compiledCodexBytes = [Text.Encoding]::UTF8.GetByteCount($sharedText + "`n`n" + $codexOverlayText + "`n")
    $repoAgentsBytes = [Text.Encoding]::UTF8.GetByteCount($originalRepoAgents)
    $padBytes = [Math]::Max(1, 32769 - $compiledCodexBytes - $repoAgentsBytes)
    Assert-True (($repoAgentsBytes + $padBytes + 1) -le 32768) 'Test fixture padding exceeded individual 32768-byte AGENTS.md limit.'
    [IO.File]::WriteAllText($repoAgentsPath, $originalRepoAgents + "`n" + ('a' * $padBytes))
    $output = @(& pwsh -NoProfile -File $verifier 2>&1)
    Assert-True ($LASTEXITCODE -eq 0) ('Verifier rejected separate Codex AGENTS.md files whose sum exceeds 32768 bytes: ' + ($output -join ' '))
    $verifyJson = ($output -join "`n") | ConvertFrom-Json
    Assert-True ([int]$verifyJson.combinedCodexInstructionBytes -gt 32768) 'Verifier did not report informational combinedCodexInstructionBytes > 32768.'
    [IO.File]::WriteAllText($repoAgentsPath, $originalRepoAgents)

    Write-Host 'Skill structure: accepting target overlay whose last line ends with trailing spaces and tabs'
    $codexOverlayPath = Join-Path $fixture 'global/agents/codex.md'
    $originalCodexOverlay = [IO.File]::ReadAllText($codexOverlayPath)
    [IO.File]::WriteAllText($codexOverlayPath, $originalCodexOverlay.TrimEnd([char[]]"`r`n") + "  `t`n")
    $output = @(& pwsh -NoProfile -File $verifier 2>&1)
    Assert-True ($LASTEXITCODE -eq 0) ('Verifier rejected target overlay ending with trailing spaces/tabs: ' + ($output -join ' '))
    [IO.File]::WriteAllText($codexOverlayPath, $originalCodexOverlay)

    Write-Host 'Skill structure: rejecting soft-hyphen ordinal divergence in compiled shared text'
    $commonPath = Join-Path $fixture 'scripts/AgentCustomization.Common.ps1'
    $originalCommon = [IO.File]::ReadAllText($commonPath)
    $mutatedCommon = $originalCommon.Replace('return ($parts -join "`n`n") + "`n"', 'return ([char]0x00AD + ($parts -join "`n`n") + "`n")')
    Assert-True (-not [String]::Equals($originalCommon, $mutatedCommon, [StringComparison]::Ordinal)) 'Soft-hyphen test did not mutate AgentCustomization.Common.ps1.'
    [IO.File]::WriteAllText($commonPath, $mutatedCommon)
    $output = @(& pwsh -NoProfile -File $verifier 2>&1)
    Assert-True ($LASTEXITCODE -eq 1) 'Verifier accepted U+00AD divergence in compiled instruction text.'
    $reported = ($output -join ' ') -replace '\x1b\[[0-9;]*m', '' -replace '\s*\|\s*', ' ' -replace '\s+', ' '
    Assert-True ($reported -like '*do not match exact ordered composition of declared sources*') "Verifier did not report exact composition mismatch on U+00AD insertion: $reported"
    [IO.File]::WriteAllText($commonPath, $originalCommon)

    Write-Host "Skill structure tests: $assertions assertions passed"
} finally {
    if (Test-Path -LiteralPath $sandbox) {
        $resolved = (Resolve-Path -LiteralPath $sandbox).Path
        if (-not $resolved.StartsWith($temporaryRoot, [StringComparison]::OrdinalIgnoreCase)) { throw "Unexpected test cleanup target: $resolved" }
        Remove-Item -LiteralPath $resolved -Recurse
    }
}
