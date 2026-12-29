# Which warnings belong together?

Two Pods named `catalog` can exist at different times in one namespace.
A shared warning reason is a useful starting point for investigation
([KSTACK-EVENTS-U1](../digests/technologies/operations/kstack.md)).
It does not establish that the Pods or their controllers are the same.

1. Record the cluster, namespace, object snapshot time, event window and
   any unavailable pages or sources. A cached reply covers the interval
   observed by its collector.
2. For each event use `regarding.uid` to look up the object from that
   observation ([K8S-EVENT-U2](../digests/technologies/operations/event.md)).
   Keep an unmatched occurrence visible even when its name matches a current
   object.
3. Follow the controlling owner for the Pod and ReplicaSet in this example.
   Match the referenced UID, name and kind within that cluster and namespace
   ([K8S-OWNER-U1](../digests/technologies/operations/owner-reference.md)).
   Compare the resulting Deployment identities and check the affected
   revisions separately ([KSTACK-EVENTS-U2](../digests/technologies/operations/kstack.md)).
4. Remove one owner from the sample. That chain becomes unresolved. Try an
   empty list, then a collection gap. Distinguish an observed interval with
   no matching events from an interval the collector could not see.
   Retention and event delivery limit both conclusions
   ([K8S-EVENT-U1](../digests/technologies/operations/event.md)).

Run the [synthetic exercise](workload-events.test.mjs) locally with
`node --test external-references/fixtures/workload-events.test.mjs`.
It uses built-in modules and fixed examples. In a real investigation, report
the grouped observations, outstanding gaps and next independent check, such
as comparing readiness and user-visible failures across two revisions.
Several warnings on one workload still leave the cause open.
