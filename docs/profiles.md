# Isolated instruction profiles

Use PowerShell 7.2 or newer to export a new directory beside other
experiments. Choose a directory whose parent exists. The command prints
the location of its `profile.json` receipt.

```powershell
$null = [IO.Directory]::CreateDirectory((Join-Path $PWD '.tmp'))
pwsh ./scripts/export-profile.ps1 -Profile Compatibility -OutputDirectory ./.tmp/baseline
pwsh ./scripts/export-profile.ps1 -Profile WithoutClosing -OutputDirectory ./.tmp/alternate
pwsh ./scripts/export-profile.ps1 -Profile Team -Target Codex -OutputDirectory ./.tmp/core
pwsh ./scripts/export-profile.ps1 -Profile ProjectOnly -OutputDirectory ./.tmp/empty
```

| Selection | What the client receives |
| --- | --- |
| Compatibility | The current compiled instructions, target skills, plugins and active hooks |
| WithoutClosing | The same personal setup with the final-answer footer, its cross-references, the Claude correction and the two closing Stop bindings and scripts omitted |
| Team | Selected shared lines on continuity, verification, recovery and preserving work. Antigravity also receives its bundle marker |
| ProjectOnly | Empty client directories. The project or exported engineering home supplies its own guidance |
| Contextual | Personal instructions and hooks with the chosen task's skills and executable adapters |

Inside each export, `codex`, `claude`, `copilot` and `antigravity` are
separate client homes. The receipt inventories selected skills, plugins,
hook IDs and the SHA-256 of every generated file. One settings file can
hold several registrations. This explains why the file total and the
installer's count of managed entries differ.

## Compare two generations

Run the standard status check on the compatible selection. Add the other
explicit home parameters for a multi-client check.

```powershell
pwsh ./scripts/status.ps1 -Target Codex -CodexHome ./.tmp/baseline/codex
git diff --no-index -- ./.tmp/baseline/codex/AGENTS.md ./.tmp/alternate/codex/AGENTS.md
```

The second command returns 1 for a difference. The standard status command
compares against the live manifest, so omissions in the other selections
appear as differences. The export tests check the expected differences for
every target, including whether the closing commands are still registered.
The reduced closeout workflow reports unfinished cleanup without referring
to a personal footer field. The compatibility copy stays unchanged.

The exporter draws from the same reviewed files and composition helpers as
the installer. It stages the result beside the destination and publishes
the directory in one move. An existing destination stays intact. A failed
build identifies its staging directory for inspection. Hook commands point
at the final absolute location. Rebuild at a new path when moving the files.

Each directory represents a fresh setup. Selecting a different directory
leaves the previous one available, including any local changes. Existing
client settings and credentials remain in their original homes. The
exporter makes no client selection and leaves the [deployment
procedure](deployment.md) unchanged. A real switch also depends on the
client's discovery, session and hook trust behavior.

## Check and use a selection

The optional Node.js 20+ command compares an export with its own receipt.
Pass the previous receipt to see the file selection change. It reports both
the managed file differences on disk and the change between the two receipts.
Use the ignored directories created above.

```powershell
$tool = './scripts/profile-state.mjs'
$base = './.tmp/baseline/profile.json'
$next = './.tmp/alternate/profile.json'
node $tool inspect --receipt $next --target codex --previous $base
node $tool inspect --receipt $next --target codex --legacy-home ./.tmp/baseline/codex
```

In the first result, `delta.omitted` includes the closing script. In the
second, the baseline still contains the script and its active registration.
The comparison reports that difference and returns 1. `--legacy-home`
examines known paths at an explicit location with unknown ownership. It
preserves the original files. The inspector reports missing and modified
files, deselected entries, retired paths and mismatched hook commands.
Unrelated files stay outside this inventory. A settings edit outside the
generated hooks appears under `localSettings`. A malformed input or a
failed precondition returns 2.

The receipt records the target mapping, manifest fingerprint, generated
bindings, relative directory and, for an unmodified source checkout, its
Git commit. An archive, edited checkout or ignored input in an exported
source tree results in file hashes and a null source commit. A linked parent
appears as blocked when its contents cannot be inspected.
The printed receipt hash lets you compare with a value recorded when you
reviewed the selection. It identifies bytes and carries no publisher identity.

### Start a process in a separate home

```powershell
$pin = (Get-FileHash -LiteralPath $next).Hash.ToLowerInvariant()
node $tool run --receipt $next --target codex --expect $pin -- node -p process.env.CODEX_HOME
node $tool run --receipt $base --target codex -- node -p process.env.CODEX_HOME
```

Replace the command after `--` with the desired client executable and
arguments. On Windows a PowerShell command shim can run through
`pwsh -NoProfile -Command 'codex --version'`. The launcher checks the
receipt and managed files, sets the selected client's environment for
that child and returns its exit code. The second example selects the old
directory again. The receipt's original mapping supports rollback across
catalog changes. `catalogMatches` reports whether the current manifest
matches that build. No shared pointer changes. A local modification stays in
its directory for inspection and reconciliation. Export a clean sibling
to try the source again. If a build stops during staging, its temporary
directory stays separate from the published selections.

| Target | Child process settings |
| --- | --- |
| Codex | `CODEX_HOME` |
| Claude Code | `CLAUDE_CONFIG_DIR` |
| Copilot CLI | `COPILOT_HOME` and a separate `COPILOT_CACHE_HOME` |
| Antigravity | With `-NativeLayout`, the exported plugin sits under `antigravity/.gemini/config`. The process gets the corresponding `ANTIGRAVITY_CONFIG_DIR`, `USERPROFILE`, `HOME` and `XDG_CONFIG_HOME` |

For Antigravity, try discovery in a new selection.

```powershell
pwsh ./scripts/export-profile.ps1 -Profile Team -NativeLayout -Target Antigravity -OutputDirectory ./.tmp/native
node $tool run --receipt ./.tmp/native/profile.json --target antigravity -- agy plugin list --json
```

Use the reported plugin path to confirm which home was read. A new process
inherits its working directory and other environment variables. Project
instructions, client login, hook trust, server reuse and external plugin
directories can still affect behavior. Check those separately when comparing
real clients. An export provides the selected files only.

## Reduce the visible catalog for personal work

Select by the work you expect to do. Keep the target repository and tracker
owner in the task. A single investigation can reach several checkouts and
the contributor's fork can differ from the actual PR base.

```powershell
& ./scripts/export-profile.ps1 -Profile Contextual -Context source -NativeLayout -OutputDirectory ./.tmp/source
& ./scripts/export-profile.ps1 -Profile Contextual -Context review -IncludeSkill @('explain-test','shared-term') -OutputDirectory ./.tmp/review
node ./scripts/profile-state.mjs inspect --receipt ./.tmp/source/profile.json --target codex
```

| Context | Visible procedures |
| --- | --- |
| `source` | Managed jobs, cross-engine review, publication evidence, Git handoff, refresh and closeout, and standalone Jira closeout |
| `planning` | Source plus discovery, research, panel and triage tools available on the client |
| `campaign` | Source plus campaign coordination, worker entry and the matching campaign instruction |
| `review` | Source plus code comparisons and change-by-change review |
| `interface` | Review plus the available UI and acceptance tools |
| `all` | Every mapped skill for that client |

Use `-IncludeSkill` for extras. The exporter follows the dependencies in
`scripts/profile-catalog.json`. The receipt names visible skills, extras,
unavailable client mappings and any executable-only adapters. An older
selection uses its own recorded bindings. `context.catalogMatches` tells
you if the current choice catalog matches that generation and returns
`null` when the catalog is absent. A missing selected script still counts
as drift. A reporting
estimate counts UTF-8 bytes for each name, a colon and space, the description
and a line feed. Client formatting, other plugins and the project can add
more context. Compare actual discovery before drawing conclusions about cost.

The runner and app review adapters keep their normal script paths when their
skill entries are hidden. Copilot also names the runner in its own instructions,
so its entry stays visible. Adding a campaign worker brings its coordinator
and restores the campaign instructions. These selections leave the shared
host routing and primary tracker scope intact. The smaller personal export
still includes personal behavior. Use Team or ProjectOnly for a handover.

### Change repositories and resume

On each handoff, record the goal, source revision, logical home, actual base
repository and branch, work item owner, proof and next check in the task.
Compare them with the current checkout and host record when resuming.
For example, the `base.repo.full_name` field of a GitHub pull request
identifies where the publication policy applies. A checkout's `origin` can
name the fork instead. Project instructions own checks and release effects.

For two independent tasks, launch each process against its own export.
If the next stage needs a different skill set, keep the old directory and
handoff available. A client can keep sessions in its configuration home.
Moving the conversation to another home may require a fresh session.

## Maintaining the choices

The core uses a short list of unique source line prefixes. The closing
group uses the existing boundaries in the compiled instructions and the
binding in the manifest. When the source changes, review the extracted
text and run `tests/Profile.Tests.ps1 -Sandbox <scratch-directory>` to
compare against the current installation contract. The normal repository
test suite includes that comparison.
