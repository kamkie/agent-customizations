# How far an event observation reaches

[K8S-EVENT-U1](https://github.com/kubernetes/api/blob/v0.35.0/events/v1/types.go#L28-L33) · [K8S-EVENT-U2](https://github.com/kubernetes/api/blob/v0.35.0/events/v1/types.go#L65-L69)

```json
{
  "source": "K8S-EVENT",
  "revision": "v0.35.0",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A change to event retention, collection scope or the API version.",
  "units": [
    {
      "id": "K8S-EVENT-U1",
      "locator": "L28-L33",
      "fact": "Event retention is limited and the API describes the information as best effort.",
      "scope": "Kubernetes events.k8s.io/v1 at v0.35.0",
      "proposal": "Carry the query window and visible scope into the result. Check workload state separately.",
      "caution": "An empty event list cannot establish that the workload was healthy.",
      "confidence": "high"
    },
    {
      "id": "K8S-EVENT-U2",
      "locator": "L65-L69",
      "fact": "The regarding field refers to the object the event describes.",
      "scope": "Kubernetes events.k8s.io/v1 at v0.35.0",
      "proposal": "Use the object UID when present and compare it with the collected object snapshot.",
      "caution": "The event UID and the affected object UID identify different things.",
      "confidence": "high"
    }
  ]
}
```
