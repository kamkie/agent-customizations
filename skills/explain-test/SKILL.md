---
name: explain-test
description: Turn automated test evidence into a captioned demo video, replay the first failure with expected and actual values, or explain a diagnosis with trace, log and code evidence. Use for Playwright traces, Cypress captures, Jest results and other runner artifacts. Routine test execution, fixing a test, screenshot comparisons and publishing existing evidence have separate workflows.
---

# Explain a test

Codex, Claude Code, Copilot and Antigravity share one local CLI. Resolve
`tool` to [scripts/explain.py](scripts/explain.py) beside this skill. Use
Python 3.10+ on Windows, Linux or macOS with a TrueType font. For rendering
use Pillow 10+ and FFmpeg with libx264. In a scratch virtual environment
`python -m pip install "Pillow>=10" imageio-ffmpeg` supplies both. The
script also finds a system ffmpeg on PATH. Indexing uses Python alone.
For other writing systems set `EXPLAIN_TEST_FONT` to a local font file
covering the captions and check the rendered glyphs and reading order.

## Collect → narrate → render → verify

1. Read the active project's instructions, test command, fixtures and artifact
   conventions. Match revision, test name, retry and environment. Reuse an
   existing run or run the focused scenario within scope. Work in a fresh
   private, ignored directory. Record any mocks or replayed conditions.
2. For Playwright, from that directory run
   `python "$tool" inspect trace.zip` with the run's archive named
   `trace.zip`. Match numbered frames to actions by page and time. Inspect
   selected images in the trace viewer or render a first cut. For other
   runners use their assertions and screenshots directly. With only logs,
   use text evidence cards. For recordings, multiple contexts or diagnosis
   see [evidence recipes](references/evidence.md).
3. Write `story.json` in that directory. Select the requested mode or infer
   it from the goal. Distill the runner output into short captions in the
   audience's language. Cite a concrete source for each scene. Review images,
   text and source labels for private data and use sanitized copies as needed.
   This complete example illustrates the format. Replace the sample facts
   with the selected run's evidence.

```json
{
  "title": "Keep a saved draft",
  "run": "Editor test / build 42 / attempt 1",
  "mode": "failure",
  "steps": [
    {"caption": "Save a draft and reopen the editor.", "source": "editor.test:12", "detail": "Save returned 200"},
    {"caption": "The saved title disappeared.", "source": "editor.test:16", "expected": "Title is Hello", "actual": "Title is empty"}
  ]
}
```

- **demo** follows a passing path through its verified result. Use
  `detail` for the outcome.
- **failure** ends at the first demonstrated divergence. Put `expected`
  and `actual` on the final step.
- **diagnosis** uses the same mismatch followed by a step with
  `confidence` set to `confirmed`, `hypothesis` or `unknown`. Put
  supporting evidence or the missing observation in `detail`.
- Each step has `caption` and `source`. Add `"image": "save.png"`
  relative to the story, or `"trace": "trace.zip", "frame": 3` using
  the index. Optional `focus` is [left, top, width, height] in original
  pixels. Give images, comparisons and detail cards separate steps.
  Set `seconds` per scene in positive whole seconds (default 5).

4. Run `python "$tool" render story.json output` with a fresh output name.
   Open `output/test.mp4`, check the key moments against the assertion and
   verify caption timing and legibility. Hand back the video, `timeline.md`
   and `captions.srt` with the result, run identity and evidence gaps.
   Retain the story with local inputs for edits by another agent. Follow
   the target's evidence workflow for requested publication.
