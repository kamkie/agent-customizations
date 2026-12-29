# Proving a feature through its real entry point

[PSTACK-VERIFY-U1](https://github.com/cursor/plugins/blob/21a2ea88a5d73022a8f8079f6a710399e343113b/pstack/skills/create-verification-skill/SKILL.md#L26-L40)

```json
{
  "source": "PSTACK-VERIFY",
  "revision": "21a2ea88a5d73022a8f8079f6a710399e343113b",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A change to the proof steps or the way the application starts.",
  "units": [
    {
      "id": "PSTACK-VERIFY-U1",
      "locator": "L26-L40",
      "fact": "The author recommends driving the application and replaying one mapped feature before handing off the verification procedure.",
      "scope": "The pstack project verification workflow",
      "proposal": "Start with one user action and one result that distinguishes success from failure.",
      "caution": "This is a practice described by its author. Local results measure whether it works here.",
      "confidence": "high"
    }
  ]
}
```
