---
name: review-by-change
description: Build an interactive HTML review organized by logical behavior changes across a PR, MR or Git range. Automatically group related fragments and pair before/after excerpts across moved code, Markdown rules and tests, with review progress. Use compare-code for a conventional file diff or focused code tour and cross-agent-review for independent findings.
---

# Review by change

For Codex, Claude Code, GitHub Copilot and Antigravity on Windows, macOS or Linux with Git and Python 3.10+ (standard library). The agent running the skill does the semantic grouping. The script extracts the evidence, checks ownership and renders the report.

## Collect the range

Resolve the Python 3.10+ interpreter once. Substitute `python3` or `py -3` for `python` throughout when appropriate.

Read the project's review conventions. Resolve the requested base and head to full commit IDs. For a PR or MR use its diff base or `git merge-base <target> <head>`. Run from the repository root. Replace `<skill>` with this directory, `<work>` with a fresh private scratch directory, and `<base>` and `<head>` with those IDs.

```sh
python "<skill>/scripts/review.py" scan <base> <head> "<work>"
```

Read `index.txt` and work through all of `patch.txt` in batches. The index lists numbered files and Git hunks. For large ranges, use `ranges.txt` to locate hunks by file and inclusive line spans. The patch labels each changed line by file number, side (`a` old or `b` new) and line number. Check nearby definitions and unchanged consumers with `git show <commit>:<path>`. Account for binary and mode changes in the separate inventory.

## Build the review yourself

Write `<work>/plan.json` in the reviewer's language. Start from the input, rule or user-visible outcome that changed. Trace it through related documentation, field definitions, callers, implementation and distinguishing tests. Name each decision, describe the previous and current behavior and pose a concrete review question. Use separate decisions when two changes in one file can fail independently. Track deletions, narrower conditions, missing successors and untested cases explicitly.

For each decision choose the most informative before/after comparisons yourself. Follow moves between files by checking distinctive symbols, values and behavior. Include the complete rule or logical block with enough context to interpret it. Pair both old sources with a shared successor for a merge, or reuse the original against each destination for a split. Use null for a genuinely absent side. Distinguish tests present in the patch from results of running them.

```json
{
  "base": "<base>",
  "head": "<head>",
  "title": "Review of the selected range",
  "changes": [
    {
      "title": "Share the delivery window across regions",
      "before": "Each region chose its own cutoff.",
      "after": "The scheduler reads one common cutoff.",
      "question": "Does a request exactly at the cutoff still ship today?",
      "scope": "f1 h4-7 3b18-25",
      "diffs": [
        ["Cutoff moves to the scheduler", "1a9-17", "2b34-46"],
        ["Boundary case", null, "3b18-25"]
      ]
    }
  ]
}
```

Scope tokens are space-separated. `f1` assigns changed lines of file 1, `h4-7` assigns hunks 4 through 7 globally, `3b18-25` assigns only changed lines among 18–25 on file 3's new side. All numbers start at 1. More specific tokens override broader ones. Use file defaults for cohesive files, then split mixed hunks by side and line where appropriate. Comparisons can share lines across decisions. Each comparison references at least one changed line owned by that decision. Each side uses one inclusive range such as `2a30-35` or a single line such as `2a30`.

## Check the reasoning

Make a second pass starting at the changed rules and tests. For each changed field, flag or condition, follow it from the defining Markdown or schema block to the code that consumes it and a test that would distinguish the versions. Check what the selected excerpts actually show. Add missing definitions and consumers to the comparisons even when their primary assignment is elsewhere. Compare the old and new implementations directly when a function moves or is renamed.

Review broad file defaults and mixed hunks for unrelated decisions. Use the full field path, subject and condition to separate similar names with different meanings. Check that the question for each group fits all its assigned fragments. Where two behaviors share a dependency, keep the separate decisions and reuse the relevant excerpt.

## Verify and deliver

```sh
python "<skill>/scripts/review.py" check "<work>"
python "<skill>/scripts/review.py" render "<work>" "<work>/review.html"
```

Reconcile gaps, conflicting assignments, unrelated comparisons and invalid ranges against the patch. Recheck the head. If the range or inventory changed, scan into a fresh work directory and rebuild the plan there. Use a fresh output filename on each render. Open the report, follow a cross-file comparison into its full diff, test marking one fragment and check coverage against Git. Return the report with the revision range, coverage, semantic uncertainties and verification performed. The HTML embeds excerpts and diffs. Follow the project's evidence and sharing conventions.
