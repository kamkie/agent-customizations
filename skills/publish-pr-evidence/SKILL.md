---
name: publish-pr-evidence
description: Publish or refresh detailed review, test, benchmark or demo evidence on a pull request. Prefer commit-linked GitHub PR artifacts with concise comments and fall back to comments where unavailable. Build archives belong to CI. Separate skills create code and screenshot comparisons.
---

# Publish PR evidence

For Codex, Claude Code, Copilot and Antigravity. Use the repository's delivery contract, actor and publication scope. For a local or read-only review, hand the report to the delivery owner. For GitLab and other hosts without PR artifacts, use the same comment fallback through the host's normal client.

1. Record the PR URL and full base and head commit IDs when gathering evidence. On GitHub use `gh pr view <url> --json url,baseRefOid,headRefOid`. Identify the actual tested revision separately for merge builds. Recheck both IDs before publishing. Refresh affected evidence if either moved.
2. Prepare a reviewer-facing Markdown assessment or self-contained HTML in task scratch. Give it a stable name per report and format. Lead with the outcome and open action. Include the relevant checks, limitations and review decisions. Use shareable excerpts and inspect the rendered result for sensitive content. For example, adapt [GitHub's assessment recipe](https://github.com/github/pr-artifacts-getting-started) with this prompt:

   > Explain the behavior change in one sentence. Rank the risks, point to the lines a reviewer should inspect, and pair each claim with a reproducible check and observed result. Distinguish outstanding issues from repairs and explain disputed findings.

3. For GitHub.com use Node 20+ and authenticated GitHub CLI on Windows, macOS or Linux. From the project, substitute the installed skill directory, PR URL, captured full IDs, stable name and report path. Supply a reviewer-ready Markdown alternative for HTML.

   ```sh
   node "<skill>/scripts/publish.mjs" "<pr-url>" "<base-oid>" "<head-oid>" "Review" "<report.md>"
   node "<skill>/scripts/publish.mjs" "<pr-url>" "<base-oid>" "<head-oid>" "Visual changes" "<report.html>" "<summary.md>"
   ```

4. The helper publishes one report, verifies its name, type, content and commit, and prints its URL. Combine links in one short PR update with the outcome, short SHA and action needed. Reuse an existing delivery summary where possible. If the helper reports a fallback comment, that comment already carries the evidence.
5. Where artifacts are unavailable, put the SHA, conclusion and actionable evidence in a PR/MR comment. Fold longer details under a summary. For HTML describe observations and reproduction steps in Markdown. When publication fails or is ambiguous, inspect existing evidence before completing the fallback and verify the resulting comment. Keep the report and identify any outstanding publication failure.

For a conflict or rejected payload, correct the report name, format or size first. Use the comment fallback if the host still cannot accept the artifact. For attachments, tools without the helper, or checking evidence from earlier revisions see [GitHub transports](references/github.md).
