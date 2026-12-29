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

## Maintaining the choices

The core uses a short list of unique source line prefixes. The closing
group uses the existing boundaries in the compiled instructions and the
binding in the manifest. When the source changes, review the extracted
text and run `tests/Profile.Tests.ps1 -Sandbox <scratch-directory>` to
compare against the current installation contract. The normal repository
test suite includes that comparison.
