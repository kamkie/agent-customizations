# GitHub transports

- [REST](https://docs.github.com/en/rest/pulls/artifacts) uses PUT on `/repos/{owner}/{repo}/pulls/{number}/artifacts/{name}`. Send `body`, `commit_oid` and `type` (`generic` for Markdown or `embedded_html` for HTML). The same author and name update the artifact. Keep its format consistent. Read back by returned number and compare the selected version with the report and evaluated SHA.
- For Markdown with media use the [CLI extension](https://docs.github.com/en/pull-requests/how-tos/review-pull-requests/adding-artifacts-to-a-pull-request) (`gh extension install github/gh-pr-artifact`). Reference both images in walkthrough.md with relative paths such as `![Before](./before.png)`. From that folder substitute the PR URL and evaluated full SHA. Repeat `--attach` for each relative file.

  ```sh
  gh pr-artifact publish "<pr-url>" --name Walkthrough --commit "<head-oid>" --body-file walkthrough.md --attach ./before.png --attach ./after.png
  ```

- With GitHub MCP Server 2.3+ and `pull_request_artifacts` enabled, discover the configured tools and check their schemas for commit association and readback. Apply the same evidence checks and concise summary as for REST.
- Listing artifacts with `?commit_oid={full-sha}` can return an unlinked version. Inspect the returned `commit_oid`, author and contents to establish coverage. For older evidence read by artifact number and page through `versions` while `has_next_page` is true to find an exact match. For a repair, retain earlier rounds with their own SHAs and explain the delta on the new head. Check the current base too when the analysis depends on it.
