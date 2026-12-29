# Give a project a portable engineering guide

A maintainer can export selected workflows from committed source revisions.
The result is a directory of readable guides, runnable examples and a license.
Someone working on the project uses the project's own instructions, review
and delivery process. A clone or pull supplies the selection.

## Choose a destination

Use Node.js 20 or later and Git for the export. Run these commands in the
tooling checkout. Set the source checkout and revision to the version that
contains the selected `packages/<id>/workflow.json`. Both can be local.
The destination is a new directory under an existing parent.

```powershell
$source = git rev-parse --show-toplevel
$revision = git -C $source rev-parse HEAD
node scripts/engineering-home.mjs export --repo $source --rev $revision --out ../engineering-home --home
```

The default is the small `sdlc` package. When available in the chosen source
revision, select `sdlc-full`, `technologies` or `ops` with `--package <id>`.
A raw export selects one package. This example creates a home with all four.

```powershell
node scripts/engineering-home.mjs export --repo $source --rev $revision --out ../workflow-options --home --package sdlc --package sdlc-full --package technologies --package ops
```

For a package from a different stacked revision, append its exact full commit
object ID to its selection, for example `--package sdlc-full@<full-commit-id>`.
Unpinned selections use `--rev`. The first selection is the starting guide.
The home README links the other entries. Each package has its own directory
and receipt with its exact commit. The exporter checks every package at
its selected revision before writing the home. A missing or invalid package
leaves the destination untouched.

For several selections, the command prints a `packages` array with the ID,
revision, directory and file count of each package. The count includes the
receipt. A single selection prints its revision, directory and count directly.

Open the new home and name the project you want to work in. The starter home
contains a README and local agent entry points. Add aliases for the projects
you use often. Two homes can point to different projects in parallel.

An exported home that includes the PostgreSQL rehearsal also contains
`.gitattributes`. Commit that file with the home. It keeps
`ops/migration/restore.sh` in LF when Git converts other text files to
CRLF on Windows. The container reads the script directly. A normalized
fingerprint alone cannot confirm that the shell can run it.

For a raw selection or an earlier home that gains the rehearsal during an
update, keep the line ending with the receiving project's Git settings.
For example, add `tools/ops/migration/restore.sh text eol=lf` to the root
`.gitattributes` for a selection under `tools/ops`. Check the working
copy with `git ls-files --eol -- tools/ops/migration/restore.sh` in a
fresh clone. Expect `w/lf`.

For an existing repository, export the selection directly and link its entry
from that project's own documentation. For example, with a sibling checkout
named `catalog` and an existing `tools` directory, use the following command.

```powershell
node scripts/engineering-home.mjs export --repo $source --rev $revision --out ../catalog/tools/sdlc
```

Inspect the selected files. Run `node --test` inside the exported `sdlc`
directory. The example suite should run offline in a fresh checkout with
Node and loopback HTTP available. Commit the directory and project binding
together. A client handover can include the same files in a client-owned
repository. Leave project access, tooling and delivery decisions with its owner.

## Compare and refresh

A colleague can change a guide in an ordinary project review. The maintainer
can inspect differences from the last import, preview a new revision and
apply it on a consumer branch. Set `$next` to the chosen revision present
in the source checkout. Commit any local edits to the selected paths
separately so reverting the import keeps them. Both preview and update
report pending changes there. Other files stay outside the update.

```powershell
$selection = '../catalog/tools/sdlc'
$next = git -C $source rev-parse HEAD
node scripts/engineering-home.mjs status --from $selection --repo $source
node scripts/engineering-home.mjs update --from $selection --repo $source --rev $next --preview
node scripts/engineering-home.mjs update --from $selection --repo $source --rev $next
git -C ../catalog diff
git -C ../catalog status --short
```

The updater compares the previous source, the local selection and the new
source. It keeps local edits when upstream is unchanged and merges independent
changes to a file. An overlap, including an addition or deletion competing
with a local edit, stops before the patch is applied. The message names the
affected path. The previous working copy remains available to everyone else.

For example, if both owners changed the title in `README.md`, compare the
old, local and incoming wording. Commit the agreed wording on the consumer
branch. Add `--resolved README.md` to both update commands above for that
revision. Repeat the flag for each resolved path. The updater keeps the
committed local version of each named file, applies other changes and
advances the receipt. The next update compares against the new base.
Use a distinct intermediate name across imports for a capitalization-only
rename on case-insensitive filesystems.

Check the examples and the project's own tests in the proposed update.
Review additions and removals together with the metadata, then commit them
as one import. Git records who changed the selection. Revert that import
to restore the previous files and revision. Repeat the checks after the revert.
The template files outside the selected package directories belong to the
consumer after export. Point status and update at one package directory
at a time. Updating or reverting one leaves its siblings intact.

## What travels

- The exporter reads the entry, support files and each example's guide and
  test from the Git tree. Unlisted files, the author's instructions, hooks
  and skill catalog stay outside the selection.
- `UPSTREAM.json` records the source tree path, commit, runtime and SHA-256
  fingerprints for the selected text and license. Fingerprints normalize
  CRLF to LF for Windows checkouts. Local changes stay visible on the next
  update. The original source commit is the merge base.
- `status --from <selection>` works offline and compares files with the
  receipt. Adding `--repo` also compares that receipt with the committed
  source. Retain the old source revision for maintenance. A disconnected
  client can use the selection, edit it and revert its own commits with
  the client repository alone.

## Package contract

Each supported package lives at `packages/<id>/` in the committed source and
has a `workflow.json` with schema `1`, a matching `id`, an `entry`, a
`requires` array and an `examples` object mapping names to `{guide, test}`.
The entry, required files and example files are unique portable relative paths
using `/` separators. They must be regular UTF-8 files in the selected commit.
The exporter includes those files, the manifest and the repository license.
