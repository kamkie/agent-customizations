# Codex-specific workflow

## Session and branch lifecycle

Use a `codex/<short-task-slug>` branch when creating a new task-owned branch unless repository rules specify another naming convention.

Pair `session-ledger` with `update_plan`; managed `session-ledger` hooks (`UserPromptSubmit`, `Stop`, `SessionEnd`) re-anchor open work and guard against premature stops.

## Subagents and delegation

Start every `spawn_agent` subagent with fresh context: set `fork_turns` to `"none"`, because omitting it forks the whole conversation. Put everything the subagent needs in its task message or in a prompt file it is told to read. Fork only when the user or the calling instructions explicitly ask the subagent to inherit the conversation.

## User interaction and UI tools

When an inspection ends with a decision for the user, give the finding before the required closing lines.

State the exact unresolved action, target, effect, and source of a required confirmation. If automatic approval review rejects an action and no permitted recovery completes it, identify the rejected action and stated reason in a short separate paragraph after any permission question and before the closing status.

## Tool and browser quirks

- Open only `http(s)` URLs; serve local HTML on `127.0.0.1`.
- Read the page's accessibility state before writing a locator.
- List tabs again and re-acquire handles at the start of each turn and after a kernel reset.
- After a timeout, read state before repeating the action.
