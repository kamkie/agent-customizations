# Deployment

This guide owns validation, live-drift inspection, and activation of the reviewed sources declared in [`config/manifest.json`](../config/manifest.json) for Codex, Claude Code, GitHub Copilot, and Antigravity.

## Authorization boundary

Deploy when requested or triggered by the owner’s merge report under [the repository workflow](../AGENTS.md#request-authority). Apply the reviewed change without another permission prompt.

Edit the reviewed sources in this repository, not their installed copies. Verification, tests, and status inspection do not deploy changes.

## Requirements

- PowerShell 7
- Git for clean-branch deployment checks
- A local Codex, Claude Code, GitHub Copilot, and/or Antigravity installation

## Validate the reviewed source

Run structural and publication-safety verification:

```powershell
pwsh ./scripts/verify.ps1
```

Run the full deterministic test suite (which runs `verify.ps1` plus all deterministic tests and sandbox deployment smoke tests):

```powershell
pwsh ./scripts/test.ps1
```

The smoke test installs into temporary sandboxes. It does not write to the live Codex, Claude Code, GitHub Copilot, or Antigravity configuration directories.

## Inspect live drift

Compare live installations with the reviewed source:

```powershell
pwsh ./scripts/status.ps1
```

Inspect one target:

```powershell
pwsh ./scripts/status.ps1 -Target Codex
pwsh ./scripts/status.ps1 -Target Claude
pwsh ./scripts/status.ps1 -Target Copilot
pwsh ./scripts/status.ps1 -Target Antigravity
```

`CODEX_HOME`, `CLAUDE_CONFIG_DIR`, `COPILOT_HOME`, and `ANTIGRAVITY_CONFIG_DIR` select non-default live directories. For one-off inspection, pass `-CodexHome <path>`, `-ClaudeHome <path>`, `-CopilotHome <path>`, or `-AntigravityHome <path>`.

The status command reports managed files as in sync, missing, different, or extra. It exits with status 1 when it detects drift. Drift is evidence to review; it is not permission to install.

For Codex upgrades, also [check the local model prompt setting](#switch-to-stock-codex-prompts). A clean status can coexist with an active Sol 6.1 override.

Before activation, review the content differences in each drifted instruction file. Reconcile live-only guidance with the reviewed sources before replacing the file. Keep backups for recovery.

Compare the composed global instructions from the repository root (diff exit code 1 means differences were found):

```powershell
. ./scripts/AgentCustomization.Common.ps1
$reviewedHashes = @{}
foreach ($targetName in Get-CustomizationTargetNames -Target All) {
    $targetConfig = Get-CustomizationTarget -Name $targetName
    $liveRoot = Resolve-CustomizationHome -TargetName $targetName
    $liveFile = Join-Path $liveRoot $targetConfig.instructions.destination
    # Capture before reading the diff; do not refresh it after a concurrent edit.
    $reviewedHashes[$targetName] = Get-CustomizationInstructionHash -Path $liveFile
    if (Test-Path -LiteralPath $liveFile -PathType Leaf) {
        $compiledFile = [IO.Path]::GetTempFileName()
        try {
            [IO.File]::WriteAllText($compiledFile,
                (Get-CustomizationInstructionContent -Target $targetConfig))
            git diff --no-index -- $compiledFile $liveFile
            if ($LASTEXITCODE -gt 1) { throw "Cannot compare $targetName instructions." }
        } finally {
            Remove-Item -LiteralPath $compiledFile
        }
    } else {
        Write-Host "$targetName instructions are missing; no live content to compare."
    }
}
```

## Preview activation

Preview all target changes without writing to any live installation:

```powershell
pwsh ./scripts/install.ps1 -WhatIf
```

Preview one target or an alternate home:

```powershell
pwsh ./scripts/install.ps1 -Target Codex -WhatIf
pwsh ./scripts/install.ps1 -Target Claude -ClaudeHome <path> -WhatIf
pwsh ./scripts/install.ps1 -Target Copilot -CopilotHome <path> -WhatIf
pwsh ./scripts/install.ps1 -Target Antigravity -AntigravityHome <path> -WhatIf
```

The installer runs repository verification and its clean-`main` safeguards before producing a preview. `-WhatIf` does not bypass those safeguards, so run previews from a clean, current `main` checkout.

## Activate reviewed changes

Deploy from a clean, current `main` checkout:

```powershell
git switch main
git pull --ff-only
git status --short --branch
```

Install all targets, keeping the hashes from the content comparison above:

```powershell
./scripts/install.ps1 -ExpectedInstructionHashes $reviewedHashes
```

Install only one target:

```powershell
./scripts/install.ps1 -Target Codex `
    -ExpectedInstructionHashes @{ codex = $reviewedHashes.codex }
./scripts/install.ps1 -Target Claude `
    -ExpectedInstructionHashes @{ claude = $reviewedHashes.claude }
./scripts/install.ps1 -Target Copilot `
    -ExpectedInstructionHashes @{ copilot = $reviewedHashes.copilot }
./scripts/install.ps1 -Target Antigravity `
    -ExpectedInstructionHashes @{ antigravity = $reviewedHashes.antigravity }
```

The installer verifies the repository before writing and refuses dirty, detached, or non-`main` checkouts by default. `-AllowDirty` and `-AllowNonMain` are explicit safeguards for exceptional use.

Only drifted managed files are replaced. The installer composes `global/shared.md` with each target's `global/agents/<target>.md` into its destination file (`verify.ps1` enforces Codex 0.172.0's 32,768 UTF-8 byte limit independently on the global Codex `AGENTS.md` and on the repository `AGENTS.md` while reporting `combinedCodexInstructionBytes` as informational telemetry, and enforces Antigravity's 24,000 UTF-8 byte per-file rule cap). For each deployed skill, the installer copies shared files plus only the matching target's `agents/<target>.md` and `agents/<target>-references/`, excluding `tests/` and other targets' overlay files. Existing files are backed up under a timestamped `customization-backups` directory in the selected target home, and the installer checks for remaining drift before it succeeds. Backups rename directories within the same volume; cross-volume directory junctions are not supported.

`status.ps1` reports `instructionHash` for each composed instruction file: `missing` when absent, or `null` with `instructionHashError` when hashing fails. A hash error causes a nonzero exit without erasing the drift report.

A hash proves file identity, not content review. Pass `-ExpectedInstructionHashes` as a PowerShell map with exactly the selected targets, using the same homes as the comparison. Remove the retired `-ExpectedModelInstructionHashes` argument from older deployment commands.

The installer checks all selected instruction files before writing any target, including during preview, and rechecks each target before replacing files. If a file changed or appeared after review, reread and reconcile it before refreshing its hash. This guard is not an atomic lock; coordinate active writers before activation.

## Preview a hook transition

For a complete side-by-side build, [export isolated profiles](profiles.md).
The compatibility selection preserves the current mapping.

Removing a hook from a manifest can leave its previous registration and script
in place while status reports zero drift. Before editing the current manifest,
compare it with a proposed JSON copy using the [read-only preview](../scripts/preview-hook-transition.ps1).
The first command compares the files offline. The second also checks the old
bindings in two example installation directories.

```powershell
pwsh ./scripts/preview-hook-transition.ps1 -CandidateManifest ./.tmp/candidate.json
pwsh ./scripts/preview-hook-transition.ps1 -CandidateManifest ./.tmp/candidate.json -CodexHome ./.tmp/codex -ClaudeHome ./.tmp/claude
```

The JSON lists changes to current Codex and Claude Code bindings by target and ID.
`Omitted` means the binding disappeared, `Retired` identifies explicit cleanup,
and `Changed` shows the old and new definitions. Review `Conflict` for duplicate
IDs, inconsistent retirement details or cleanup that would remove a needed
script or its containing skill. Moving a binding in the same settings file
can free the old path for cleanup under a separate ID when no other entry
uses it. A different settings file leaves the first registration in place. Copilot and
Antigravity currently have no active bindings. New IDs alone fall outside this comparison.

`previousHomeState` is null for an unspecified home. `InSync` means the previous
registration or script still matches, even for an omitted hook. `Missing` means
no recognized match. Check `Different` and `Unknown` for local edits or invalid
files. A match alone cannot establish ownership or client trust. Review the
listed instruction sources together, including the shared closing convention
and Claude Code’s Stop correction when changing `closing-phrase-stop`.

## Apply hook changes

Codex requires separate review and trust for new or changed personal hook definitions. After a Codex deployment changes hooks, start Codex, open `/hooks`, and trust each reviewed definition. Repository status proves source and registration equality, but it cannot prove Codex's per-definition trust state.

Claude Code applies changed hook definitions when a new session starts. Sessions already running keep the hook snapshot captured at startup.

The closing-phrase Stop hook can make an agent rewrite its ending once per turn: it blocks the first stop when the last 500 characters of the final message dictate a reply phrase, offer a check instead of running it, or violate the 3-line closing footer consistency contract (`**Done:**`, `**Not done:**`, and `**Next:**`), and never blocks a stop that a hook already continued. Its whole pattern and footer-consistency check list is in `hooks/shared/closing-phrase/ClosingPhrase.StopHook.ps1`.

GitHub Copilot and Antigravity have no active hook registrations in the manifest: Copilot runs `managed-jobs` without automatic startup reconciliation or turn/session cleanup hooks (so sessions must explicitly stop started jobs and run `reconcile` after an interrupted session). Antigravity prefers native async `run_command` and `schedule` reactive wakeup, and when using `managed-jobs` in explicit persistent mode (`-Lifetime Persistent`) must explicitly stop started jobs and run `reconcile` after an interrupted session.

When a previously managed skill or hook is listed under `retiredSkills` or `retiredHooks` in `config/manifest.json`, `status.ps1` reports any leftover installed copy or managed registration as `Extra` drift, and `install.ps1` backs it up and removes it while preserving unrelated entries. Restart open Codex sessions after hook removal so cached definitions stop calling the removed script.

## Apply plugin changes

Claude Code loads each plugin installed under `~/.claude/skills/<name>` as `<name>@skills-dir` in new sessions; `claude plugin list` shows its state. A same-named plugin loaded through `CLAUDE_CODE_PLUGIN_DIRS` or `--plugin-dir` takes precedence, so remove that entry to load the reviewed copy. Status ignores the type declarations Claude Code generates under a plugin's `.claude-plugin/types/`.

Antigravity deploys its managed guidance and skills as a single reviewed plugin at `~/.gemini/config/plugins/agent-customizations/` (or under `ANTIGRAVITY_CONFIG_DIR` / `-AntigravityHome`), containing:

- `plugin.json` — plugin manifest metadata;
- `rules/AGENTS.md` — composed from `global/shared.md` and `global/agents/antigravity.md` (must remain at or below Antigravity's 24,000-byte per-file rule cap); and
- `skills/` — Antigravity-compatible skills with target-filtered `agents/antigravity.md` and `agents/antigravity-references/` overlays (when plugin hooks are declared in the manifest, `hooks.json` and `hooks/` are staged and swapped atomically with the rest of the bundle, falling back on Windows to non-atomic backup-by-copy and in-place mirroring—writing leaf files before `hooks.json` and `plugin.json`—when a running host locks the bundle directory against rename).

Antigravity executes plugin `hooks.json` handlers with the plugin directory as working directory (so managed hooks invoke `./hooks/...` relative paths), and installer merges preserve unrelated hook groups and handlers in `hooks.json`. New Antigravity sessions pick up the updated plugin files automatically while unrelated plugins under `~/.gemini/config/plugins/` remain untouched.

## Switch to stock Codex prompts

New installs use the selected model's built-in instructions. Personal rules come from `global/shared.md` and `global/agents/codex.md` composed into `~/.codex/AGENTS.md`.

Inspect the effective Codex home's `config.toml` for a top-level `model_instructions_file` setting. For example, from the repository root:

```powershell
. ./scripts/AgentCustomization.Common.ps1
$configPath = Join-Path (Resolve-CustomizationHome -TargetName codex) 'config.toml'
if (Test-Path -LiteralPath $configPath -PathType Leaf) {
    Select-String -LiteralPath $configPath -Pattern '^\s*model_instructions_file\s*='
}
```

If the top-level value points to the retired `model-instructions-astra.md` in that home, install the reviewed overlay first. With authority to change the local config, remove only that assignment, recheck the file, and start a fresh Codex session. Keep the model selection, unrelated settings, and other custom pointers. If only installation was authorized, report that the old prompt is still active.

The installer and status command do not manage or inspect the local pointer; a clean status alone does not establish that the switch is active. The old file can stay on disk unreferenced.

Both evaluators ignore the user's `config.toml` and use stock instructions by default. To compare a different prompt, pass `-CodexModelInstructionsFile <path>`; `-StockCodexInstructions` explicitly selects the default.

```powershell
pwsh ./scripts/evaluate-instructions.ps1 -Target codex -CodexModel gpt-6.2-sol
pwsh ./scripts/evaluate-instruction-actions.ps1 -Target codex -CodexModel gpt-6.2-astra
```

## Scope boundary

For each selected target, the manifest owns:

- the ordered sources (`global/shared.md` + `global/agents/<target>.md`) composing the target's global instruction file (or `rules/AGENTS.md` inside Antigravity's `agent-customizations` plugin);
- the compatible skills listed for that target, installing only shared skill files plus the target's own `agents/<target>.md` and `agents/<target>-references/` (excluding `tests/` and other targets' files);
- the target's plugins from `plugins/<target>/<name>`, copied into the manifest's plugin destination (plus the generated `plugin.json` for Antigravity's `agent-customizations` plugin);
- the reviewed hook scripts;
- the reviewed hook registrations in `hooks.json` for Codex and `settings.json` for Claude Code (plus `plugins/agent-customizations/hooks.json` when declared for Antigravity); and
- cleanup of any retired skills or managed hooks declared in `retiredSkills` / `retiredHooks`.

The installer preserves unrelated hook entries, Claude Code settings, and unrelated Antigravity plugins when it applies reviewed changes. Merging hook registrations preserves unrelated entries semantically but may reformat the machine-local JSON file.

The repository does not manage unrelated settings, authentication, other plugins, marketplaces, plugin caches, memories, sessions, logs, artifacts, managed-job records, or other machine-generated state. These surfaces can contain private or machine-specific material and remain outside the reviewed source boundary.
