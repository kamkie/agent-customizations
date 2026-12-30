[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('ClaudeAuthor','ClaudePanel','CodexPanel')][string]$Role,
    [Parameter(Mandatory)][string]$Model,
    [Parameter(Mandatory)][string]$Name,
    [Parameter(Mandatory)][string]$WorkingDirectory,
    [Parameter(Mandatory)][string]$PromptFile,
    [Parameter(Mandatory)][string]$OutputFile,
    [Parameter(Mandatory)][ValidateSet('Session','Persistent')][string]$Lifetime,
    [string]$Resume,
    [string]$Entrypoint,
    [string[]]$AllowedTools,
    [switch]$Plan
)

$ErrorActionPreference = 'Stop'
if (!$Entrypoint) { $Entrypoint = if ($Role -eq 'ClaudeAuthor') { 'sztafeta' } else { 'convene-model-panel' } }
$skills = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$cwd = (Resolve-Path -LiteralPath $WorkingDirectory).ProviderPath
$brief = (Resolve-Path -LiteralPath $PromptFile).ProviderPath
$reply = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputFile)
if (Test-Path -LiteralPath $reply) { throw "Reply already exists: $reply" }
if ($Role -eq 'CodexPanel') {
    $exe = (Get-Command node -CommandType Application | Select-Object -First 1).Source
    $runner = Join-Path $skills 'codex-app-review/scripts/codex-app-review.mjs'
    $argv = @($runner,'--cwd',$cwd,'--no-git-root','--configured-sandbox','--model',$Model,
        '--client-name',$Entrypoint,'--title',$Name,'--prompt-file',$brief,'--output-file',$reply,'--json')
    if ($Resume) { $argv += '--resume',$Resume }
} else {
    $exe = 'pwsh'
    $runner = Join-Path $skills 'claude-runner/scripts/Invoke-ClaudeRunner.ps1'
    $modelFlag = if ($Model.StartsWith('claude-')) { '-ExactModel' } else { '-ModelAlias' }
    $argv = @('-NoProfile','-File',$runner,'-WorkingDirectory',$cwd,$modelFlag,$Model,
        '-Entrypoint',$Entrypoint,'-Name',$Name,'-PromptFile',$brief,'-OutputFile',$reply)
    if ($Role -eq 'ClaudeAuthor') {
        $argv += '-PermissionMode','acceptEdits'
    } else {
        $argv += '-PermissionMode','dontAsk'
        if (!$PSBoundParameters.ContainsKey('AllowedTools')) { $AllowedTools = 'Read','Glob','Grep' }
    }
    if ($AllowedTools) { $argv += '-AllowedTools',($AllowedTools -join ',') }
    if ($Resume) { $argv += '-Resume',$Resume }
}
$job = @{Name=$Name; WorkingDirectory=$cwd; Lifetime=$Lifetime; Executable=$exe; Arguments=$argv}
if ($Plan) { return $job }
if (!(Test-Path -LiteralPath $runner -PathType Leaf)) { throw "Missing agent runner: $runner" }
& (Join-Path $PSScriptRoot 'Invoke-ManagedJob.ps1') start @job
