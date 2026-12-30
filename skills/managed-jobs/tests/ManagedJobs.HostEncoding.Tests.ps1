$ErrorActionPreference = 'Stop'
$scriptsRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
. (Join-Path $scriptsRoot 'ManagedJob.Common.ps1')
$pwsh = (Get-Process -Id $PID).Path
$temporaryRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$testRoot = Join-Path $temporaryRoot ('managed-jobs-host-encoding-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $testRoot

function Test-HostOutput {
    param([string]$Name, [string]$Executable, [string[]]$Arguments, [string[]]$ExpectedLines)

    $jobFile = Get-ManagedJobFile -Id $Name
    $launchFile = Join-Path $testRoot "launch/$Name.json"
    $logFile = Join-Path $testRoot "logs/$Name.log"
    Write-ManagedJob -Path $jobFile -Job ([ordered]@{
        id = $Name; status = 'starting'; lifetime = 'persistent'; keepTerminalOpen = $true
        executable = $Executable; workingDirectory = $testRoot; logPath = $logFile
        hostPid = $null; hostStartedAtUtc = $null; startedAtUtc = $null
        finishedAtUtc = $null; exitCode = $null; error = $null
    })
    Write-ManagedJson -Path $launchFile -Value ([ordered]@{
        executable = $Executable
        arguments = $Arguments
        environment = @{}
    })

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
            throw "The managed host failed for ${Name}: $($stdout.Result) $($stderr.Result)"
        }
    } finally { $process.Dispose() }

    $log = [IO.File]::ReadAllLines($logFile, [Text.UTF8Encoding]::new($false, $true))
    foreach ($line in $ExpectedLines) {
        if ($log -cnotcontains $line) { return "Unexpected output for ${Name}: $($log -join ' | ')" }
    }
    Write-Host "PASS: $Name stdout and stderr captured under CP852."
}

try {
    Set-ManagedJobStateRoot -Path $testRoot
    # Give each host its own hidden console and check that its caller regains the code page.
    $hostProbe = Join-Path $testRoot 'StartHostWithCodePage.ps1'
    @'
param([string]$HostFile, [string]$JobFile, [string]$LaunchFile)
$ErrorActionPreference = 'Stop'
[Text.Encoding]::RegisterProvider([Text.CodePagesEncodingProvider]::Instance)
[Console]::OutputEncoding = [Text.Encoding]::GetEncoding(852)
if ([Console]::OutputEncoding.CodePage -ne 852) { throw 'The host must run with code page 852.' }
& $HostFile -JobFile $JobFile -LaunchFile $LaunchFile
if ([Console]::OutputEncoding.CodePage -ne 852) { throw 'The host did not restore code page 852.' }
'@ | Set-Content -LiteralPath $hostProbe -Encoding utf8

    $rawScript = Join-Path $testRoot 'WriteRawOutput.ps1'
    @'
# Bypass PowerShell's own native output encoding and write BOM-free UTF-8.
$stdoutBytes = [Text.Encoding]::UTF8.GetBytes("stdout: Zażółć gęślą jaźń`n")
$stderrBytes = [Text.Encoding]::UTF8.GetBytes("stderr: Pchnąć w tę łódź jeża 🦔`n")
[Console]::OpenStandardOutput().Write($stdoutBytes, 0, $stdoutBytes.Length)
[Console]::OpenStandardError().Write($stderrBytes, 0, $stderrBytes.Length)
'@ | Set-Content -LiteralPath $rawScript -Encoding utf8

    $consoleScript = Join-Path $testRoot 'WriteConsoleOutput.ps1'
    @'
Write-Output 'stdout: Zażółć gęślą jaźń'
[Console]::Error.WriteLine('stderr: Pchnąć w tę łódź jeża')
'@ | Set-Content -LiteralPath $consoleScript -Encoding utf8

    $nodeScript = Join-Path $testRoot 'WriteNativeOutput.mjs'
    @'
process.stdout.write('stdout: Zażółć gęślą jaźń\n')
process.stderr.write('stderr: Pchnąć w tę łódź jeża 🦔\n')
'@ | Set-Content -LiteralPath $nodeScript -Encoding utf8
    $inProcessScript = Join-Path $testRoot 'InvokeNativeOutput.ps1'
    @'
& node.exe (Join-Path $PSScriptRoot 'WriteNativeOutput.mjs')
'@ | Set-Content -LiteralPath $inProcessScript -Encoding utf8

    $utf8Lines = @('stdout: Zażółć gęślą jaźń', 'stderr: Pchnąć w tę łódź jeża 🦔')
    $failures = @(
        Test-HostOutput -Name 'raw-utf8' -Executable $pwsh -Arguments @('-NoProfile', '-File', $rawScript) `
            -ExpectedLines $utf8Lines
        Test-HostOutput -Name 'console-encoded-pwsh' -Executable $pwsh -Arguments @('-NoProfile', '-File', $consoleScript) `
            -ExpectedLines @('stdout: Zażółć gęślą jaźń', 'stderr: Pchnąć w tę łódź jeża')
        Test-HostOutput -Name 'in-process-native' -Executable $inProcessScript -Arguments @() `
            -ExpectedLines $utf8Lines
    )
    if ($failures.Count -gt 0) { throw ($failures -join [Environment]::NewLine) }
} finally {
    if ([IO.Path]::GetDirectoryName($testRoot) -ne [IO.Path]::TrimEndingDirectorySeparator($temporaryRoot) -or
        ([IO.File]::GetAttributes($testRoot) -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Refusing to remove an unexpected test directory.'
    }
    Remove-Item -LiteralPath $testRoot -Recurse
}
