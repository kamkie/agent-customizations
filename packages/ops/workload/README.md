# Identify the workload and artifact

Record cluster, object snapshot time, event window and collection gaps. Match
each event to its observed object UID, then collect owner references. Resolve
Pod → ReplicaSet → Deployment by cluster, namespace, name, kind and UID.
Names and labels can group unrelated objects, and a recreated owner can reuse
a name with a different UID. Group only resolved identities and record any
gaps. Check independent signals before attributing a cause to a warning.
Distinguish an empty complete query from a collection gap.

Match the runtime's actual image identity to the candidate artifact. A tag can
move. [Docker digest guidance, IMAGE-DIGEST-U1](https://docs.docker.com/reference/cli/docker/image/pull/)
describes digest pinning. For multi-platform images, distinguish the index
digest from the platform-specific image digest and use the runtime and registry
metadata to establish their relationship. A matching tag alone is inconclusive.
[Kubernetes owner references, K8S-OWNER-U1](https://github.com/kubernetes/apimachinery/blob/v0.35.0/pkg/apis/meta/v1/types.go#L291-L309)
identify an owner by name and UID. The fixture models namespaced controller chains.

Run `node --test workload/workload.test.mjs` from the package root. Its
synthetic controls cover two deployments with the same name in different
namespaces, a stale UID, missing owner, query gap and a tag-only match. A real
recovery must identify the deployed known-good digest and observe the outcome
after the rollback. Repeat the affected journey to verify recovery.
