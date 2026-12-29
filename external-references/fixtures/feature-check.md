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
3. Repeat with the old implementation or a controlled variant that renders
   every completed reply. Check whether the same assertion detects a Polish
   message under an German selection.
4. Trigger a failed load and retry. Check the visible recovery or name the
   path that remains untested. Keep the action and final state together
   ([ATLAS-FEATURES-U1](../digests/technologies/verification/feature-map.md)).

Two successful requests and a correct picker can coexist with a stale message.
A screenshot taken before the late reply can also pass. Check the outcome at
the last affected boundary. If the second request never began, compare
[application memory and browser revalidation](browser-revalidation.md).

Keep commands and selectors with the project. Reset the test session after
the check. The project's release owner can repeat the visible action on the
deployed revision.
