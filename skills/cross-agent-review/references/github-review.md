# Publish a GitHub App review

Use the installed panel in the author checkout. Read the PR and triage the findings as usual. Put the public summary, reviewers, coverage gaps, findings and dispositions in a Markdown file. The publisher adds the round and commit range. A native review describes the delivery owner's decision, including when a reviewer returned no vote.

```powershell
# For a cleared review after validation
node $panel record --progress close
node $panel publish --event APPROVE --file $summaryFile
```

Publish on the reviewed commit before starting repairs. For blockers going to another round, use `--event REQUEST_CHANGES`. Before deciding how to close a repair, check the App's latest approval or change request on the live PR, looking past informational comments.

With an outstanding App change request, include even a repair eligible for targeted validation in a scoped round within the remaining budget. The App's approval on the cleared head supersedes its earlier request. If review has stopped, report the outstanding request and the evidence needed for an authorized maintainer to resolve it.

With no outstanding App change request, use `--event COMMENT` when the next round is uncertain or the repair qualifies for targeted validation. Document any later unreviewed commits in the evidence report.

Check the returned review link, identity, state and SHA against the live PR. Report App failures separately from panel coverage. After uncertain delivery, inspect live reviews before repeating the same command. Matching latest reviews are reused.

## Configure a workstation

Register a private GitHub App with **Pull requests** set to **Read and write** and webhooks disabled. Install it on the intended repositories. Use the App's client ID and slug from GitHub settings. Save the machine configuration at `~/.cross-agent-review/github.json` in the user's private profile.

```json
{
  "clientId": "APP_CLIENT_ID",
  "slug": "example-reviewer",
  "repositories": ["example/project"],
  "keyFile": "/absolute/private/path/reviewer.pem"
}
```

On Windows with PowerShell 7, replace `keyFile` with `protectedKey` containing the PEM encrypted by `ConvertFrom-SecureString` under the publishing user. This protects the key at rest. Processes running as that user can still use it. The publisher requests a short-lived installation token for the selected repository and pull requests only. The existing GitHub CLI identity continues handling PR lookup and delivery.

[GitHub App authentication](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/generating-an-installation-access-token-for-a-github-app) · [Review API](https://docs.github.com/en/rest/pulls/reviews#create-a-review-for-a-pull-request)
