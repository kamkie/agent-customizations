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

- Ledgers are stored outside any repository under `$env:SESSION_LEDGER_ROOT` or `<temp>/agent-session-ledger/<sha256(sessionId)>.ledger.json`.
- Session ID resolution order: explicit `-SessionId <id>`, then `CODEX_THREAD_ID`, `CLAUDE_CODE_SESSION_ID`, or `ANTIGRAVITY_CONVERSATION_ID`. Omit `-SessionId` only when one of those environment variables is set in the active runtime.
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

Inspect the full JSON ledger or a single-line compact summary of non-`done` items:

```powershell
& $ledger show -SessionId $sessionId
& $ledger show -SessionId $sessionId -Compact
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
| `parked` | Deferred or put on hold by the user for later in the session. Record the resume condition in `-Detail`. | Never blocks. |
| `done` | Completed and verified. Remove or clear when no longer needed. | Never blocks. |

## Carry-forward and closing lines

Before writing the final reply on any turn with tracked work, run `& $ledger show -Compact` (or `show`) and keep the closing lines consistent with the ledger:

- **`**Not done:**` carry-forward:** list every remaining `open`, `waiting_external`, `blocked_on_user`, or `parked` item this session still owns, with readable context and verified links. Write `**Not done:** nothing` only when no requested work remains. Never claim the session is finished and can be archived while `**Not done:**` lists remaining work.
- **Typed `**Next:**`:**
  - `Need from you: <decision, input, or authorization>` when items are `blocked_on_user`.
  - `Waiting on: <external check, review, or process>` when items are `waiting_external`.
  - `no further action required` only when `**Not done:**` is `nothing`.
- After a side question, tangent, or context compaction, run `show` to resume remaining `open` items without dropping them.
