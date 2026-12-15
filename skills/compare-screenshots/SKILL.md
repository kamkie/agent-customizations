---
name: compare-screenshots
description: Capture matching UI states across two builds or use existing PNG pairs to make an interactive before-and-after screenshot slider and side-by-side visual comparison. Single captures, image generation and full UX audits are separate tasks.
---

# Compare screenshots

For Codex, Claude Code, Copilot and Antigravity on Windows, macOS or Linux with Node 20+. Use the project's browser and fixture conventions.

1. Identify the before and after revisions, route, task and changed state. Reuse verified captures or exercise both builds with the same browser, data, theme, viewport, scale and scroll position. Wait for fonts, images and the expected state. Use shareable test data. Save matching viewport PNGs in scratch. For repeatable capture with Playwright see [paired capture](references/capture.md).
2. Adapt [GitHub's visual diff recipe](https://github.com/github/pr-artifacts-getting-started) with this prompt:

   > Replay the same task on both builds at desktop and mobile widths. Show the most consequential state at each width. Label the changed control, explain its impact, and include the steps, browser checks and relevant source files. Flag any capture differences that could explain the result.

3. Run once per matching pair. Substitute the installed skill directory, input PNGs, output in scratch, revision labels and observed result.

   ```sh
   node "<skill>/scripts/compare.mjs" "<before.png>" "<after.png>" "<report.html>" "<base label>" "<head label>" "<state, steps and observation>"
   ```

4. Open the self-contained HTML. Check both endpoints of the slider and both paired layouts. Side by side works well for portraits. Stacked gives each wide screenshot a full row with its revision label. Verify the labels against the original images. Report observed changes separately from functional checks and list unexercised states. Return the report locally or use `publish-pr-evidence` for PR delivery with the steps, viewport, observations and gaps in Markdown for fallback.
