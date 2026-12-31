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

### Migration baseline

The [migration test](../tests/installation-migration.mjs) exercises the installed
files as a consumer. It specifies the expected catalog, instruction paths and
hook identities independently of the manifest. This catches a lost mapping even
when the installer and status command agree. For a deliberate change to that
surface, compare the affected target with its prior selection and update the
expectation in the same change.

The initial reference is commit `bb88040`. The table records the SHA-256 of
each compiled instruction file at that revision. Each run prints the current
hashes and compares the bytes with the shared source followed by the matching
overlay, so later wording edits can be reviewed without changing the historical
baseline. The status column counts managed entries reported by
`status.ps1` at that revision. The Claude plugin is separate from the skill count.

| Target | Status | Skills | Hook registrations | Initial instruction SHA-256 |
| --- | ---: | ---: | ---: | --- |
| Codex | 90 | 25 | 5 | `824f1598bd39f5439b51f3a1c43dfd1c94f18c70e627afe8a3a0a74520dfb916` |
| Claude Code | 77 | 22 | 6 | `857c96c89e857eac1785db969929cf7f2bff856e65532d13441eeb9999629cec` |
| Copilot | 68 | 22 | 0 | `4ea9530ce626c97aa6d8ab707e7f3d9dd6265903209aabfa7d94ae7f4ef292e5` |
| Antigravity | 69 | 22 | 0 | `b3b185abb7e32675391207178076ca14726b3f0f8e1540133486195ab0a5ca2e` |

The test starts with empty homes, checks reviewer helper discovery and sends a
synthetic payload to each installed launch guard. It then simulates older files,
checks upgrade backups and unrelated siblings, repeats an unchanged install,
restores the original bytes and upgrades again. A script shared by two events
or installed with a skill has one original copy per backup. These checks cover
the current installation layout. Live client discovery, hook trust and model
behavior need separate evidence.

#### Future fixture for a clean team checkout

The current installer selects the personal configuration even for empty
homes. When a team selection exists, repeat this separate case.

| Input or action | Expected observation |
| --- | --- |
| Start with empty client homes and a checkout containing a project test command and a local helper | The checkout supplies both paths even when another checkout has a helper with the same name |
| Ask for a small fix and its verification from that checkout | The client uses its test command and the team reporting format. Personal closing hooks and publication identity stay absent |
| Update the checkout, rerun the task and return to the previous revision | Each run resolves the helper at that revision. The personal installation retains its original files and registrations |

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
