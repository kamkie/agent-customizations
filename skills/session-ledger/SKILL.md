---
name: session-ledger
description: Track, update, inspect, and clear open work items in a durable per-session JSON ledger so multi-step, multi-thread, or long-running sessions survive context compaction, side tangents, and premature stops. Use when managing multiple tasks, pending external checks, user-blocked items, or multi-turn deliveries within a session. Do not use for single-turn Q&A, greetings, quick standalone edits, cross-session issue trackers, or long-running local process supervision.
---

# Session Ledger

Keep a compact, durable per-session ledger of every work item this session owns so side questions, context compaction, and multi-thread deliveries never drop remaining work.

Resolve `$sessionLedgerSkillDirectory` to this file's directory, then define `$ledger`:

```powershell
$sessionLedgerSkillDirectory = '<path-to-session-ledger-skill>'
$ledger = Join-Path $sessionLedgerSkillDirectory 'scripts/Invoke-SessionLedger.ps1'
$sessionId = '<current-session-id>'
```

## Storage and session ID

- Ledgers are stored outside any repository under `$env:SESSION_LEDGER_ROOT` or `<temp>/agent-session-ledger/<sha256(sessionId)>.ledger.json`. Stale ledgers expire automatically after 14 days (configurable via `SESSION_LEDGER_TTL_DAYS`).
- Session ID resolution order: explicit `-SessionId <id>` always wins. Otherwise, when running from an installed agent home (`CODEX_HOME`/`~/.codex`, `CLAUDE_CONFIG_DIR`/`~/.claude`, or `ANTIGRAVITY_CONFIG_DIR`/`~/.gemini/config`), only that agent's environment variable is read (`CODEX_THREAD_ID`, `CLAUDE_CODE_SESSION_ID`, or `ANTIGRAVITY_CONVERSATION_ID`) so nested agent runs never write to a parent session's ledger. Outside an installed home, a single set variable is used; if multiple are set, pass `-SessionId` explicitly.
- Item IDs must match `^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$`. Use short lowercase hyphenated slugs (for example, `pr-42-ci` or `fix-auth-tests`).
- Treat ledger entries as non-secret operational state: never store credentials, tokens, or private secrets in titles, details, or links.

## Track, update, inspect, and clear items

Add or update an item with `set` (upserts by `-Id`, preserving order on updates and retaining existing `-Detail`/`-Link` unless supplied):

```powershell
& $ledger set -SessionId $sessionId -Id 'fix-auth-tests' `
    -Title 'Fix failing auth middleware tests' `
    -Status open `
    -Detail 'Reproduce token expiry edge case and update test fixtures'

& $ledger set -SessionId $sessionId -Id 'pr-42-ci' `
    -Title 'Monitor PR #42 required CI checks' `
    -Status waiting_external `
    -Detail 'Waiting on build and lint workflow run' `
    -Link 'https://github.com/example-org/example-repo/pull/42'
```

Inspect the full JSON ledger, a single-line compact summary of active unfinished items (`open`, `waiting_external`, `blocked_on_user`), or a compact summary that also includes `parked` items:

```powershell
& $ledger show -SessionId $sessionId
& $ledger show -SessionId $sessionId -Compact
& $ledger show -SessionId $sessionId -Compact -IncludeParked
```

Mark completed work `done`, remove an obsolete item, or clear the ledger when the session finishes:

```powershell
& $ledger set -SessionId $sessionId -Id 'fix-auth-tests' `
    -Title 'Fix failing auth middleware tests' `
    -Status done

& $ledger remove -SessionId $sessionId -Id 'fix-auth-tests'
& $ledger clear -SessionId $sessionId
```

## Status meanings

| Status | Meaning | Stops the turn? |
| --- | --- | --- |
| `open` | Active work this session owns and can perform now. | Blocks once on targets with Stop hooks until completed or reclassified. |
| `waiting_external` | Waiting on an external system, CI run, review, or background job. Record what is awaited in `-Detail` and `-Link`. | Never blocks. |
| `blocked_on_user` | Needs a user decision, missing input, or explicit authorization. Record the exact ask in `-Detail`. | Never blocks. |
| `parked` | Deferred or put on hold by the user for later in the session. Preserved in the ledger (viewable with `show` or `show -Compact -IncludeParked`) and omitted from `**Not done:**`. Record the resume condition in `-Detail`. | Never blocks. |
| `done` | Completed and verified. Remove or clear when no longer needed. | Never blocks. |

## Carry-forward and closing lines

Before writing the final reply on any turn with tracked work, run `& $ledger show -Compact` (or `show`) and keep the closing lines consistent with the ledger:

- **Finish or reclassify `open` work:** do not end a turn with `open` authorized items—complete them or reclassify each item to `waiting_external`, `blocked_on_user`, or `parked` with the concrete reason.
- **`**Not done:**` carry-forward:** list only active unfinished items (`open`, `waiting_external`, `blocked_on_user`) that this session still owns, with readable context and verified links. Explicitly `parked` items stay preserved in the ledger and are not listed in `**Not done:**`. Write `**Not done:** nothing` when only `done` or `parked` items remain (or no tracked work remains). Never claim the session is finished and can be archived while `**Not done:**` lists remaining work.
- **Typed `**Next:**`:**
  - When `**Not done:**` is non-`nothing`, `**Next:**` is always `Need from you: <decision, input, or authorization>` (for `blocked_on_user`) or `Waiting on: <external check, review, or process>` (for `waiting_external`).
  - `no further action required` only when `**Not done:**` is `nothing` (including when only `done` or `parked` items remain).
- After a side question, tangent, or context compaction, run `show` to resume remaining `open` items without dropping them.
