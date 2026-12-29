# Review a proposed simplification

[Diff selection and review candidates](https://github.com/cursor/plugins/blob/b21ab167c8d6aad6e4d91bc0de429eedd49665ed/cursor-team-kit/skills/deslop/SKILL.md#L8-L16) and [the scope of edits](https://github.com/cursor/plugins/blob/b21ab167c8d6aad6e4d91bc0de429eedd49665ed/cursor-team-kit/skills/deslop/SKILL.md#L18-L22)

```json
{
  "source": "CURSOR-DESLOP",
  "revision": "b21ab167c8d6aad6e4d91bc0de429eedd49665ed",
  "checked": "2026-12-29",
  "state": "extracted",
  "refreshOn": "A change to the source workflow or a paired comparison showing lost behavior or extra review work.",
  "units": [
    {
      "id": "CURSOR-DESLOP-U1",
      "locator": "L8-L16",
      "fact": "The workflow reviews the diff against main and lists examples including comments, defensive checks and type escapes.",
      "scope": "Cursor Team Kit at the cited commit",
      "proposal": "Compare the candidate diff and adjacent code.",
      "caution": "The list identifies review candidates. It does not demonstrate improved outcomes.",
      "confidence": "high"
    },
    {
      "id": "CURSOR-DESLOP-U2",
      "locator": "L18-L22",
      "fact": "The workflow calls for unchanged behavior unless correcting a clear bug, and minimal focused edits.",
      "scope": "Cursor Team Kit at the cited commit",
      "proposal": "Compare representative behavior before and after.",
      "caution": "The source provides no measured outcome or proof of behavior preservation.",
      "confidence": "high"
    }
  ]
}
```
