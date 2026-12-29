# Following namespaced controller identity

[K8S-OWNER-U1](https://github.com/kubernetes/apimachinery/blob/v0.35.0/pkg/apis/meta/v1/types.go#L291-L309)

```json
{
  "source": "K8S-OWNER",
  "revision": "v0.35.0",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A change to the API version, ownership model or collector fields.",
  "units": [
    {
      "id": "K8S-OWNER-U1",
      "locator": "L291-L309",
      "fact": "An owner reference includes kind, name and UID. The controller flag identifies the managing owner. A namespaced owner shares the dependent’s namespace.",
      "scope": "Kubernetes apimachinery v0.35.0 OwnerReference",
      "proposal": "Resolve the controlling UID in the recorded cluster and namespace for each Pod and ReplicaSet.",
      "caution": "An owner may be cluster scoped. An absent parent in a partial snapshot leaves a gap.",
      "confidence": "high"
    }
  ]
}
```
