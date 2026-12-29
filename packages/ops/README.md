# Operational evidence and recovery

Use this package to investigate an incident or verify a release in the owning
project's environment. Start with the affected user's observable result and the
known-good revision. Identify the target, deployed artifact and observation
window, then compare equivalent observations before and after the change.
Record a recovery control and uncertainty in the existing incident or release
record. [Evidence and handoff](evidence.md) gives the minimal record.

- [Compare failure rates and investigate missing telemetry](outcome/README.md).
- [Resolve workload owners and identify the running image](workload/README.md).
- [Rehearse a transaction rollback and a restore after commit](migration/README.md).
- [Test for shared fixture state](fixtures/README.md).

To copy this package, take the manifest, its declared files and the repository
root `LICENSE` from the same commit. Record the repository and full commit ID
with the import. Re-run the examples after copying or restoring a revision.

Run `node --test` from this directory with Node.js 20 or later.
The tests use synthetic local observations. For a second check, try the
optional examples with promtool, PostgreSQL and pytest in the linked guides.
Each guide states what remains to check in a real environment. Use the
project's own tooling and delivery rules.
