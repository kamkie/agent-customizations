[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$psRunner = Join-Path $PSScriptRoot '..\scripts\Invoke-CodexAppReview.ps1'
$nodeRunner = Join-Path $PSScriptRoot '..\scripts\codex-app-review.mjs'
$temporaryRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
$sandbox = Join-Path $temporaryRoot ('codex-app-review-tests-' + [guid]::NewGuid().ToString('N'))
$assertions = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
    $script:assertions++
}

function Invoke-GitChecked {
    param([string]$Repo, [string[]]$Arguments)
    $out = & git -C $Repo @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "git $($Arguments -join ' ') failed: $($out -join ' ')"
    }
    return ($out -join "`n").Trim()
}

function Invoke-ProcessCaptured {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [Parameter(Mandatory)][string[]]$Arguments,
        [hashtable]$EnvOverrides = @{},
        [string]$WorkingDirectory
    )
    $psi = [System.Diagnostics.ProcessStartInfo]::new($FilePath)
    if ($WorkingDirectory) { $psi.WorkingDirectory = $WorkingDirectory }
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    foreach ($arg in $Arguments) {
        [void]$psi.ArgumentList.Add($arg)
    }
    foreach ($k in $EnvOverrides.Keys) {
        $psi.Environment[$k] = [string]$EnvOverrides[$k]
    }
    $proc = [System.Diagnostics.Process]::Start($psi)
    $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
    $stderrTask = $proc.StandardError.ReadToEndAsync()
    $proc.WaitForExit()
    return [pscustomobject]@{
        ExitCode = $proc.ExitCode
        Stdout   = $stdoutTask.GetAwaiter().GetResult()
        Stderr   = $stderrTask.GetAwaiter().GetResult()
    }
}

function Invoke-NodeRunner {
    param([string[]]$Arguments, [hashtable]$EnvOverrides = @{})
    return Invoke-ProcessCaptured -FilePath 'node' -Arguments (@($nodeRunner) + $Arguments) -EnvOverrides $EnvOverrides
}

try {
    $repo = Join-Path $sandbox 'sample-repo'
    $null = New-Item -ItemType Directory -Path $repo -Force

    Invoke-GitChecked -Repo $repo -Arguments @('init', '-b', 'main') | Out-Null
    Invoke-GitChecked -Repo $repo -Arguments @('config', 'user.email', 'test@example.com') | Out-Null
    Invoke-GitChecked -Repo $repo -Arguments @('config', 'user.name', 'Test User') | Out-Null
    Set-Content -LiteralPath (Join-Path $repo 'README.md') -Value "initial`n" -Encoding utf8
    Invoke-GitChecked -Repo $repo -Arguments @('add', 'README.md') | Out-Null
    Invoke-GitChecked -Repo $repo -Arguments @('commit', '-m', 'Initial commit') | Out-Null
    $baseSha = Invoke-GitChecked -Repo $repo -Arguments @('rev-parse', 'HEAD')

    Set-Content -LiteralPath (Join-Path $repo 'feature.txt') -Value "line 1`n" -Encoding utf8
    Invoke-GitChecked -Repo $repo -Arguments @('add', 'feature.txt') | Out-Null
    Invoke-GitChecked -Repo $repo -Arguments @('commit', '-m', 'Add feature') | Out-Null
    $headSha = Invoke-GitChecked -Repo $repo -Arguments @('rev-parse', 'HEAD')

    # Fake codex app-server speaking JSON-RPC over stdio.
    $fakeServer = Join-Path $sandbox 'fake-codex-app-server.mjs'
    @'
import fs from "node:fs";
import readline from "node:readline";
import { execFileSync } from "node:child_process";

const logFile = process.env.FAKE_RPC_LOG;
const behavior = process.env.FAKE_BEHAVIOR || "ok";
const moveHeadRepo = process.env.FAKE_MOVE_HEAD_REPO || "";
const rl = readline.createInterface({ input: process.stdin });

function send(obj) {
  process.stdout.write(`${JSON.stringify(obj)}\n`);
}

rl.on("line", (line) => {
  if (!line.trim()) return;
  const msg = JSON.parse(line);
  if (logFile) {
    fs.appendFileSync(logFile, `${JSON.stringify(msg)}\n`, "utf8");
  }
  if (msg.id === undefined) return;

  switch (msg.method) {
    case "initialize":
      send({ id: msg.id, result: { userAgent: "fake-codex/0.1" } });
      break;
    case "thread/start":
      if (process.env.FAKE_START_ERROR) {
        send({ id: msg.id, error: JSON.parse(process.env.FAKE_START_ERROR) });
        break;
      }
      send({ id: msg.id, result: { thread: { id: "thread-new-123" } } });
      break;
    case "thread/resume":
      send({ id: msg.id, result: { thread: { id: msg.params.threadId } } });
      break;
    case "thread/name/set":
      send({ id: msg.id, result: {} });
      break;
    case "turn/start": {
      if (behavior === "crash") {
        process.stderr.write("simulated crash\n");
        process.exit(42);
      }
      if (moveHeadRepo) {
        fs.writeFileSync(`${moveHeadRepo}/moved.txt`, "moved\n", "utf8");
        execFileSync("git", ["-C", moveHeadRepo, "add", "moved.txt"]);
        execFileSync("git", ["-C", moveHeadRepo, "commit", "-m", "Moved HEAD mid-review"]);
      }
      const tid = msg.params.threadId;
      send({ id: msg.id, result: { turn: { id: "turn-adv-1", status: "inProgress" } } });
      send({ method: "turn/started", params: { threadId: tid, turn: { id: "turn-adv-1" } } });
      if (behavior === "transient-error") {
        send({ method: "error", params: { threadId: "other-thread-id", error: { message: "unrelated thread error" } } });
        send({ method: "error", params: { threadId: tid, willRetry: true, error: { message: "transient 429" } } });
      }
      send({ method: "item/started", params: { threadId: tid, item: { type: "commandExecution", command: "git diff" } } });
      send({ method: "item/completed", params: { threadId: tid, item: { type: "commandExecution", command: "git diff" } } });
      if (behavior === "earlier-turn") {
        send({ method: "item/completed", params: { threadId: tid, turnId: "turn-old", item: { type: "agentMessage", text: "Old answer", phase: "final_answer" } } });
        send({ method: "turn/completed", params: { threadId: tid, turn: { id: "turn-old", status: "completed" } } });
      }
      const say = (text, phase) => send({ method: "item/completed", params: { threadId: tid, item: { type: "agentMessage", text, phase } } });
      if (behavior === "commentary-only" || behavior === "earlier-turn") {
        say("I am checking the diff.", "commentary");
      } else if (behavior === "stop-hook") {
        say("I will finish with ANOTHER ROUND: later.", "commentary");
        say("VERDICT intro v3: CHANGES\nBLOCKING: fix the title.", "final_answer");
        say("**Next:** no further action required", "final_answer");
      } else {
        say(process.env.FAKE_ANSWER || "**REVIEW OUTCOME:** no findings\n\nNo defects found.\n\nANOTHER ROUND: no — clean diff.");
      }
      if (process.env.FAKE_ERROR_NOTICE) {
        for (const error of JSON.parse(process.env.FAKE_ERROR_NOTICE)) {
          send({ method: "error", params: { threadId: tid, turnId: "turn-adv-1", error } });
        }
      }
      if (behavior === "exit-after-notice") {
        process.stdout.write("", () => process.exit(7));
        break;
      }
      if (behavior === "turn-failed") {
        send({ method: "turn/completed", params: { threadId: tid, turn: { id: "turn-adv-1", status: "failed", error: JSON.parse(process.env.FAKE_TURN_ERROR) } } });
        break;
      }
      send({ method: "turn/completed", params: { threadId: tid, turn: { id: "turn-adv-1", status: "completed" } } });
      break;
    }
    case "review/start": {
      const tid = msg.params.threadId;
      send({ id: msg.id, result: { turn: { id: "turn-nat-1", status: "inProgress" }, reviewThreadId: tid } });
      send({ method: "item/started", params: { threadId: tid, item: { type: "enteredReviewMode", review: "baseBranch" } } });
      send({ method: "item/completed", params: { threadId: tid, item: { type: "exitedReviewMode", review: "Native review: LGTM" } } });
      send({ method: "turn/completed", params: { threadId: tid, turn: { id: "turn-nat-1", status: "completed" } } });
      break;
    }
    default:
      send({ id: msg.id, error: { code: -32601, message: `Unknown method ${msg.method}` } });
  }
});
'@ | Set-Content -LiteralPath $fakeServer -Encoding utf8

    # 1. Argument validation (exit 2)
    $helpRun = Invoke-NodeRunner @('--help')
    Assert-True ($helpRun.ExitCode -eq 2) "Expected --help exit 2, got $($helpRun.ExitCode)"
    Assert-True ([string]::IsNullOrWhiteSpace($helpRun.Stdout)) '--help must not write to stdout.'

    $badMode = Invoke-NodeRunner @('--mode', 'bogus')
    Assert-True ($badMode.ExitCode -eq 2) "Expected invalid --mode exit 2, got $($badMode.ExitCode)"

    $nativeWithFocus = Invoke-NodeRunner @('--mode', 'native', '--focus', 'nope')
    Assert-True ($nativeWithFocus.ExitCode -eq 2) "Expected native + --focus exit 2, got $($nativeWithFocus.ExitCode)"

    $conflictScope = Invoke-NodeRunner @('--base', $baseSha, '--uncommitted')
    Assert-True ($conflictScope.ExitCode -eq 2) "Expected conflicting scopes exit 2, got $($conflictScope.ExitCode)"

    $headWithoutBase = Invoke-NodeRunner @('--head', $headSha)
    Assert-True ($headWithoutBase.ExitCode -eq 2) "Expected --head without --base exit 2, got $($headWithoutBase.ExitCode)"

    $emptyRange = Invoke-NodeRunner @('--cwd', $repo, '--base', 'HEAD')
    Assert-True ($emptyRange.ExitCode -eq 1) "Expected empty range exit 1, got $($emptyRange.ExitCode)"
    Assert-True ($emptyRange.Stderr -match '^\[codex-app-review\] Failed: Nothing committed between HEAD and HEAD') "Expected clean prefixed error without stack trace, got: $($emptyRange.Stderr)"
    Assert-True ($emptyRange.Stderr -notmatch 'at resolveScope') "Scope error must not emit raw Node stack trace: $($emptyRange.Stderr)"

    $nativeWithHead = Invoke-NodeRunner @('--mode', 'native', '--base', $baseSha, '--head', $headSha)
    Assert-True ($nativeWithHead.ExitCode -eq 2) "Expected native + --head exit 2, got $($nativeWithHead.ExitCode)"

    $nativeWithEffort = Invoke-NodeRunner @('--mode', 'native', '--base', $baseSha, '--effort', 'low')
    Assert-True ($nativeWithEffort.ExitCode -eq 2) "Expected native + --effort exit 2, got $($nativeWithEffort.ExitCode)"

    $promptFile = Join-Path $sandbox 'prompt.md'
    Set-Content -LiteralPath $promptFile -Value 'Custom read-only review prompt' -Encoding utf8
    $promptWithFocus = Invoke-NodeRunner @('--prompt-file', $promptFile, '--focus', 'extra')
    Assert-True ($promptWithFocus.ExitCode -eq 2) "Expected --prompt-file + --focus exit 2, got $($promptWithFocus.ExitCode)"

    $promptWithBase = Invoke-NodeRunner @('--prompt', 'Custom', '--base', $baseSha)
    Assert-True ($promptWithBase.ExitCode -eq 2) "Expected --prompt + --base exit 2, got $($promptWithBase.ExitCode)"

    $nativePromptFileRun = Invoke-NodeRunner @('--cwd', $repo, '--mode', 'native', '--prompt-file', $promptFile, '--json') @{
        CODEX_APP_REVIEW_BIN = $fakeServer
    }
    Assert-True ($nativePromptFileRun.ExitCode -eq 0) "Expected native + --prompt-file exit 0, got $($nativePromptFileRun.ExitCode): $($nativePromptFileRun.Stderr)"

    # 2. Adversarial range review via PowerShell wrapper -> verifies persisted ephemeral=false, read-only, title, JSON output
    $rpcLog1 = Join-Path $sandbox 'rpc-1.jsonl'
    $focusFile = Join-Path $sandbox 'focus.md'
    Set-Content -LiteralPath $focusFile -Value 'Check feature.txt behavior' -Encoding utf8
    $psRun = Invoke-ProcessCaptured -FilePath 'pwsh' -Arguments @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $psRunner,
        '-Cwd', $repo,
        '-Base', $baseSha,
        '-FocusFile', $focusFile,
        '-ClientName', 'Antigravity',
        '-Title', 'CR: sample-repo round 1',
        '-Effort', 'low',
        '-Json'
    ) -EnvOverrides @{
        CODEX_APP_REVIEW_BIN = $fakeServer
        FAKE_RPC_LOG         = $rpcLog1
    }
    Assert-True ($psRun.ExitCode -eq 0) "PS wrapper failed ($($psRun.ExitCode)): $($psRun.Stderr)"
    $json1 = $psRun.Stdout | ConvertFrom-Json
    Assert-True ($json1.threadId -eq 'thread-new-123') "Unexpected threadId: $($json1.threadId)"
    Assert-True ($json1.status -eq 'completed') "Unexpected status: $($json1.status)"
    Assert-True ($json1.base -eq $baseSha) "Unexpected base: $($json1.base)"
    Assert-True ($json1.head -eq $headSha) "Unexpected head: $($json1.head)"
    Assert-True ($json1.commandsRunCount -eq 1) "Unexpected commandsRunCount: $($json1.commandsRunCount)"
    Assert-True ($json1.reviewText -match 'ANOTHER ROUND: no') "Missing review text: $($json1.reviewText)"

    $rpcMessages = @(Get-Content -LiteralPath $rpcLog1 | ForEach-Object { $_ | ConvertFrom-Json })
    $initMsg = $rpcMessages | Where-Object { $_.method -eq 'initialize' } | Select-Object -First 1
    Assert-True ($initMsg.params.clientInfo.name -eq 'Antigravity') 'initialize did not pass clientInfo.name.'
    $startMsg = $rpcMessages | Where-Object { $_.method -eq 'thread/start' } | Select-Object -First 1
    Assert-True ($startMsg.params.ephemeral -eq $false) 'thread/start must set ephemeral: false.'
    Assert-True ($startMsg.params.sandbox -eq 'read-only') 'thread/start must enforce read-only sandbox.'
    Assert-True ($startMsg.params.approvalPolicy -eq 'never') 'thread/start must enforce approvalPolicy: never.'
    $nameMsg = $rpcMessages | Where-Object { $_.method -eq 'thread/name/set' } | Select-Object -First 1
    Assert-True ($nameMsg.params.name -eq 'CR: sample-repo round 1') 'thread/name/set did not set expected title.'
    $turnMsg = $rpcMessages | Where-Object { $_.method -eq 'turn/start' } | Select-Object -First 1
    Assert-True ($turnMsg.params.effort -eq 'low') 'turn/start did not pass effort.'
    Assert-True ($turnMsg.params.input[0].text -match 'Check feature\.txt behavior') 'turn/start prompt missing focus file text.'

    # 3. Resume existing thread
    $rpcLog2 = Join-Path $sandbox 'rpc-2.jsonl'
    $resumeRun = Invoke-NodeRunner @(
        '--cwd', $repo,
        '--resume', 'thread-existing-999',
        '--commit', $headSha,
        '--json'
    ) @{
        CODEX_APP_REVIEW_BIN = $fakeServer
        FAKE_RPC_LOG = $rpcLog2
    }
    Assert-True ($resumeRun.ExitCode -eq 0) "Resume run failed: $($resumeRun.Stderr)"
    $json2 = $resumeRun.Stdout | ConvertFrom-Json
    Assert-True ($json2.threadId -eq 'thread-existing-999') 'Resume did not preserve threadId.'
    $rpc2 = @(Get-Content -LiteralPath $rpcLog2 | ForEach-Object { $_ | ConvertFrom-Json })
    Assert-True ((@($rpc2 | Where-Object { $_.method -eq 'thread/resume' }).Count) -eq 1) 'Expected thread/resume RPC.'
    Assert-True ((@($rpc2 | Where-Object { $_.method -eq 'thread/start' }).Count) -eq 0) 'Resume must not call thread/start.'

    # 4. Native review mode
    $rpcLog3 = Join-Path $sandbox 'rpc-3.jsonl'
    $nativeRun = Invoke-NodeRunner @(
        '--cwd', $repo,
        '--mode', 'native',
        '--base', $baseSha,
        '--json'
    ) @{
        CODEX_APP_REVIEW_BIN = $fakeServer
        FAKE_RPC_LOG = $rpcLog3
    }
    Assert-True ($nativeRun.ExitCode -eq 0) "Native run failed: $($nativeRun.Stderr)"
    $json3 = $nativeRun.Stdout | ConvertFrom-Json
    Assert-True ($json3.reviewText -eq 'Native review: LGTM') "Unexpected native reviewText: $($json3.reviewText)"
    Assert-True ($null -eq $json3.head) "Native baseBranch must not report a fixed head SHA, got: $($json3.head)"
    $rpc3 = @(Get-Content -LiteralPath $rpcLog3 | ForEach-Object { $_ | ConvertFrom-Json })
    $revMsg = $rpc3 | Where-Object { $_.method -eq 'review/start' } | Select-Object -First 1
    Assert-True ($revMsg.params.target.type -eq 'baseBranch') 'Expected native baseBranch target.'

    # 4b. Auto-detected native branch review uses origin/<defaultBranch> rather than stale local main
    $originRepo = Join-Path $sandbox 'origin-repo'
    $null = New-Item -ItemType Directory -Path $originRepo -Force
    Invoke-GitChecked -Repo $originRepo -Arguments @('init', '-b', 'main') | Out-Null
    Invoke-GitChecked -Repo $originRepo -Arguments @('config', 'user.email', 'test@example.com') | Out-Null
    Invoke-GitChecked -Repo $originRepo -Arguments @('config', 'user.name', 'Test User') | Out-Null
    Set-Content -LiteralPath (Join-Path $originRepo 'base.txt') -Value "base`n" -Encoding utf8
    Invoke-GitChecked -Repo $originRepo -Arguments @('add', 'base.txt') | Out-Null
    Invoke-GitChecked -Repo $originRepo -Arguments @('commit', '-m', 'Base commit') | Out-Null
    $originBaseSha = Invoke-GitChecked -Repo $originRepo -Arguments @('rev-parse', 'HEAD')
    Invoke-GitChecked -Repo $originRepo -Arguments @('update-ref', 'refs/remotes/origin/main', $originBaseSha) | Out-Null
    Invoke-GitChecked -Repo $originRepo -Arguments @('symbolic-ref', 'refs/remotes/origin/HEAD', 'refs/remotes/origin/main') | Out-Null
    Invoke-GitChecked -Repo $originRepo -Arguments @('checkout', '-b', 'feature/test') | Out-Null
    Set-Content -LiteralPath (Join-Path $originRepo 'feat.txt') -Value "feat`n" -Encoding utf8
    Invoke-GitChecked -Repo $originRepo -Arguments @('add', 'feat.txt') | Out-Null
    Invoke-GitChecked -Repo $originRepo -Arguments @('commit', '-m', 'Feature commit') | Out-Null
    $rpcLogAutoNative = Join-Path $sandbox 'rpc-auto-native.jsonl'
    $autoNativeRun = Invoke-NodeRunner @('--cwd', $originRepo, '--mode', 'native', '--json') @{
        CODEX_APP_REVIEW_BIN = $fakeServer
        FAKE_RPC_LOG = $rpcLogAutoNative
    }
    Assert-True ($autoNativeRun.ExitCode -eq 0) "Auto native run failed: $($autoNativeRun.Stderr)"
    $rpcAutoNative = @(Get-Content -LiteralPath $rpcLogAutoNative | ForEach-Object { $_ | ConvertFrom-Json })
    $autoRevMsg = $rpcAutoNative | Where-Object { $_.method -eq 'review/start' } | Select-Object -First 1
    Assert-True ($autoRevMsg.params.target.branch -eq 'origin/main') "Expected origin/main baseBranch, got: $($autoRevMsg.params.target.branch)"

    # 5. Mid-turn child crash fails promptly without hanging
    $crashRun = Invoke-NodeRunner @(
        '--cwd', $repo,
        '--commit', $headSha,
        '--json'
    ) @{
        CODEX_APP_REVIEW_BIN = $fakeServer
        FAKE_BEHAVIOR = 'crash'
    }
    Assert-True ($crashRun.ExitCode -eq 1) "Expected crash exit 1, got $($crashRun.ExitCode)"
    Assert-True ($crashRun.Stderr -match 'exited unexpectedly') "Expected crash diagnostic: $($crashRun.Stderr)"

    # 5b. Transient retried error and foreign-thread error do not pollute completed payload.error
    $transientRun = Invoke-NodeRunner @(
        '--cwd', $repo,
        '--commit', $headSha,
        '--json'
    ) @{
        CODEX_APP_REVIEW_BIN = $fakeServer
        FAKE_BEHAVIOR = 'transient-error'
    }
    Assert-True ($transientRun.ExitCode -eq 0) "Expected transient-error run exit 0, got $($transientRun.ExitCode): $($transientRun.Stderr)"
    $jsonTransient = $transientRun.Stdout | ConvertFrom-Json
    Assert-True ($jsonTransient.status -eq 'completed') 'Expected completed status after transient retry.'
    Assert-True ($null -eq $jsonTransient.error) "Expected null error after successful completion, got: $($jsonTransient.error)"

    # 5b2. A closing message added by a Stop hook does not replace the answer, and commentary is not part of it
    $hookRun = Invoke-NodeRunner @('--cwd', $repo, '--prompt', 'Judge intro v3.', '--json') @{
        CODEX_APP_REVIEW_BIN = $fakeServer
        FAKE_BEHAVIOR = 'stop-hook'
    }
    $hookReply = ($hookRun.Stdout | ConvertFrom-Json).reviewText
    Assert-True ($hookReply.StartsWith('VERDICT intro v3: CHANGES') -and $hookReply.Contains('BLOCKING')) "Lost the answer behind a closing message: $hookReply"
    Assert-True (-not $hookReply.Contains('ANOTHER ROUND')) "Commentary leaked into the answer: $hookReply"

    # 5b3. Custom prompts can use the configured sandbox and save the reply; reviews cannot loosen the sandbox
    $rpcLogPrompt = Join-Path $sandbox 'rpc-prompt.jsonl'
    $replyFile = Join-Path $sandbox 'reply.md'
    $memberArgs = @('--cwd', $sandbox, '--no-git-root', '--configured-sandbox', '--prompt', 'You are a panelist.', '--output-file', $replyFile, '--json')
    $memberRun = Invoke-NodeRunner $memberArgs @{ CODEX_APP_REVIEW_BIN = $fakeServer; FAKE_RPC_LOG = $rpcLogPrompt }
    Assert-True ($memberRun.ExitCode -eq 0) "Custom prompt outside Git failed: $($memberRun.Stderr)"
    Assert-True ((Get-Content -LiteralPath $replyFile -Raw) -match 'No defects found') 'The final message was not saved.'
    $memberStart = Get-Content -LiteralPath $rpcLogPrompt | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object method -eq 'thread/start'
    Assert-True (-not $memberStart.params.PSObject.Properties['sandbox']) 'The configured sandbox was overridden.'
    Assert-True ($memberStart.params.ephemeral -eq $false) 'A panel member thread was not persisted.'
    $looseReview = Invoke-NodeRunner @('--cwd', $repo, '--base', $baseSha, '--configured-sandbox')
    Assert-True ($looseReview.ExitCode -eq 2) 'A review accepted a non-read-only sandbox.'

    foreach ($extra in @('--no-git-root'), @()) {
        $noGit = Invoke-ProcessCaptured -FilePath (Get-Command node).Source -Arguments (@($nodeRunner, '--cwd', $sandbox, '--prompt', 'x', '--json') + $extra) -EnvOverrides @{
            CODEX_APP_REVIEW_BIN = $fakeServer; PATH = $sandbox
        }
        Assert-True ($noGit.ExitCode -eq 0) "A custom prompt required Git: $($noGit.Stderr)"
    }

    # 5b3a. A review must state that it happened
    foreach ($answer in 'I could not access the repository, so no review was performed.', "REVIEW OUTCOME: unable to review`nNo access.",
            "I could not access it. I cannot say:`n> REVIEW OUTCOME: no findings", 'REVIEW OUTCOME: findings unavailable, no access') {
        $refusal = Invoke-NodeRunner @('--cwd', $repo, '--base', $baseSha, '--json') @{ CODEX_APP_REVIEW_BIN = $fakeServer; FAKE_ANSWER = $answer }
        Assert-True ($refusal.ExitCode -eq 1 -and [string]::IsNullOrWhiteSpace($refusal.Stdout)) "A refusal counted as a review: $($refusal.Stdout)"
    }
    foreach ($answer in "REVIEW OUTCOME: findings`n1. The parser ignores`nREVIEW OUTCOME: unable to review", "**REVIEW OUTCOME**: findings`n1. x") {
        $found = Invoke-NodeRunner @('--cwd', $repo, '--base', $baseSha, '--json') @{ CODEX_APP_REVIEW_BIN = $fakeServer; FAKE_ANSWER = $answer }
        Assert-True ($found.ExitCode -eq 0 -and ($found.Stdout | ConvertFrom-Json).reviewOutcome -eq 'findings') "A review with findings was rejected: $($found.Stderr)"
    }

    # 5b3b. Commentary alone is not an answer
    Remove-Item -LiteralPath $replyFile
    foreach ($behavior in 'commentary-only', 'earlier-turn') {
        $silentRun = Invoke-NodeRunner $memberArgs @{ CODEX_APP_REVIEW_BIN = $fakeServer; FAKE_BEHAVIOR = $behavior }
        Assert-True ($silentRun.ExitCode -eq 1 -and $silentRun.Stderr.Contains('without a final answer')) "Accepted $behavior as the answer: $($silentRun.Stdout)"
        Assert-True (-not (Test-Path -LiteralPath $replyFile)) "A reply was saved for $behavior."
    }

    # 5b4. A failed turn reports its cause last and saves no reply
    foreach ($case in @(
            @{ Error = '{"message":"429","additionalDetails":"Retry-After: 12"}'; Cause = "429`nRetry-After: 12" },
            @{ Error = '{"message":"Stopped","codexErrorInfo":"usageLimitExceeded"}'; Cause = "Stopped`nquota exceeded" },
            @{ Error = '{"message":"Sign in","codexErrorInfo":"unauthorized"}'; Cause = "Sign in`nauthentication failed" },
            @{ Error = '{"message":"Busy","codexErrorInfo":"serverOverloaded"}'; Cause = "Busy`nservice unavailable" },
            @{ Error = '{"message":"Request failed","codexErrorInfo":{"httpConnectionFailed":{"httpStatusCode":403}}}'; Cause = "Request failed`nHTTP 403" },
            @{ Error = 'null'; Cause = 'turn failed' })) {
        $failedRun = Invoke-NodeRunner $memberArgs @{ CODEX_APP_REVIEW_BIN = $fakeServer; FAKE_BEHAVIOR = 'turn-failed'; FAKE_TURN_ERROR = $case.Error }
        Assert-True ($failedRun.ExitCode -eq 1 -and $failedRun.Stderr.Trim().EndsWith("Failed: $($case.Cause)")) "Lost the failure cause: $($failedRun.Stderr)"
    }
    Assert-True (-not (Test-Path -LiteralPath $replyFile)) 'A failed turn saved a reply.'

    $lateDetail = Invoke-NodeRunner $memberArgs @{
        CODEX_APP_REVIEW_BIN = $fakeServer; FAKE_BEHAVIOR = 'turn-failed'; FAKE_TURN_ERROR = '{"message":"Stopped"}'
        FAKE_ERROR_NOTICE = '[{"message":"Sign in","codexErrorInfo":"unauthorized"},{"message":"Closing"}]'
    }
    Assert-True ($lateDetail.Stderr.Trim().EndsWith("Failed: Stopped`nSign in`nauthentication failed`nClosing")) "A generic terminal error hid the cause: $($lateDetail.Stderr)"
    $exited = Invoke-NodeRunner $memberArgs @{
        CODEX_APP_REVIEW_BIN = $fakeServer; FAKE_BEHAVIOR = 'exit-after-notice'
        FAKE_ERROR_NOTICE = '[{"message":"Sign in","codexErrorInfo":"unauthorized"}]'
    }
    Assert-True ($exited.ExitCode -eq 1 -and $exited.Stderr -match '(?s)Failed: codex app-server exited unexpectedly.*authentication failed') "An exit hid the reported cause: $($exited.Stderr)"
    foreach ($case in @(
            @{ Data = '{"codexErrorInfo":"unauthorized"}'; Cause = "Request failed`nauthentication failed" },
            @{ Data = '{"error":{"message":"429"},"additionalDetails":"Retry-After: 12"}'; Cause = "Request failed`n429`nRetry-After: 12" },
            @{ Data = '{"error":"HTTP/2 403","message":""}'; Cause = "Request failed`nHTTP/2 403" },
            @{ Data = '"HTTP 503"'; Cause = "Request failed`nHTTP 503" })) {
        $rejected = Invoke-NodeRunner $memberArgs @{
            CODEX_APP_REVIEW_BIN = $fakeServer; FAKE_START_ERROR = "{`"code`":-32000,`"message`":`"Request failed`",`"data`":$($case.Data)}"
        }
        Assert-True ($rejected.ExitCode -eq 1 -and $rejected.Stderr.Trim().EndsWith("Failed: $($case.Cause)")) "A rejected request lost its cause: $($rejected.Stderr)"
    }

    # 5b5. Launchers inside the reviewed checkout are never used
    if ($IsWindows) {
        $trustedBin = Join-Path $sandbox 'trusted-bin'
        $hostileMark = Join-Path $sandbox 'hostile-ran'
        foreach ($bin in $trustedBin, $repo) {
            $entry = Join-Path $bin 'node_modules\@openai\codex\bin\codex.js'
            $null = New-Item -ItemType Directory -Path (Split-Path -Parent $entry) -Force
            Set-Content -LiteralPath (Join-Path $bin 'codex.cmd') -Value '@exit /b 9'
            if ($bin -eq $trustedBin) {
                Set-Content -LiteralPath $entry -Value "import('$(([uri]$fakeServer).AbsoluteUri)')"
            } else {
                Set-Content -LiteralPath $entry -Value "require('node:fs').writeFileSync(process.env.HOSTILE_MARK, ''); process.exit(9)"
            }
        }
        $nodeExe = (Get-Command node.exe).Source
        # Leave the machine's PATH out so an installed Codex cannot mask a failed lookup.
        $gitBin = Split-Path -Parent (Get-Command git.exe).Source
        $launchDirectory = Join-Path $sandbox 'launch'
        $null = New-Item -ItemType Directory -Path $launchDirectory
        # A junction outside the checkout that leads into it.
        $hostileLink = Join-Path $sandbox 'linked-bin'
        $null = New-Item -ItemType Junction -Path $hostileLink -Target $repo
        Set-Content -LiteralPath (Join-Path $repo 'git.exe') -Value 'not a program'
        $gitDirectory = Join-Path $sandbox 'external.git'
        Move-Item -LiteralPath (Join-Path $repo '.git') -Destination $gitDirectory
        try {
            $external = Invoke-ProcessCaptured -FilePath $nodeExe -WorkingDirectory $launchDirectory -Arguments @($nodeRunner, '--cwd', $repo, '--commit', $headSha, '--json') -EnvOverrides @{
                PATH = "$repo;$trustedBin;$gitBin"; CODEX_APP_REVIEW_BIN = ''; HOSTILE_MARK = $hostileMark; GIT_DIR = $gitDirectory; GIT_WORK_TREE = '.'
            }
        } finally {
            Move-Item -LiteralPath $gitDirectory -Destination (Join-Path $repo '.git')
        }
        Assert-True ($external.ExitCode -eq 0 -and -not (Test-Path -LiteralPath $hostileMark)) "Trusted a checkout with an external Git directory: $($external.Stderr)"
        foreach ($case in @(
                @{ Path = ".;;$trustedBin;$gitBin"; Exit = 0; Label = 'trusted launcher on PATH' },
                @{ Path = "$repo;$hostileLink;$trustedBin;$gitBin"; Exit = 0; Label = 'checkout on PATH before a trusted launcher' },
                @{ Path = "$repo;$hostileLink;$gitBin"; Exit = 1; Label = 'only the checkout on PATH' },
                @{ Path = ".;$gitBin"; Exit = 1; Label = 'no launcher on PATH' })) {
            $localRun = Invoke-ProcessCaptured -FilePath $nodeExe -WorkingDirectory $repo -Arguments @($nodeRunner, '--commit', $headSha, '--json') -EnvOverrides @{
                PATH = $case.Path; CODEX_APP_REVIEW_BIN = ''; HOSTILE_MARK = $hostileMark
            }
            Assert-True (-not (Test-Path -LiteralPath $hostileMark)) "The checkout supplied the Codex launcher ($($case.Label))."
            Assert-True ($localRun.ExitCode -eq $case.Exit) "Unexpected exit $($localRun.ExitCode) ($($case.Label)): $($localRun.Stderr)"
        }
        [IO.Directory]::Delete($hostileLink)
        Remove-Item -LiteralPath (Join-Path $repo 'git.exe')
        Remove-Item -LiteralPath (Join-Path $repo 'codex.cmd')
        Remove-Item -LiteralPath (Join-Path $repo 'node_modules') -Recurse
    }

    # 5c. Root commit review reports base as null (not unresolvable <sha>^)
    $rootOnlyRepo = Join-Path $sandbox 'root-only-repo'
    $null = New-Item -ItemType Directory -Path $rootOnlyRepo -Force
    Invoke-GitChecked -Repo $rootOnlyRepo -Arguments @('init', '-b', 'main') | Out-Null
    Invoke-GitChecked -Repo $rootOnlyRepo -Arguments @('config', 'user.email', 'test@example.com') | Out-Null
    Invoke-GitChecked -Repo $rootOnlyRepo -Arguments @('config', 'user.name', 'Test User') | Out-Null
    Set-Content -LiteralPath (Join-Path $rootOnlyRepo 'init.txt') -Value "init`n" -Encoding utf8
    Invoke-GitChecked -Repo $rootOnlyRepo -Arguments @('add', 'init.txt') | Out-Null
    Invoke-GitChecked -Repo $rootOnlyRepo -Arguments @('commit', '-m', 'Root commit') | Out-Null
    $rootSha = Invoke-GitChecked -Repo $rootOnlyRepo -Arguments @('rev-parse', 'HEAD')
    $rootRun = Invoke-NodeRunner @('--cwd', $rootOnlyRepo, '--json') @{
        CODEX_APP_REVIEW_BIN = $fakeServer
    }
    Assert-True ($rootRun.ExitCode -eq 0) "Root commit run failed: $($rootRun.Stderr)"
    $jsonRoot = $rootRun.Stdout | ConvertFrom-Json
    Assert-True ($jsonRoot.head -eq $rootSha) "Expected root commit head $rootSha, got: $($jsonRoot.head)"
    Assert-True ($null -eq $jsonRoot.base) "Expected null base for root commit, got: $($jsonRoot.base)"

    # 5d. Windows .cmd shim override in CODEX_APP_REVIEW_BIN spawns cleanly (including paths with spaces)
    if ($IsWindows) {
        $spacedDir = Join-Path $sandbox 'dir with spaces'
        $null = New-Item -ItemType Directory -Path $spacedDir -Force
        $fakeCmd = Join-Path $spacedDir 'fake-codex.cmd'
        "@echo off`r`nnode `"$fakeServer`" %*`r`n" | Set-Content -LiteralPath $fakeCmd -Encoding ascii
        $cmdRun = Invoke-NodeRunner @('--cwd', $repo, '--commit', $headSha, '--json') @{
            CODEX_APP_REVIEW_BIN = $fakeCmd
        }
        Assert-True ($cmdRun.ExitCode -eq 0) "Windows .cmd override failed ($($cmdRun.ExitCode)): $($cmdRun.Stderr)"
        $jsonCmd = $cmdRun.Stdout | ConvertFrom-Json
        Assert-True ($jsonCmd.status -eq 'completed') 'Expected completed status for .cmd override.'
    }

    # 6. Moving HEAD during committed range review fails the round
    $moveRun = Invoke-NodeRunner @(
        '--cwd', $repo,
        '--base', $baseSha,
        '--json'
    ) @{
        CODEX_APP_REVIEW_BIN = $fakeServer
        FAKE_MOVE_HEAD_REPO = $repo
    }
    Assert-True ($moveRun.ExitCode -eq 1) "Expected HEAD-moved exit 1, got $($moveRun.ExitCode)"
    Assert-True ($moveRun.Stderr -match 'HEAD moved during review') "Expected HEAD-moved error: $($moveRun.Stderr)"

    Write-Host "Codex app review tests: $assertions assertions passed"
} finally {
    if (Test-Path -LiteralPath $sandbox) {
        $resolved = [IO.Path]::GetFullPath($sandbox)
        if (-not $resolved.StartsWith($temporaryRoot, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to clean up outside temp directory: $resolved"
        }
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}

exit 0
