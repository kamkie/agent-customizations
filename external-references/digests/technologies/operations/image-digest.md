# IMAGE-DIGEST

[IMAGE-DIGEST-U1](https://docs.docker.com/reference/cli/docker/image/pull/#pull-an-image-by-digest-immutable-identifier)

```json
{
  "source": "IMAGE-DIGEST",
  "revision": "CLI documentation 2026-12-29",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A change to the registry, runtime identity field or image platform.",
  "units": [
    {
      "id": "IMAGE-DIGEST-U1",
      "locator": "pull-an-image-by-digest-immutable-identifier",
      "fact": "An image can be pulled by content digest to select a specific version even if a tag moves.",
      "scope": "Docker CLI documentation 2026-12-29",
      "proposal": "Resolve the candidate digest and match it to the workload observation in the same registry and platform.",
      "caution": "A static pin can miss later fixes. Platform-specific manifests and multi-platform indexes can have different digests.",
      "confidence": "high"
    }
  ]
}
```
