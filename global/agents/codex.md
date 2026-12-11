# Codex

## Session and branch lifecycle

Default new branches to `codex/<slug>`.

## Subagents and delegation

Use `spawn_agent` with `fork_turns="none"` and supply context unless explicitly asked to inherit it.

## Long-running work and CI

Use `managed-jobs` for durable local jobs. Verify `lifetime` in `status`. Where available, check active hooks and trust in `/hooks`. Use Session across turns.

## User interaction and UI tools

Give findings before decisions. For confirmation name action, target, effect and source. If automatic approval review blocks completion, name the rejected action and reason between question and footer.

## Tool and browser quirks

Open only HTTP(S). Serve local HTML on `127.0.0.1`. Relist tabs and reacquire handles each turn and after resets. Inspect accessibility before locators and state before retrying timeouts.
