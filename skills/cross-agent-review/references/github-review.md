# Publish a GitHub App review

## Author a pull request

From the author checkout after pushing the branch, use the installed skill's `scripts/github-pr.mjs` as `$author`. Supply the verified base repository as `$repo` in `owner/project` form, the target branch as `$base`, and the pushed branch as `$head` (use `forkOwner:branch` for a fork). For a renamed fork also pass `--head-repo forkOwner/renamed`. The active CLI checks the source repository and pushed commit before creation.

```powershell
node $author --repo $repo --base $base --head $head --title $title --file $bodyFile
# After the repository's Ready gates pass
node $author --repo $repo --ready $number
```

Verify the returned author, URL, draft state and SHA. A repeat lookup reuses a matching open PR. For an installation or access error, report the target and missing access while keeping the CLI identity unchanged. Commits and pushes use the usual Git identity.

## Publish the result

Use the installed panel in the author checkout. Read the PR and triage the findings as usual. Put the public summary, reviewers, coverage gaps, findings and dispositions in a Markdown file. The publisher adds the round and commit range. A native review describes the delivery owner's decision, including when a reviewer returned no vote.

```powershell
# For a cleared review after validation on an App-authored PR
node $panel record --progress close
node $panel publish --event COMMENT --file $summaryFile
```

Publish on the reviewed commit before starting repairs. When the App opened the PR, use `COMMENT` throughout and identify the panel's findings and disposition in the summary.

For another author's PR, use `--event APPROVE` after closing a cleared review and `--event REQUEST_CHANGES` for blockers going to another round. Before deciding how to close a repair, check the App's latest approval or change request on the live PR, looking past informational comments.

With an outstanding App change request, include even a repair eligible for targeted validation in a scoped round within the remaining budget. The App's approval on the cleared head supersedes its earlier request. If review has stopped, report the outstanding request and the evidence needed for an authorized maintainer to resolve it.

With no outstanding App change request, use `--event COMMENT` when the next round is uncertain or the repair qualifies for targeted validation. Document any later unreviewed commits in the evidence report.

Check the returned review link, identity, state and SHA against the live PR. Report App failures separately from panel coverage. After uncertain delivery, inspect live reviews before repeating the same command. Matching latest reviews are reused.

## Configure a workstation

Register a private GitHub App with **Pull requests** set to **Read and write** and webhooks disabled. For App-authored pull requests, grant **Contents** read and write as well. The command line client checks the head ref. GitHub needs Contents read on a private base repository to create the draft. A private fork has its own access requirements.

The helper requests a token for the base repository at the start of each operation. Draft creation and reuse request Contents read. The Ready command requests Contents write for GitHub's [Ready mutation](https://github.com/cli/cli/issues/8910), including when it discovers that the PR is already ready. Review publication uses Pull requests write.

Install the App on the intended repositories and accept permission updates on existing installations. Use the App's client ID and slug from GitHub settings. Save the machine configuration at `~/.cross-agent-review/github.json` in the user's private profile.

```json
{
  "clientId": "APP_CLIENT_ID",
  "slug": "example-reviewer",
  "repositories": ["example/project"],
  "keyFile": "/absolute/private/path/reviewer.pem"
}
```

An entry such as `example/*` selects repositories under that owner where the App is installed. Each token covers one target repository. The active GitHub CLI account handles lookups.

On Windows with PowerShell 7, replace `keyFile` with `protectedKey` containing the PEM encrypted by `ConvertFrom-SecureString` under the publishing user. This protects the key at rest. Processes running as that user can still use it.

[GitHub App authentication](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/generating-an-installation-access-token-for-a-github-app) · [Review API](https://docs.github.com/en/rest/pulls/reviews#create-a-review-for-a-pull-request)
