# Technology evidence for dependency changes

Use this workflow for a dependency report or a coordinated upgrade in a
Gradle/Spring or npm/Yarn/React project.

1. [Discover the project](discovery.md) and reproduce the affected behavior.
2. [Choose and test a change](remediation.md) against the working baseline.
3. [Record the evidence](evidence.md) for the source, artifact and each required
   environment. Use the owning project's delivery and release process.

## Copy the workflow

Take the files listed by `workflow.json`, the manifest itself and the
repository's root `LICENSE` from the same commit. Put the license beside the
manifest. Record the source repository and full commit ID beside the copy
or in the receiving commit message. After copying, run the examples in the
destination. A later update can compare that recorded revision with the
proposed one and keep local edits visible.

## Run the examples

Run from this package directory with Node 20 or later. These tests read
synthetic observations and exercise the evidence decisions offline.

```sh
node --test examples/jvm-gradle-spring/proof.test.mjs examples/typescript-react-node/proof.test.mjs
```

- [Java, Gradle and Spring](examples/jvm-gradle-spring/README.md) includes an
  offline Gradle and Java launcher replay with locally installed tools.
- [TypeScript, React, npm and Yarn](examples/typescript-react-node/README.md)
  includes an offline npm replay for bundled copies and peer upgrades.

Use the synthetic examples to choose a project check. A named report needs
fresh evidence from the owning checkout, built artifact and release process.
