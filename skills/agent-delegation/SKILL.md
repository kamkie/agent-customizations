---
name: agent-delegation
description: Hand one assignment to one agent on a chosen model and get its answer back, through T3 Code, a native subagent, or the locally installed Claude Code, Codex, Antigravity or Copilot CLI. Use for a one-off delegation to another model or vendor, a second opinion from a single model, implementation by another model in an isolated worktree, a direct claude -p request, a persisted review thread in Codex Desktop, and following up on, resuming or recovering such a delegate. Do not use for a panel or council of several models (use convene-model-panel), a review-and-repair loop over a committed change (use cross-agent-review), a multi-part delivery campaign (use orchestrate-work-campaigns), running servers, builds or other processes (use managed-jobs), or a plain search by a subagent on the current model.
---

# Agent Delegation

One assignment goes to one model and comes back as an answer you check. Repository gates still apply to anything the delegate produces.

## Choose who runs it

For an explicit CLI request or a session that must appear in a desktop app, use the matching local client. Otherwise choose in this order.

1. **T3 Code.** Call its `delegate_task` tool when you have it. Ask for `isolation: "worktree"` when the delegate edits files. To follow up, steer or recover that delegate, send a message to its `childThreadId` with `t3_thread_send`, even after it has ended. Do not start a second one for the same work.
2. **Native subagent.** Use it when this client runs the requested model itself. The runtime notes at the end name the tool.
3. **Local CLI.** Otherwise run `scripts/delegate.mjs` as below. It needs Node.js 20 or newer and a signed-in client.

The scripts never call T3 Code tools. A local delegate inherits your environment, including any T3 Code access, except with `diff-only`, which removes the T3 Code token and all `GIT_*` variables.

The local runner masks T3 tokens from `T3_ACP_MCP_AUTHORIZATION` and `T3_MCP_BEARER_TOKEN` in answers, saved output, error messages and logs. It also checks `T3_*` and `T3CODE_*` variables with credential suffixes (`_AUTHORIZATION`, `_TOKEN`, `_SECRET`, `_PASSWORD`, `_API_KEY`) and Bearer or Basic tokens in their `_HEADERS` values. It replaces exact matches of at least eight characters with `[REDACTED]` in plain text, JSON strings and `encodeURIComponent` output. Other environment variables pass through without this masking.

## Pick the access

`auto` is the default. A client that cannot enforce a profile refuses it.

| `--access` | The delegate can | Clients |
| --- | --- | --- |
| `auto` | Search the web, run scripts and use its tools without prompts. It can also change files in `--cwd`. | claude, codex, agy, copilot |
| `read-only` | Only read the repository in `--cwd`. Use it for reviews and whenever nothing may change. | claude, codex, agy, copilot |
| `diff-only` | See only the prompt and `--patch-file`, in an empty folder. Use it for untrusted changes. | agy, copilot |
| `write` | Implement in the linked Git worktree in `--cwd`. Any other folder is refused. | claude, codex |

With `auto` or `write`, Claude Code denies actions that would trigger an interactive prompt. Antigravity uses an embedded server for each run. With `auto`, Claude Code and Antigravity approve actions through their own safety check, Copilot allows every tool and URL, and Codex uses the sandbox from the user's Codex config, which can be full access. With `write`, Claude Code works as in `auto`, while Codex can edit only the worktree and has no network by default.

Models: `opus`, `sonnet`, `fable`, `haiku` (Claude), `astra`, `astra62`, `sol` (GPT), `neon`, `carbon`, `hydrogen` (Gemini), or an exact model ID. Without `--transport` the first client that serves the model with that access is used: Claude Code, Antigravity, then Copilot for Claude; Codex, then Copilot for GPT; Antigravity, then Copilot for Gemini.

## Run it

The prompt carries the assignment. Write the goal, relevant paths, constraints, what you already ruled out, and the answer you expect into a UTF-8 file outside the repository. Resolve `$skill` to this file's directory.

```powershell
$skill = '<path-to-this-skill-directory>'
$delegate = Join-Path $skill 'scripts/delegate.mjs'
$repo = git rev-parse --show-toplevel
$prompt = '<path-to-the-assignment-file>'
$answer = '<path-to-a-new-answer-file>'

node $delegate plan --model neon --cwd $repo
node $delegate run --model neon --cwd $repo `
    --title 'delegate-<topic>' --prompt-file $prompt --output-file $answer
```

`plan` starts nothing. It shows the client, arguments and effective access, and exits 1 when the client is missing. `probe` lists installed clients. Neither checks sign-in.

For `write`, create a worktree first and pass it as `--cwd`. Tell the delegate to leave its changes uncommitted unless the calling workflow contract (such as `execute-campaign-work-item`) explicitly authorizes commits and pushes; otherwise read the diff, run the checks and commit it yourself. For workers that must commit, push and open drafts from a dedicated worktree, use T3 Code `delegate_task` with `isolation: "worktree"`, `--access auto`, or Codex `--access write --configured-sandbox`.

Add `--access read-only` to both commands for a review. Runs take minutes. When one may outlive a tool call, start it with the `managed-jobs` skill, which defines `$jobs`:

```powershell
$node = (Get-Command node).Source
$lifetime = '<Session or Persistent, from the runtime notes>'
& $jobs start -Name 'delegate-<topic>' -Executable $node -WorkingDirectory $repo -Lifetime $lifetime `
    -Arguments @($delegate, 'run', '--model', 'neon', '--cwd', $repo,
        '--title', 'delegate-<topic>', '--prompt-file', $prompt, '--output-file', $answer)
```

Other options:

- `--effort <level>` sets the reasoning effort.
- `--add-dir <dir>` makes an extra directory available to Copilot with `auto` or `read-only` access. Repeat it for each external brief or exchange folder. Relative paths start at the calling directory.
- `--from-pr <n>` resumes a Claude session linked to a PR number in place of `--resume`. The session ID comes from Claude after launch.
- `--allowed-tool <rule>` adds a Claude tool and is repeatable, such as `'Bash(git diff *)'`. Read-only runs refuse rules that could change something.
- `--configured-sandbox` gives a Codex `write` run the sandbox from the user's Codex config, for example when the work needs the network. Read-only runs refuse it.
- `--client-name <name>` records the calling workflow in Claude and Codex sessions. For `cross-agent-review` and `convene-model-panel`, the local Codex runner also marks a completed reply as read when the server reports it as the first unread turn. Older unread turns stay unread.

## Read the receipt

Progress goes to stderr and one JSON receipt to stdout:

- `status`: `completed` (exit 0), `failed` after a client started (exit 1), or `rejected` before anything started (exit 2).
- `text` holds the answer. `outputFile` is set when it was also written. An existing file is never replaced.
- `observedModel` is what the client reported. `null` means unknown, so do not claim the model was verified. A different model fails the run.
- `effectiveAccess` is what applied. `configured-sandbox` means the user's Codex config decided.
- `sessionId`, `title`, `cwd` and `diagnosticLog` locate the session. Codex threads appear in Codex Desktop and Claude sessions in Claude Desktop, under the repository.
- `failureKind`, `retryAfterSeconds` and `error` explain a failure.

Check the answer against the repository before you use it. Report the model, client, session ID and any gap.

## Recover before you replace

The session ID is printed to stderr before or as soon as the client starts, so an interrupted run can be found.

For a T3 Code delegate, use `t3_thread_send`. For a local CLI:

1. Confirm that the earlier process has ended. For a `write` run, read the worktree's status and diff.
2. Continue the same session with the same model, access and `--cwd` by adding `--resume <sessionId>` and a prompt that says what is left. A `diff-only` run cannot be resumed.
3. Retry a `transient` failure once, after `retryAfterSeconds` when given. Do not retry `access` or `quota`.
4. Only then use another client or model. Say so, and hand over what the first one finished. If the user named the model, report the blocker instead of switching.
