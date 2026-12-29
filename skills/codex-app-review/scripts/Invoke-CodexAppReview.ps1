#Requires -Version 7
<#
.SYNOPSIS
Run a read-only Codex code review whose session appears in Codex Desktop.

.DESCRIPTION
Thin PowerShell wrapper around codex-app-review.mjs. Runs Codex via
`codex app-server` with `ephemeral: false` (which persists `source = 'vscode'`
into ~/.codex/state_5.sqlite) and names the thread for easy inspection in
Codex Desktop.
#>
[CmdletBinding()]
param(
    [string]$Cwd,
    [ValidateSet('adversarial', 'native')]
    [string]$Mode = 'adversarial',
    [string]$Base,
    [string]$Head,
    [string]$Commit,
    [switch]$Uncommitted,
    [string]$Focus,
    [string]$FocusFile,
    [string]$Prompt,
    [string]$PromptFile,
    [string]$Resume,
    [string]$Title,
    [string]$ClientName = 'codex-app-review',
    [string]$Model,
    [ValidateSet('none', 'minimal', 'low', 'medium', 'high', 'xhigh')]
    [string]$Effort,
    [switch]$NoGitRoot,
    [switch]$ConfiguredSandbox,
    [string]$OutputFile,
    [switch]$Json
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    throw 'Node.js is required to run codex-app-review.mjs.'
}

$scriptPath = Join-Path $PSScriptRoot 'codex-app-review.mjs'
$nodeArgs = @($scriptPath, '--mode', $Mode, '--client-name', $ClientName)

if ($Cwd)         { $nodeArgs += @('--cwd', $Cwd) }
if ($Base)        { $nodeArgs += @('--base', $Base) }
if ($Head)        { $nodeArgs += @('--head', $Head) }
if ($Commit)      { $nodeArgs += @('--commit', $Commit) }
if ($Uncommitted) { $nodeArgs += '--uncommitted' }
if ($Focus)       { $nodeArgs += @('--focus', $Focus) }
if ($FocusFile)   { $nodeArgs += @('--focus-file', $FocusFile) }
if ($Prompt)      { $nodeArgs += @('--prompt', $Prompt) }
if ($PromptFile)  { $nodeArgs += @('--prompt-file', $PromptFile) }
if ($Resume)      { $nodeArgs += @('--resume', $Resume) }
if ($Title)       { $nodeArgs += @('--title', $Title) }
if ($Model)       { $nodeArgs += @('--model', $Model) }
if ($Effort)      { $nodeArgs += @('--effort', $Effort) }
if ($NoGitRoot)   { $nodeArgs += '--no-git-root' }
if ($ConfiguredSandbox) { $nodeArgs += '--configured-sandbox' }
if ($OutputFile)  { $nodeArgs += @('--output-file', $OutputFile) }
if ($Json)        { $nodeArgs += '--json' }

& node @nodeArgs
exit $LASTEXITCODE
