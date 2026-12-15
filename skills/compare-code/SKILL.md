---
name: compare-code
description: Build a searchable, interactive HTML code diff or guided code tour between Git revisions, including focused file comparisons and repair ranges. Ordinary Git questions and independent code review use their own workflows.
---

# Compare code

For Codex, Claude Code, Copilot and Antigravity on Windows, macOS or Linux with Git and Node 20+. Read the repository's comparison and evidence conventions.

1. Resolve the intended revisions with `git rev-parse --verify "<ref>^{commit}"`. For PR scope use the merge base of the target and reviewed head as the starting commit (`git merge-base <target> <head>`). For a repair use the last reviewed SHA directly. Record the target tip separately for publication.
2. Inspect `git diff --stat <start> <head>`. Follow the behavior through the smallest useful set of files, including its tests. For example, ask the agent to “Trace one changed input from caller to result. Identify the old behavior, new branch and test that distinguishes them. Give a file and line for each stop and name what remains untested.”
3. From the project root substitute the installed skill directory, full commits, output in scratch, tour note and optional repository-relative paths. Omit the paths to show the whole range.

   ```sh
   node "<skill>/scripts/compare.mjs" "<start>" "<head>" "<report.html>" "<tour note>" "<path>" "<another path>"
   ```

4. Open the self-contained report, filter files, switch between split and unified views and spot-check a hunk against Git. Describe coverage, including binary or metadata-only changes. Split large ranges by behavior. Return the local report or use `publish-pr-evidence` for PR delivery with the tour, scope and key line references as the Markdown fallback.
