# Engineering changes

Start in the checkout that owns the outcome. Read its instructions, the issue
or request, and the closest test. If the task spans repositories, identify
which one owns the behavior and which ones observe it.

## Pick the shortest useful path

1. **Name the result.** What will someone be able to do? Which nearby behavior
   should stay the same? Reuse the project's intent, design or current contract.
   When the meaning is uncertain, try a concrete counterexample before coding.
2. **Show the difference.** Reproduce the problem at the boundary that matters.
   Make the focused change. Repeat the check and exercise the nearby behavior.
   Discover the actual commands from the owning project's scripts, wrapper and CI.
3. **Deliver and report.** Follow that project's review and delivery process to
   the requested endpoint. Link the change to the observed result. If the
   approach changed, explain which observation changed it. For a release, check
   the deployed revision and the user-visible result in the target environment.

A routine change can leave just the patch, its test and a short review note.
For example, paging should keep the selected language and both sort keys.
The [paging regression](fix/README.md) shows the failing input and its repair.

## When another check matters

| Situation | Smallest useful addition |
| --- | --- |
| A second project relies on the result | [Check the provider and consumer](http/README.md) at the revisions that can meet during rollout and recovery. |
| A dependency report names an affected version | [Trace the selected copies](remediation/README.md) through the build and the running artifact. |
| A diff looks overcomplicated | [Compare behavior before and after cleanup](simplify/README.md), including errors and side effects. |
| Another person, session or team will finish the work | [Hand over the evidence and next action](handoff.md) in the existing issue or review. |

Keep lasting decisions beside the contract they explain. A short decision
note helps when the trade-off will recur. A release check belongs with the
owner who can observe the environment.

Run the included examples with `node --test` from this directory using Node.js
20 or later. They use built-in modules and synthetic data. The HTTP example
opens a temporary loopback listener. Project verification uses the project's
own commands and data.
