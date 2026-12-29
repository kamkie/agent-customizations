# From grouped warnings to a workload

[KSTACK-EVENTS-U1](https://github.com/kubetail-org/kstack/blob/0cf308a8154d7235fde838c0e8742e0b0f6ab745/README.md#L127-L142) · [KSTACK-EVENTS-U2](https://github.com/kubetail-org/kstack/blob/0cf308a8154d7235fde838c0e8742e0b0f6ab745/README.md#L153-L162)

```json
{
  "source": "KSTACK-EVENTS",
  "revision": "0cf308a8154d7235fde838c0e8742e0b0f6ab745",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A change to the event summary, cache policy or investigation inputs.",
  "units": [
    {
      "id": "KSTACK-EVENTS-U1",
      "locator": "L127-L142",
      "fact": "The events workflow summarizes warnings by reason, object kind and namespace and can reuse cached results.",
      "scope": "The Kstack events overview",
      "proposal": "Start with the summary and retain the collection time and original event identities.",
      "caution": "Two controllers can emit the same warning in one namespace.",
      "confidence": "high"
    },
    {
      "id": "KSTACK-EVENTS-U2",
      "locator": "L153-L162",
      "fact": "The investigation collects state and events for an affected resource and its owners.",
      "scope": "The Kstack investigation overview",
      "proposal": "Check which controller owned the object during the affected interval.",
      "caution": "An owner link identifies a workload. Proving the cause takes further evidence.",
      "confidence": "high"
    }
  ]
}
```
