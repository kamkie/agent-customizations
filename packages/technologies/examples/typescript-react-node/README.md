# TypeScript, React, npm and Yarn

**Question.** Which part of the installed tree changes, and can the
application consume the selected versions?

## Project example

For a React workspace moving a coupled host and plugin, locate the
owning manifest and frozen install command. Explain the host and plugin
paths in the owning workspace before and after the change. Run the
project's TypeScript checks, build and a representative rendering or
interaction through the affected pipeline. Include an error/empty state
or adjacent consumer where it would distinguish the change. Exercise the
production bundle and server runtime separately if the framework ships
both. A lockfile-only change and a green type check leave actual rendering
unverified.

For a reported nested copy, compare the direct import with a call through
the parent. In a Yarn 4 project start with `yarn why <package> --recursive`
and check the relevant workspace and linker. With Plug'n'Play, run a small
consumer through `yarn node` from that workspace to exercise its resolution.
For npm, compare
`npm ls <package> --all` and `npm explain <package>` with the release artifact
inventory. See [project discovery](../../discovery.md).

## Offline evidence tests

From this example directory run `node --test proof.test.mjs` with Node
20+. Recorded inputs exercise a duplicate that survives a direct bump and
a compatible parent change whose runtime behavior still needs proof.

## Run the native npm experiment

Use Node compatible with npm CLI 11 and an npm CLI entry point
(`npm-cli.js` in that installation). Supply its path and an existing
private scratch directory. The script creates a fresh project tree,
tarballs and npm cache beneath the supplied directory.

```sh
node npm-lab.mjs /path/to/npm-cli.js /path/to/scratch
```

| Change | Expected observation |
| --- | --- |
| Direct leaf 2 and parent 1 | npm explains two copies. Direct invocation returns v2 and the bundled invocation returns v1. |
| Direct leaf 2 and parent 2 | Both paths remain visible and both invocations return v2. |
| Plugin 2 with host 1 | Strict peer lock generation fails with ERESOLVE and preserves the old lock. |
| Host and plugin 2 with the old lock | Frozen install fails with EUSAGE and preserves the old lock. |
| Regenerate the lock for host and plugin 2 | Frozen replay selects the compatible pair and the plugin returns v2. |
| Restore the original host, plugin and lock in a fresh directory | Frozen replay passes and the plugin returns v1. |

Observed with Node 26.15.1 and npm 11.21.3. The offline fixture packs
invented local packages and disables install scripts. It tests npm's
selected packages and their invocation. The fixture has no React build,
registry metadata, Yarn replay or real advisory. Use the actual project
installation and scripts for the change. Refresh the lock and peer rules
when the project's manager changes
([NPM-CI-U1 and NPM-CI-U2](https://docs.npmjs.com/cli/v11/commands/npm-ci/)).
