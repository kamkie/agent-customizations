# Rollout and learning

## Before release

> **Owner and target** […] · Known-good artifact and data state […] ·
> Candidate revision and artifact […] · Sequence and automatic effects […] ·
> Signal, baseline, threshold and observation window […] · Rollback trigger,
> action and verification […] · Remaining uncertainty […]

List provider and consumer order, configuration, migrations and jobs. Rehearse
recovery using the [version cases](delivery.md). If an older binary cannot
read new data, plan a compatible transition or forward repair. Identify who
can restore data and how to reconcile writes during recovery.

## At the requested release

Match the running artifact and environment to the reviewed candidate.
Compare a user journey and its telemetry with the baseline. Check the sample
size, missing events, delay and affected cohorts. If a trigger fires, follow
the recovery plan and verify the restored version, data and user behavior.
Keep the failed result and link the recovery observation.

> **Outcome** · Target, revision and artifact […] · Window and source […] ·
> Expected and actual […] · Signal quality […] · Impact and recovery […] ·
> Remaining check, owner and date […]

A missing signal leaves the outcome open. Record a follow-up when the
measurement window extends beyond the handoff. The local checker compares
text exactly. For a range, retain raw measurements in the observation and
use a shared classification such as “within budget” for expected and actual.

## After observation

Compare the result with the original goal and each deviation. Keep useful
fixtures, update the owning contract and link the decision that changed.
Assign a retirement condition for each flag, temporary dashboard, compatibility
path or coordination record. Check usage and remaining dependents at that
point. Verify the supported path after removal and close the tracking item
with the evidence.

> **Learning and retirement** · What changed our understanding […] · Durable
> update and owner […] · Temporary item […] · Removal condition and date […]
> · Verification and recovery […]
