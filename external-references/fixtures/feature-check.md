# Did the last selection win?

A user chooses Polish, then German before the first request finishes. When
both responses arrive, the picker and the visible message should still agree.
Use two translations that can be told apart.

## Drive the visible path

Choose one actual entry point in the owning project. Record the revision,
start command, browser and starting state. Drive the picker as a user would
([PSTACK-VERIFY-U1](../digests/technologies/verification/pstack.md)).

1. With the normal response order, choose each language and observe the
   corresponding message. This establishes that the two labels differ.
2. Hold the Polish response at the transport boundary. Choose German, let
   German finish, then release Polish. Wait until both handlers have run.
   Capture the selected language **and** rendered message after the late reply.
3. Swap the order. Hold German, choose Polish, wait for the Polish message,
   then let German complete. Check that the message remains Polish.
4. Hold Polish again. After German renders, fail the older Polish request
   with a 503. Check that the German message remains visible and no stale
   error replaces it. A guard on successful replies alone misses this case.
5. Trigger a failed load and retry. Check the visible recovery or name the
   path that remains untested. Keep the action and final state together
   ([ATLAS-FEATURES-U1](../digests/technologies/verification/feature-map.md)).

Run the same cases against the previous version or a control that renders
every reply. The late successes and the late error should expose that fault.

Two successful requests and a correct picker can coexist with a stale message.
A screenshot taken before the late reply can also pass. Check the outcome at
the last affected boundary. If the second request never began, compare
[application memory and browser revalidation](browser-revalidation.md).

Keep commands and selectors with the project. Reset the test session after
the check. The project's release owner can repeat the visible action on the
deployed revision.
