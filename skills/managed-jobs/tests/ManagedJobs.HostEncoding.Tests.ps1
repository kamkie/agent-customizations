$ErrorActionPreference = 'Stop'
$scriptsRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
. (Join-Path $scriptsRoot 'ManagedJob.Common.ps1')
$pwsh = (Get-Process -Id $PID).Path
$temporaryRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$testRoot = Join-Path $temporaryRoot ('managed-jobs-host-encoding-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $testRoot

try {
    Set-ManagedJobStateRoot -Path $testRoot
    $jobId = 'host-encoding'
    $jobFile = Get-ManagedJobFile -Id $jobId
    $launchFile = Join-Path $testRoot "launch/$jobId.json"
    $logFile = Join-Path $testRoot "logs/$jobId.log"
    Write-ManagedJob -Path $jobFile -Job ([ordered]@{
        id = $jobId; status = 'starting'; lifetime = 'persistent'; keepTerminalOpen = $false
        executable = $pwsh; workingDirectory = $testRoot; logPath = $logFile
        hostPid = $null; hostStartedAtUtc = $null; startedAtUtc = $null
        finishedAtUtc = $null; exitCode = $null; error = $null
    })

    $childScript = Join-Path $testRoot 'WriteRawOutput.ps1'
    $stdoutLine = 'stdout: Zażółć gęślą jaźń'
    $stderrLine = 'stderr: Pchnąć w tę łódź jeża 🦔'
    @'
# Bypass PowerShell's own native output encoding and write BOM-free UTF-8.
$stdoutBytes = [Text.Encoding]::UTF8.GetBytes("stdout: Zażółć gęślą jaźń`n")
$stderrBytes = [Text.Encoding]::UTF8.GetBytes("stderr: Pchnąć w tę łódź jeża 🦔`n")
[Console]::OpenStandardOutput().Write($stdoutBytes, 0, $stdoutBytes.Length)
[Console]::OpenStandardError().Write($stderrBytes, 0, $stderrBytes.Length)
'@ | Set-Content -LiteralPath $childScript -Encoding utf8
    Write-ManagedJson -Path $launchFile -Value ([ordered]@{
        executable = $pwsh
        arguments = @('-NoProfile', '-File', $childScript)
        environment = @{}
    })

    # Give the real host a legacy code page in its own hidden process.
    $hostProbe = Join-Path $testRoot 'StartHostWithCodePage.ps1'
    @'
param([string]$HostFile, [string]$JobFile, [string]$LaunchFile)
$ErrorActionPreference = 'Stop'
[Text.Encoding]::RegisterProvider([Text.CodePagesEncodingProvider]::Instance)
[Console]::OutputEncoding = [Text.Encoding]::GetEncoding(852)
if ([Console]::OutputEncoding.CodePage -ne 852) { throw 'The host must run with code page 852.' }
& $HostFile -JobFile $JobFile -LaunchFile $LaunchFile
exit $LASTEXITCODE
'@ | Set-Content -LiteralPath $hostProbe -Encoding utf8

    $info = [Diagnostics.ProcessStartInfo]::new($pwsh)
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    foreach ($arg in @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $hostProbe,
            (Join-Path $scriptsRoot 'ManagedJob.Host.ps1'), $jobFile, $launchFile)) {
        $info.ArgumentList.Add($arg)
    }
    $process = [Diagnostics.Process]::Start($info)
    try {
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(30000)) {
            $process.Kill()
            $null = $process.WaitForExit(5000)
            throw 'The managed host timed out.'
        }
        $job = Read-ManagedJob -Path $jobFile
        if ($process.ExitCode -ne 0 -or $job.status -ne 'completed' -or $job.exitCode -ne 0) {
            throw "The managed host failed: $($stdout.Result) $($stderr.Result)"
        }
    } finally { $process.Dispose() }

    $log = [IO.File]::ReadAllLines($logFile, [Text.UTF8Encoding]::new($false, $true))
    if ($log -cnotcontains $stdoutLine -or $log -cnotcontains $stderrLine) {
        throw "The CP852 host must record both raw UTF-8 streams exactly. Log: $($log -join ' | ')"
    }
    Write-Host 'PASS: stdout and stderr were recorded as UTF-8 under CP852.'
} finally {
    if ([IO.Path]::GetDirectoryName($testRoot) -ne [IO.Path]::TrimEndingDirectorySeparator($temporaryRoot) -or
        ([IO.File]::GetAttributes($testRoot) -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Refusing to remove an unexpected test directory.'
    }
    Remove-Item -LiteralPath $testRoot -Recurse
}
