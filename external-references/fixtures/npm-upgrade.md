# Which npm packages and lockfile belong together?

Use two local versions of a host package and a plugin. Each plugin declares
a peer on its matching host major and invokes a function unique to that
major. Build local tarballs with `npm pack`. Reference them from the root
manifest using `file:` paths. Keep a clean copy of each input.

Use the same npm version and install options throughout. For this isolated
fixture, append `--offline --strict-peer-deps --ignore-scripts --no-fund --no-audit`
to the install and clean install commands. Keep legacy peer handling off.

| Change | Check | Evidence |
| --- | --- | --- |
| Start with both packages at 1 | Run `npm install --package-lock-only`, `npm ci`, `npm ls --all` and invoke the plugin | Save the working manifest, lock and result |
| Change only the plugin to 2 | Generate a candidate lock | Inspect the unsatisfied host range and compare the old lock |
| Move the host to 2 as well, retaining the old lock | Run `npm ci` | Check the stale entries and confirm the old lock survived |
| Regenerate the lock for the pair | Repeat the clean install, tree inspection and invocation | One compatible host should serve the plugin and its new function should execute |
| Restore the original pair and lock | Repeat from an empty install directory | The original result should return |

The strict peer option helps expose incompatible selections
([NPM-CI-U1](../digests/technologies/dependencies/npm-ci.md)).
A separate frozen replay checks that another installation can reproduce
the selected pair ([NPM-CI-U2](../digests/technologies/dependencies/npm-ci.md)).
Use the owning project's actual options and lifecycle checks for a real
upgrade. For a reported vulnerability, [trace the shipped copies](dependency-repair.md).
