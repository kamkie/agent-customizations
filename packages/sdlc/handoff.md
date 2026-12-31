# Passing a change between owners

Use the existing issue, review or investigation record. Include the details
that would save the next person from repeating work. A link to an existing
answer is usually enough.

- **Where and why.** Name the working home, target repository or module,
  relevant revision and user outcome. Carry forward corrections and any
  promised follow-up.
- **Evidence.** Give the smallest reproducer, what happened, what should
  happen and the closest passing control. Include relevant versions and the
  procedure revision when the result depends on them.
- **Next action.** Name the next owner, the check that would resolve the
  uncertainty and where its result should go. Include the last working
  combination when rollout or recovery spans components.

## Example from investigation to source

> The catalog UI should display an external edit after Refresh. The provider
> returned the edited translation to a fresh reader. On the existing page,
> Refresh issued no request. Reproduce in the catalog UI against provider v2
> with consumer v1. The UI owner can check the per-language cache first.
> Keep repeat reads cheap and verify the other language still works.
> Return the tested pair and release evidence to this issue.

## Example from source to release

> The candidate consumer v2 evicts the requested language on Refresh.
> [The paired check](http/README.md) passes with providers v2 and v1.
> A page opened on provider v2 still refreshes across a switch to v1 and
> back. The previous consumer shows old text with both providers.
> Deploy the consumer first. Keep that version during provider recovery.
> The release owner still needs to check native browser caching through the
> deployed route and record the displayed translation here.

If new evidence changes the diagnosis, update the original finding. Preserve
what the control established and explain what remains uncertain.
